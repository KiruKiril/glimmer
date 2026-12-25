import Foundation
// Runs the real model against the fake bridge: pairing, switching, live updates.
setvbuf(stdout, nil, _IONBF, 0)
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let port = try! String(contentsOf: folder.appending(path: "port"), encoding: .utf8)
let host = "127.0.0.1:\(port)"

@MainActor func run() async -> Int32 {
    var failed: Int32 = 0
    func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); if !ok { failed += 1 } }
    func wait(_ seconds: Double = 6, _ condition: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end { if condition() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }
    // Plain access for the test's own questions; the certificate is not the point here.
    final class Trusting: NSObject, URLSessionDelegate {
        func urlSession(_ s: URLSession, didReceive c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            (.useCredential, c.protectionSpace.serverTrust.map(URLCredential.init(trust:)))
        }
    }
    let session = URLSession(configuration: .ephemeral, delegate: Trusting(), delegateQueue: nil)
    func puts(_ id: String) async -> [[String: Any]] {
        let data = try! await session.data(from: URL(string: "https://\(host)/test/puts")!).0
        return (try! JSONSerialization.jsonObject(with: data) as! [[Any]]).filter { $0[0] as? String == id }.map { $0[1] as! [String: Any] }
    }

    Pairing.file = folder.appending(path: "saved/bridge.json")
    let model = Model()
    model.pair(host: host, id: "c42996fffe000001")
    check("waits for the button", await wait(1) { if case .waitingForButton = model.phase { true } else { false } })
    check("connects after the button is pressed", await wait { model.online })
    check("rooms are loaded", model.home.groups.map(\.name).contains("Kitchen") && model.message == nil)
    let mode = try? FileManager.default.attributesOfItem(atPath: Pairing.file.path)[.posixPermissions] as? Int
    check("key file is private", mode == 0o600)

    let kitchen = model.home.groups.first { $0.id == "r3" }!
    for b in 1...60 {
        model.set(Change(on: true, brightness: Double(b)), group: kitchen)
        try? await Task.sleep(for: .milliseconds(15))
    }
    check("shown immediately", model.home.groups.first { $0.id == "r3" }?.brightness == 60)
    try? await Task.sleep(for: .seconds(1))
    let sent = await puts("gr3")
    check("dragging sends few commands (\(sent.count)), last one wins",
          sent.count <= 6 && (sent.last?["dimming"] as? [String: Double])?["brightness"] == 60)

    model.activate(model.home.groups.first { $0.id == "r1" }!.scenes.first { $0.name == "Read" }!)
    try? await Task.sleep(for: .milliseconds(300))
    check("scene is recalled", await puts("s2").count == 1)

    try? await Task.sleep(for: .seconds(3))
    var push = URLRequest(url: URL(string: "https://\(host)/test/push")!)
    push.httpMethod = "POST"
    push.httpBody = Data(#"[{"id":"l6","type":"light","on":{"on":true}},{"id":"gr3","type":"grouped_light","dimming":{"brightness":7}}]"#.utf8)
    _ = try? await session.data(for: push)
    check("changes from elsewhere show up", await wait(2) { model.home.groups.first { $0.id == "r3" }?.brightness == 7 })

    model.hidden = ["r1", "z9"]
    check("hidden rooms move to the others", model.shownGroups.map(\.id) == ["r2", "r3"] && model.otherGroups.map(\.id) == ["r1", "z9"])
    check("choice is remembered", Model().hidden == ["r1", "z9"])
    check("counts only the rooms in the panel", model.lights.count == 4 && model.lightsOn == 2)
    let before = model.home.groups.first { $0.id == "r1" }!.lights.filter(\.isOn).count
    model.quickTarget = "all"
    check("switch turns the panel's rooms off", model.quickToggle() && model.lightsOn == 0)
    check("hidden rooms stay on", before > 0 && model.home.groups.first { $0.id == "r1" }!.lights.filter(\.isOn).count == before)
    try? await Task.sleep(for: .milliseconds(600))
    let room = await puts("gr2").count, hiddenRoom = await puts("gr1").count, everything = await puts("ghome").count
    check("only those rooms get a command", room == 1 && hiddenRoom == 0 && everything == 0)
    model.hidden = ["r2", "r3"]
    model.setAll(on: true)
    try? await Task.sleep(for: .milliseconds(600))
    let one = await puts("gr1").count, zone = await puts("gz9").count
    check("zone with lights of a hidden room is switched too", one == 1 && zone == 1)
    model.hidden = Set(model.home.groups.map(\.id))
    check("nothing chosen, nothing switched", !model.quickToggle())
    model.hidden = []

    model.quickTarget = "all"
    check("quick toggle turns all off", model.quickToggle() && model.home.lightsOn == 0)
    try? await Task.sleep(for: .milliseconds(300))
    check("as one command", await puts("ghome").count == 1)

    let good = Pairing.load()!
    func error(_ p: Pairing) async -> Error? {
        let c = BridgeClient(p); defer { c.close() }
        do { _ = try await c.resources(); return nil } catch { return error }
    }
    var other = good; other.pin = "00"
    if case BridgeError.wrongIdentity? = await error(other) { check("other key is refused", true) } else { check("other key is refused", false) }
    other = good; other.bridgeID = "c42996fffe000002"
    if case BridgeError.wrongIdentity? = await error(other) { check("other bridge is refused", true) } else { check("other bridge is refused", false) }
    other = good; other.key = "old"
    if case BridgeError.unauthorized? = await error(other) { check("deleted key is noticed", true) } else { check("deleted key is noticed", false) }
    check("saved pairing works", await error(good) == nil)
    return failed
}
Task { exit(await run()) }
dispatchMain()
