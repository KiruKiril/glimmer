import AppKit
import Observation
import ServiceManagement

@MainActor @Observable
final class Model {
    enum Phase: Equatable { case searching, choose, waitingForButton(secondsLeft: Int), paired }

    // Settings
    /// What right-click and the shortcut switch: "all" for the rooms in the panel, or the id of one room or zone.
    var quickTarget: String { didSet { store.set(quickTarget, forKey: "quickTarget") } }
    /// Rooms and zones listed under "Other rooms" instead of directly in the panel.
    var hidden: Set<String> { didSet { store.set(hidden.sorted(), forKey: "hidden"); onChange() } }
    var shortcutOn: Bool { didSet { store.set(shortcutOn, forKey: "shortcut"); updateShortcut() } }

    // State
    var phase: Phase = .searching
    var home = Home() { didSet { onChange() } }
    var bridges: [FoundBridge] = []
    var online = false
    var message: String?
    private(set) var loginError: String?
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private let store = UserDefaults.standard
    @ObservationIgnored private var pairing: Pairing?
    @ObservationIgnored private var client: BridgeClient?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var shortcut: HotKey?

    // Commands waiting to be sent, one queue per light or group.
    @ObservationIgnored private var pending: [String: Change] = [:]
    @ObservationIgnored private var sending: Set<String> = []
    /// While the user is changing something, news from the bridge would make the sliders jump.
    @ObservationIgnored private var lastTouch = Date.distantPast
    @ObservationIgnored private var settle: Task<Void, Never>?
    private var busy: Bool { !sending.isEmpty || Date.now.timeIntervalSince(lastTouch) < 1.2 }

    init() {
        store.register(defaults: ["quickTarget": "all", "shortcut": true])
        quickTarget = store.string(forKey: "quickTarget") ?? "all"
        hidden = Set(store.stringArray(forKey: "hidden") ?? [])
        shortcutOn = store.bool(forKey: "shortcut")
    }

    func start() {
        updateShortcut()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.pairing != nil { self?.connect() } }
        }
        pairing = Pairing.load()
        pairing == nil ? search() : connect()
    }

    var status: String {
        guard phase == .paired else { return "Not connected" }
        guard online else { return "Connecting…" }
        switch lightsOn {
        case 0: return hidden.isEmpty ? "All lights off" : "Lights off"
        case lights.count: return hidden.isEmpty ? "All lights on" : "Lights on"
        default: return "\(lightsOn) of \(lights.count) lights on"
        }
    }

    var shownGroups: [LightGroup] { home.groups.filter { !hidden.contains($0.id) } }
    var otherGroups: [LightGroup] { home.groups.filter { hidden.contains($0.id) } }

    /// What the big switch controls: the lights of the rooms in the panel, or simply all of them.
    var lights: [Light] {
        guard !hidden.isEmpty else { return home.lights }
        var seen = Set<String>()
        return shownGroups.flatMap(\.lights).filter { seen.insert($0.id).inserted }
    }
    var lightsOn: Int { lights.count { $0.isOn && $0.reachable } }

    var quickGroup: LightGroup? { home.groups.first { $0.id == quickTarget } }

    // MARK: Pairing

    func search() {
        task?.cancel()
        phase = .searching
        task = Task {
            let found = await Discovery.search()
            guard !Task.isCancelled else { return }
            bridges = found
            phase = .choose
        }
    }

    func pair(host: String, id: String? = nil) {
        task?.cancel()
        message = nil
        phase = .waitingForButton(secondsLeft: 60)
        task = Task {
            let client = BridgeClient(host: host, bridgeID: id)
            defer { client.close() }
            do {
                let end = Date.now.addingTimeInterval(60)
                while true {
                    do {
                        let key = try await client.requestKey()
                        guard let identity = client.identity else { throw BridgeError.wrongIdentity }
                        let new = Pairing(bridgeID: identity.id, host: host, key: key, pin: identity.pin)
                        try new.save()
                        pairing = new
                        return connect()
                    } catch BridgeError.linkButton where Date.now < end {
                        phase = .waitingForButton(secondsLeft: Int(end.timeIntervalSinceNow.rounded(.up)))
                        try await Task.sleep(for: .seconds(1))
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
                phase = .choose
            }
        }
    }

    func cancelPairing() {
        task?.cancel()
        phase = .choose
    }

    func forget() {
        disconnect()
        Pairing.delete()
        pairing = nil
        home = Home()
        message = nil
        search()
    }

    // MARK: Connection

    private func disconnect() {
        task?.cancel()
        settle?.cancel()
        client?.close()
        client = nil
        pending = [:]
        online = false
    }

    private func connect() {
        disconnect()
        phase = .paired
        task = Task {
            var delay = 1.0
            while !Task.isCancelled, let pairing {
                let client = BridgeClient(pairing)
                self.client = client
                do {
                    let events = try await client.events()
                    home = Home(try await client.resources())
                    online = true
                    message = nil
                    delay = 1
                    for try await line in events.lines {
                        guard let batch = BridgeEvent.parse(line: line) else { continue }
                        // After a change everything is loaded again anyway.
                        if busy { continue }
                        if !home.apply(batch) { await refresh() }
                    }
                } catch {
                    if Task.isCancelled { break }
                    online = false
                    message = error.localizedDescription
                    if case BridgeError.unauthorized = error {
                        client.close()
                        Pairing.delete()
                        self.pairing = nil
                        return search()
                    }
                    // The router may have given the bridge a new address.
                    if let moved = await Discovery.search().first(where: { $0.id == pairing.bridgeID }),
                       moved.host != pairing.host, !Task.isCancelled {
                        self.pairing?.host = moved.host
                        try? self.pairing?.save()
                    }
                }
                client.close()
                if Task.isCancelled { break }
                online = false
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 30)
            }
        }
    }

    private func refresh() async {
        guard let client, let list = try? await client.resources(), !busy, client === self.client else { return }
        home = Home(list)
    }

    // MARK: Switching

    func set(_ change: Change, light id: String) { set(change, id: id, type: "light", pause: 0.1) }
    /// Bridges can only pass on a few group commands per second.
    func set(_ change: Change, group: LightGroup) { set(change, id: group.control, type: "grouped_light", pause: 0.35) }

    func setAll(on: Bool) {
        guard hidden.isEmpty else {
            // Rooms come first, so zones that add no further lights need no command.
            var done = Set<String>()
            for group in shownGroups where !group.lights.allSatisfy({ done.contains($0.id) }) {
                done.formUnion(group.lights.map(\.id))
                set(Change(on: on), group: group)
            }
            return
        }
        if let id = home.control { return set(Change(on: on), id: id, type: "grouped_light", pause: 0.35) }
        for light in home.lights { set(Change(on: on), light: light.id) }
    }

    /// For right-click and the shortcut. Returns false if there is nothing to switch yet.
    @discardableResult func quickToggle() -> Bool {
        guard online else { return false }
        if let group = quickGroup {
            set(Change(on: !group.isOn), group: group)
        } else {
            guard !lights.isEmpty else { return false }
            setAll(on: lightsOn == 0)
        }
        return true
    }

    func activate(_ scene: HueScene) {
        guard let client else { return }
        home.activate(scene: scene.id)
        touched()
        Task {
            do { try await client.recall(scene: scene.id) } catch { report(error, from: client) }
        }
    }

    private func set(_ change: Change, id: String, type: String, pause: Double) {
        guard let client else { return }
        home.apply(change, to: id)
        touched()
        pending[id] = (pending[id] ?? Change()).merged(with: change)
        guard sending.insert(id).inserted else { return }
        Task {
            while let next = pending.removeValue(forKey: id) {
                do { try await client.set(next, type: type, id: id) } catch { report(error, from: client) }
                try? await Task.sleep(for: .seconds(pause))
            }
            sending.remove(id)
        }
    }

    private func report(_ error: Error, from client: BridgeClient) {
        if client === self.client { message = error.localizedDescription }
    }

    /// Loads the real state once the user has stopped changing things.
    private func touched() {
        lastTouch = .now
        message = nil
        settle?.cancel()
        settle = Task {
            repeat { try? await Task.sleep(for: .seconds(1.3)) } while busy && !Task.isCancelled
            if !Task.isCancelled { await refresh() }
        }
    }

    // MARK: Settings

    private func updateShortcut() {
        shortcut = shortcutOn ? HotKey { [weak self] in self?.quickToggle() } : nil
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if on, status == .requiresApproval {
            loginError = "Please allow Glimmer in System Settings under Login Items."
        }
    }
}
