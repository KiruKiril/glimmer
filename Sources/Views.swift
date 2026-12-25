import SwiftUI

extension RGB { var view: Color { Color(red: r, green: g, blue: b) } }

struct PanelView: View {
    @Bindable var model: Model
    @State var expanded: String?
    @State var showOthers = false
    @State var showSettings = false
    @State private var listHeight = 200.0
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if model.phase == .paired { groups } else { pairing }
            Divider()
            footer
        }
        .padding(18)
        .frame(width: 320)
        .tint(.orange)
        // Next time the panel opens with just the chosen rooms again.
        .onDisappear { showOthers = false }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: model.lightsOn > 0 ? "lightbulb.fill" : "lightbulb")
                .font(.title2)
                .foregroundStyle(model.lightsOn > 0 ? AnyShapeStyle(.orange.gradient) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Glimmer").font(.headline)
                Text(model.status).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if model.phase == .paired {
                Toggle(model.hidden.isEmpty ? "All lights" : "Rooms in the panel", isOn: Binding(get: { model.lightsOn > 0 }, set: { model.setAll(on: $0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.large).disabled(!model.online || model.lights.isEmpty)
            }
        }
    }

    // MARK: Rooms

    @ViewBuilder private var groups: some View {
        if model.home.groups.isEmpty {
            Text(model.online ? "No rooms with lights yet. Create them in the Hue app." : "Looking for your bridge…")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.shownGroups, content: card)
                    if !model.otherGroups.isEmpty {
                        othersButton
                        if showOthers { ForEach(model.otherGroups, content: card) }
                    }
                }
                .onGeometryChange(for: Double.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(listHeight, showSettings ? 300 : 480))
            .disabled(!model.online)
            .opacity(model.online ? 1 : 0.5)
        }
    }

    private func card(_ group: LightGroup) -> some View {
        GroupCard(model: model, group: group, expanded: expanded == group.id) {
            withAnimation(.smooth(duration: 0.2)) { expanded = expanded == group.id ? nil : group.id }
        }
    }

    private var othersButton: some View {
        Button { withAnimation(.smooth(duration: 0.2)) { showOthers.toggle() } } label: {
            HStack {
                Text("Other rooms")
                Text(model.otherGroups.count, format: .number).foregroundStyle(.tertiary).monospacedDigit()
                Spacer()
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(showOthers ? 90 : 0))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Pairing

    @ViewBuilder private var pairing: some View {
        switch model.phase {
        case .searching:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Looking for your Hue Bridge…")
            }
        case .waitingForButton(let seconds):
            VStack(alignment: .leading, spacing: 10) {
                Label("Press the round button on your bridge", systemImage: "hand.tap.fill").fontWeight(.medium)
                ProgressView(value: Double(seconds), total: 60)
                HStack {
                    Text("\(seconds) seconds left").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Cancel") { model.cancelPairing() }
                }
            }
        case .choose, .paired:
            VStack(alignment: .leading, spacing: 10) {
                if model.bridges.isEmpty {
                    Text("No bridge found. Check that this Mac is on the same network, and that Glimmer is allowed under System Settings → Privacy & Security → Local Network.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.bridges) { bridge in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(bridge.name).fontWeight(.medium)
                            Text(bridge.host).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Connect") { model.pair(host: bridge.host, id: bridge.id) }.buttonStyle(.borderedProminent)
                    }
                }
                HStack {
                    TextField("IP address", text: $address).textFieldStyle(.roundedBorder).onSubmit(connectToAddress)
                    Button("Connect", action: connectToAddress).disabled(address.isEmpty)
                }
                Button("Search Again") { model.search() }.buttonStyle(.link)
            }
        }
    }

    private func connectToAddress() {
        let host = address.trimmingCharacters(in: .whitespaces)
        if !host.isEmpty { model.pair(host: host) }
    }

    // MARK: Settings

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { withAnimation(.smooth(duration: 0.2)) { showSettings.toggle() } } label: {
                    Label("Settings", systemImage: showSettings ? "chevron.down" : "gearshape").contentShape(.rect)
                }
                Spacer()
                Button("Quit Glimmer") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)

            if showSettings {
                if !model.home.groups.isEmpty { roomChoice }
                HStack {
                    Text("Right-click")
                    Spacer()
                    Picker("Right-click switches", selection: Binding(
                        get: { model.quickGroup?.id ?? "all" }, set: { model.quickTarget = $0 })) {
                        Text(model.hidden.isEmpty ? "All lights" : "Rooms in the panel").tag("all")
                        ForEach(model.home.groups) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                }
                settingRow("Same with ⌃⌥L, in any app", $model.shortcutOn)
                settingRow("Launch at login",
                           Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if let error = model.loginError {
                    Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                if model.phase == .paired {
                    Button("Forget Bridge") { model.forget() }.buttonStyle(.plain).foregroundStyle(.red)
                }
            }
        }
    }

    private var roomChoice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Rooms in the panel").font(.subheadline.weight(.medium))
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.home.groups) { group in
                        settingRow(group.name, Binding(get: { !model.hidden.contains(group.id) }, set: {
                            if $0 { model.hidden.remove(group.id) } else { model.hidden.insert(group.id) }
                        }))
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(Double(model.home.groups.count) * 24, 144))
            Text("The big switch only controls these. The rest is under “Other rooms”.").fixedSize(horizontal: false, vertical: true).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func settingRow(_ title: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: value).toggleStyle(.switch).labelsHidden().controlSize(.mini)
        }
    }
}

struct GroupCard: View {
    let model: Model
    let group: LightGroup
    let expanded: Bool
    let toggleExpanded: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button(action: toggleExpanded) {
                    HStack(spacing: 10) {
                        Image(systemName: group.symbol)
                            .foregroundStyle(group.isOn ? AnyShapeStyle(group.color.view) : AnyShapeStyle(.secondary))
                            .frame(width: 24)
                        Text(group.name).fontWeight(.medium).lineLimit(1)
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows scenes, colors and lights")
                Toggle(group.name, isOn: Binding(get: { group.isOn }, set: { model.set(Change(on: $0), group: group) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            if let brightness = group.brightness {
                BrightnessSlider(name: group.name, value: group.isOn ? brightness : 0, color: group.color) {
                    model.set(Change(on: true, brightness: $0), group: group)
                }
            }
            if expanded { details }
        }
        .padding(12)
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 14))
    }

    @ViewBuilder private var details: some View {
        if !group.scenes.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                ForEach(group.scenes) { scene in
                    Button { model.activate(scene) } label: {
                        Text(scene.name)
                            .font(.callout).lineLimit(1)
                            .fontWeight(scene.active ? .semibold : .regular)
                            .foregroundStyle(scene.active ? Color.orange : Color.primary)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .frame(maxWidth: .infinity)
                            .background(scene.active ? Color.orange.opacity(0.16) : Color.primary.opacity(0.08), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(scene.active ? .isSelected : [])
                }
            }
        }
        if group.hasWhites || group.hasColors {
            HStack(spacing: 0) {
                ForEach(Swatch.all.filter { $0.mirek != nil ? group.hasWhites : group.hasColors }) { swatch in
                    Button { model.set(swatch.change, group: group) } label: {
                        Circle().fill(swatch.color.view)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                            .frame(width: 24, height: 24)
                            .frame(maxWidth: .infinity)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain).help(swatch.id).accessibilityLabel(swatch.id)
                }
            }
        }
        ForEach(group.lights) { light in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(light.name).font(.callout).lineLimit(1)
                    Spacer()
                    if light.reachable {
                        Toggle(light.name, isOn: Binding(get: { light.isOn }, set: { model.set(Change(on: $0), light: light.id) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.mini)
                    } else {
                        Text("Unreachable").font(.caption)
                    }
                }
                if light.reachable, let brightness = light.brightness {
                    BrightnessSlider(name: light.name, value: light.isOn ? brightness : 0, color: light.color, height: 14) {
                        model.set(Change(on: true, brightness: $0), light: light.id)
                    }
                }
            }
            .foregroundStyle(light.reachable ? .primary : .secondary)
        }
    }
}

struct Swatch: Identifiable {
    var id: String
    var color: RGB
    var mirek: Int?
    var change: Change { mirek.map { Change(on: true, mirek: $0) } ?? Change(on: true, xy: color.xy) }

    private static func white(_ name: String, _ mirek: Int) -> Swatch { Swatch(id: name, color: RGB(mirek: mirek), mirek: mirek) }
    static let all = [
        white("Candlelight", 480), white("Warm white", 366), white("Neutral white", 250), white("Daylight", 160),
        Swatch(id: "Red", color: RGB(1, 0.1, 0.08)), Swatch(id: "Green", color: RGB(0.2, 0.9, 0.3)),
        Swatch(id: "Blue", color: RGB(0.15, 0.3, 1)), Swatch(id: "Purple", color: RGB(0.65, 0.2, 1)),
        Swatch(id: "Pink", color: RGB(1, 0.3, 0.6)),
    ]
}

/// Bar filled with the color of the light. Reports 1 to 100.
struct BrightnessSlider: View {
    let name: String
    let value: Double
    let color: RGB
    var height = 24.0
    let action: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let travel = geo.size.width - height
            let knob = height + travel * min(max(value, 0), 100) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.1))
                if value > 0 {
                    Capsule().fill(LinearGradient(colors: [color.view.opacity(0.45), color.view], startPoint: .leading, endPoint: .trailing))
                        .frame(width: knob)
                }
                Circle().fill(.white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .padding(height / 9)
                    .frame(width: height, height: height)
                    .offset(x: knob - height)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                let new = (min(max(($0.location.x - height / 2) / travel, 0.01), 1) * 100).rounded()
                if new != value.rounded() || value == 0 { action(new) }
            })
        }
        .frame(height: height)
        .help(value > 0 ? "\(Int(value.rounded())) %" : "Off")
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { action(max($0, 1)) }), in: 0...100, step: 5) { Text("Brightness, \(name)") }
        }
    }
}
