import CryptoKit
import Foundation
import Network
import Security

enum BridgeError: LocalizedError {
    case linkButton, unauthorized, wrongIdentity, server(Int), message(String)

    var errorDescription: String? {
        switch self {
        case .linkButton: "The button on the bridge wasn't pressed in time."
        case .unauthorized: "The bridge no longer knows this Mac. Please connect again."
        case .wrongIdentity: "Another device answered instead of your bridge. If you replaced or reset it, forget the bridge and connect again."
        case .server(let code): "The bridge answered with error \(code)."
        case .message(let text): text
        }
    }
}

/// Saved after pairing. Readable only by the current user.
struct Pairing: Codable {
    var bridgeID, host, key: String
    /// Fingerprint of the bridge's public key, remembered when pairing.
    var pin: String

    static var file = URL.applicationSupportDirectory.appending(path: "Glimmer/bridge.json")

    static func load() -> Pairing? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) }
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: Self.file.path, contents: try JSONEncoder().encode(self),
                                             attributes: [.posixPermissions: 0o600])
        else { throw BridgeError.message("The connection couldn't be saved.") }
    }

    static func delete() { try? FileManager.default.removeItem(at: file) }
}

/// Talks to one bridge. Bridges use certificates macOS doesn't know, so instead of the usual check
/// the certificate must name the expected bridge and, once paired, use the remembered key.
final class BridgeClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let host: String
    private let key: String?
    private let expectedID: String?
    private let expectedPin: String?
    private let lock = NSLock()
    private var seen: (id: String, pin: String)?
    private var rejected = false
    private var session: URLSession!

    init(host: String, bridgeID: String? = nil, pin: String? = nil, key: String? = nil) {
        self.host = host
        self.key = key
        expectedID = bridgeID?.lowercased()
        expectedPin = pin
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    convenience init(_ p: Pairing) { self.init(host: p.host, bridgeID: p.bridgeID, pin: p.pin, key: p.key) }

    func close() { session.invalidateAndCancel() }

    var identity: (id: String, pin: String)? { lock.withLock { seen } }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else { return completionHandler(.performDefaultHandling, nil) }
        var name: CFString?
        if let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
           SecCertificateCopyCommonName(leaf, &name) == errSecSuccess, let id = (name as String?)?.lowercased(),
           let publicKey = SecCertificateCopyKey(leaf), let raw = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? {
            let pin = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
            if expectedID == nil || id == expectedID, expectedPin == nil || pin == expectedPin {
                lock.withLock { seen = (id, pin) }
                return completionHandler(.useCredential, URLCredential(trust: trust))
            }
        }
        lock.withLock { rejected = true }
        completionHandler(.cancelAuthenticationChallenge, nil)
    }

    /// Streams ask here instead of the session-wide method above.
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil) throws -> URLRequest {
        guard let url = URL(string: "https://\(host)\(path)") else { throw BridgeError.message("That isn't a valid address.") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        if let key { r.setValue(key, forHTTPHeaderField: "hue-application-key") }
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return r
    }

    private func check(_ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw BridgeError.unauthorized }
        guard (200..<300).contains(code) else { throw BridgeError.server(code) }
    }

    private func identityChecked<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch {
            if lock.withLock({ rejected }) { throw BridgeError.wrongIdentity }
            throw error
        }
    }

    private func send(_ r: URLRequest) async throws -> Data {
        try await identityChecked {
            let (data, response) = try await session.data(for: r)
            try check(response)
            return data
        }
    }

    /// Asks for an access key. Throws `.linkButton` until the button on the bridge is pressed.
    func requestKey() async throws -> String {
        struct Answer: Decodable {
            struct Success: Decodable { var username: String }
            struct Failure: Decodable { var type: Int; var description: String }
            var success: Success?
            var error: Failure?
        }
        let data = try await send(request("POST", "/api", body: ["devicetype": "glimmer#mac"]))
        let answer = try JSONDecoder().decode([Answer].self, from: data).first
        if let key = answer?.success?.username { return key }
        if answer?.error?.type == 101 { throw BridgeError.linkButton }
        throw BridgeError.message(answer?.error?.description ?? "The bridge gave an unexpected answer.")
    }

    func resources() async throws -> [Resource] {
        try JSONDecoder().decode(ResourceList.self, from: await send(request("GET", "/clip/v2/resource"))).resources
    }

    func set(_ change: Change, type: String, id: String) async throws {
        _ = try await send(request("PUT", "/clip/v2/resource/\(type)/\(id)", body: change.body))
    }

    func recall(scene id: String) async throws {
        _ = try await send(request("PUT", "/clip/v2/resource/scene/\(id)", body: ["recall": ["action": "active"]]))
    }

    /// Changes pushed by the bridge, whoever made them.
    func events() async throws -> URLSession.AsyncBytes {
        var r = try request("GET", "/eventstream/clip/v2")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 24 * 3600
        return try await identityChecked {
            let (bytes, response) = try await session.bytes(for: r, delegate: self)
            try check(response)
            return bytes
        }
    }
}

struct FoundBridge: Identifiable, Equatable { var id, host, name: String }

enum Discovery {
    /// Looks for bridges on the local network via Bonjour.
    static func search(seconds: Double = 3) async -> [FoundBridge] {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_hue._tcp", domain: nil), using: .tcp)
        browser.start(queue: .main)
        try? await Task.sleep(for: .seconds(seconds))
        let results = browser.browseResults
        browser.cancel()
        var found: [String: FoundBridge] = [:]
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint, case .bonjour(let txt) = result.metadata,
                  let id = txt["bridgeid"]?.lowercased(), found[id] == nil,
                  let host = await address(of: result.endpoint) else { continue }
            found[id] = FoundBridge(id: id, host: host, name: name)
        }
        return found.values.sorted { $0.name < $1.name }
    }

    private static func address(of endpoint: NWEndpoint) async -> String? {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        connection.start(queue: .main)
        defer { connection.cancel() }
        for _ in 0..<30 {
            if connection.state == .ready, case .hostPort(let host, _) = connection.currentPath?.remoteEndpoint {
                // Drops the interface suffix, as in "192.168.1.2%en0".
                return "\(host)".split(separator: "%").first.map(String.init)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
}
