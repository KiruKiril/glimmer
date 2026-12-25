import Foundation

// MARK: Bridge resources

struct Ref: Codable, Equatable { var rid: String; var rtype: String }

/// The parts of a Hue API v2 resource Glimmer uses. Every field is read on its own,
/// so an unknown device or value never breaks the rest.
struct Resource: Decodable {
    struct On: Codable { var on: Bool }
    struct Dimming: Codable { var brightness: Double }
    struct Temperature: Codable { var mirek: Int? }
    struct XY: Codable, Equatable { var x: Double; var y: Double }
    struct Color: Codable { var xy: XY }
    struct Metadata: Codable { var name: String?; var archetype: String? }
    private struct SceneStatus: Codable { var active: String? }

    var id: String
    var type: String
    var on: On?
    var dimming: Dimming?
    var temperature: Temperature?
    var color: Color?
    var metadata: Metadata?
    var owner: Ref?
    var group: Ref?
    var children: [Ref]?
    var services: [Ref]?
    /// Scenes: "inactive", "static"… Connectivity: "connected", "connectivity_issue"…
    var status: String?

    enum Keys: String, CodingKey {
        case id, type, on, dimming, color, metadata, owner, group, children, services, status
        case temperature = "color_temperature"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(String.self, forKey: .type)
        on = try? c.decode(On.self, forKey: .on)
        dimming = try? c.decode(Dimming.self, forKey: .dimming)
        temperature = try? c.decode(Temperature.self, forKey: .temperature)
        color = try? c.decode(Color.self, forKey: .color)
        metadata = try? c.decode(Metadata.self, forKey: .metadata)
        owner = try? c.decode(Ref.self, forKey: .owner)
        group = try? c.decode(Ref.self, forKey: .group)
        children = try? c.decode([Ref].self, forKey: .children)
        services = try? c.decode([Ref].self, forKey: .services)
        status = (try? c.decode(String.self, forKey: .status))
            ?? (try? c.decode(SceneStatus.self, forKey: .status))?.active
    }

    /// Events only contain the fields that changed.
    mutating func merge(_ new: Resource) {
        on = new.on ?? on
        dimming = new.dimming ?? dimming
        temperature = new.temperature ?? temperature
        color = new.color ?? color
        metadata = new.metadata ?? metadata
        children = new.children ?? children
        services = new.services ?? services
        status = new.status ?? status
    }
}

struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct ResourceList: Decodable {
    var data: [Lossy<Resource>]
    var resources: [Resource] { data.compactMap(\.value) }
}

struct BridgeEvent: Decodable {
    var type: String
    var data: [Lossy<Resource>]

    /// Parses one line of the event stream; nil for comments and ids.
    static func parse(line: String) -> [BridgeEvent]? {
        guard line.hasPrefix("data:") else { return nil }
        return try? JSONDecoder().decode([BridgeEvent].self, from: Data(line.dropFirst(5).utf8))
    }
}

// MARK: Commands

/// What to change on a light or group. Later changes win when merged.
struct Change: Equatable {
    var on: Bool?
    var brightness: Double?
    var mirek: Int?
    var xy: Resource.XY?

    func merged(with new: Change) -> Change {
        var c = self
        c.on = new.on ?? on
        c.brightness = new.brightness ?? brightness
        if new.mirek != nil || new.xy != nil { c.mirek = new.mirek; c.xy = new.xy }
        return c
    }

    var body: [String: Any] {
        var b: [String: Any] = [:]
        if let on { b["on"] = ["on": on] }
        if let brightness { b["dimming"] = ["brightness": brightness] }
        if let mirek { b["color_temperature"] = ["mirek": mirek] }
        if let xy { b["color"] = ["xy": ["x": xy.x, "y": xy.y]] }
        return b
    }
}

// MARK: What the panel shows

struct RGB: Equatable {
    var r, g, b: Double

    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

    /// Approximate screen color of a white light.
    init(mirek: Int) {
        let t = 1_000_000 / Double(max(mirek, 100)) / 100
        func unit(_ v: Double) -> Double { min(max(v / 255, 0), 1) }
        r = t <= 66 ? 1 : unit(329.7 * pow(t - 60, -0.1332))
        g = t <= 66 ? unit(99.47 * log(t) - 161.12) : unit(288.12 * pow(t - 60, -0.0755))
        b = t >= 66 ? 1 : t <= 19 ? 0 : unit(138.52 * log(t - 10) - 305.04)
    }

    init(xy: Resource.XY) {
        let y = max(xy.y, 0.0001), X = xy.x / y, Z = (1 - xy.x - y) / y
        let lin = [3.2406 * X - 1.5372 - 0.4986 * Z, -0.9689 * X + 1.8758 + 0.0415 * Z, 0.0557 * X - 0.2040 + 1.0570 * Z]
            .map { max($0, 0) }
        let top = max(lin.max() ?? 1, 0.0001)
        let out = lin.map { v -> Double in
            let n = v / top
            return n <= 0.0031308 ? 12.92 * n : 1.055 * pow(n, 1 / 2.4) - 0.055
        }
        r = out[0]; g = out[1]; b = out[2]
    }

    var xy: Resource.XY {
        let l = [r, g, b].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let X = 0.4124 * l[0] + 0.3576 * l[1] + 0.1805 * l[2]
        let Y = 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        let Z = 0.0193 * l[0] + 0.1192 * l[1] + 0.9505 * l[2]
        let sum = X + Y + Z
        return sum == 0 ? .init(x: 0.3127, y: 0.329) : .init(x: X / sum, y: Y / sum)
    }
}

struct Light: Identifiable {
    var id, name: String
    var isOn: Bool
    /// nil for plugs and other lights without dimming.
    var brightness: Double?
    var color: RGB
    var hasWhites, hasColors, reachable: Bool
}

struct HueScene: Identifiable { var id, name: String; var active: Bool }

struct LightGroup: Identifiable {
    var id, name, symbol: String
    var isZone: Bool
    /// The grouped_light resource that switches the whole group.
    var control: String
    var isOn: Bool
    var brightness: Double?
    var lights: [Light]
    var scenes: [HueScene]

    var color: RGB { (lights.first { $0.isOn && $0.reachable } ?? lights.first)?.color ?? RGB(mirek: 366) }
    var hasWhites: Bool { lights.contains(where: \.hasWhites) }
    var hasColors: Bool { lights.contains(where: \.hasColors) }
}

struct Home {
    private(set) var resources: [String: Resource] = [:]
    private(set) var groups: [LightGroup] = []
    private(set) var lights: [Light] = []
    /// The grouped_light for the whole home, if the bridge has one.
    private(set) var control: String?

    var lightsOn: Int { lights.count { $0.isOn && $0.reachable } }

    init(_ list: [Resource] = []) {
        resources = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        rebuild()
    }

    /// Returns false if something was added or removed and everything should be loaded again.
    mutating func apply(_ events: [BridgeEvent]) -> Bool {
        var complete = true
        for event in events {
            guard event.type == "update" else {
                if event.type == "add" || event.type == "delete" { complete = false }
                continue
            }
            for item in event.data.compactMap(\.value) { resources[item.id]?.merge(item) }
        }
        rebuild()
        return complete
    }

    /// Shows a change right away, before the bridge confirms it.
    mutating func apply(_ change: Change, to id: String) {
        var ids = [id]
        if id == control {
            ids += groups.map(\.control) + lights.map(\.id)
        } else if let group = groups.first(where: { $0.control == id }) {
            ids += group.lights.map(\.id)
        }
        for i in ids {
            guard var r = resources[i] else { continue }
            if let on = change.on { r.on = .init(on: on) }
            if let b = change.brightness, r.dimming != nil { r.dimming = .init(brightness: b) }
            if let m = change.mirek, r.temperature != nil { r.temperature = .init(mirek: m) }
            if let xy = change.xy, r.color != nil { r.color = .init(xy: xy); r.temperature?.mirek = nil }
            resources[i] = r
        }
        rebuild()
    }

    mutating func activate(scene id: String) {
        guard let group = resources[id]?.group?.rid else { return }
        for (key, r) in resources where r.type == "scene" && r.group?.rid == group {
            resources[key]?.status = key == id ? "static" : "inactive"
        }
        rebuild()
    }

    private mutating func rebuild() {
        let all = resources.values
        let offline = Set(all.filter { $0.type == "zigbee_connectivity" && $0.status != nil && $0.status != "connected" }
            .compactMap { $0.owner?.rid })
        var byID: [String: Light] = [:], byDevice: [String: [Light]] = [:]
        for r in all where r.type == "light" {
            let color = r.temperature?.mirek.map { RGB(mirek: $0) } ?? r.color.map { RGB(xy: $0.xy) } ?? RGB(mirek: 366)
            let light = Light(id: r.id, name: r.metadata?.name ?? "Light", isOn: r.on?.on ?? false,
                              brightness: r.dimming?.brightness, color: color,
                              hasWhites: r.temperature != nil, hasColors: r.color != nil,
                              reachable: !(r.owner.map { offline.contains($0.rid) } ?? false))
            byID[r.id] = light
            if let device = r.owner?.rid { byDevice[device, default: []].append(light) }
        }
        lights = Array(byID.values)
        let scenes = Dictionary(grouping: all.filter { $0.type == "scene" }, by: { $0.group?.rid ?? "" })
        control = all.first { $0.type == "grouped_light" && $0.owner?.rtype == "bridge_home" }?.id

        groups = all.compactMap { r in
            guard r.type == "room" || r.type == "zone",
                  let control = r.services?.first(where: { $0.rtype == "grouped_light" })?.rid else { return nil }
            // Rooms contain devices, zones contain lights.
            let members = (r.children ?? []).flatMap { $0.rtype == "light" ? [byID[$0.rid]].compactMap { $0 } : byDevice[$0.rid] ?? [] }
            guard !members.isEmpty else { return nil }
            let state = resources[control]
            return LightGroup(
                id: r.id, name: r.metadata?.name ?? "Room", symbol: Self.symbol(r.metadata?.archetype), isZone: r.type == "zone",
                control: control, isOn: state?.on?.on ?? members.contains(where: \.isOn),
                brightness: state?.dimming?.brightness, lights: members.sorted { Self.order($0.name, $1.name) },
                scenes: (scenes[r.id] ?? []).map {
                    HueScene(id: $0.id, name: $0.metadata?.name ?? "Scene", active: $0.status != nil && $0.status != "inactive")
                }.sorted { Self.order($0.name, $1.name) })
        }.sorted { $0.isZone == $1.isZone ? Self.order($0.name, $1.name) : !$0.isZone }
    }

    private static func order(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }

    private static func symbol(_ archetype: String?) -> String {
        switch archetype {
        case "living_room", "lounge", "tv", "man_cave": "sofa.fill"
        case "bedroom", "kids_bedroom", "guest_room", "nursery": "bed.double.fill"
        case "kitchen": "cooktop.fill"
        case "dining": "fork.knife"
        case "bathroom", "toilet": "shower.fill"
        case "office", "computer", "studio": "desktopcomputer"
        case "hallway", "front_door": "door.left.hand.closed"
        case "staircase", "upstairs", "downstairs": "stairs"
        case "garage", "carport", "driveway": "car.fill"
        case "garden", "terrace", "balcony", "porch": "tree.fill"
        case "gym": "dumbbell.fill"
        case "laundry_room": "washer.fill"
        case "closet": "cabinet.fill"
        case "recreation": "gamecontroller.fill"
        default: "lightbulb.2.fill"
        }
    }
}
