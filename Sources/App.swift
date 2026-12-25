import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--check") {
            Task { await check(); exit(0) }
            dispatchMain()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    /// `Glimmer --check` looks for bridges and tests whether they answer. Changes nothing.
    private static func check() async {
        let bridges = await Discovery.search()
        print("Bridges found: \(bridges.count)")
        for bridge in bridges {
            let client = BridgeClient(host: bridge.host, bridgeID: bridge.id)
            defer { client.close() }
            do {
                _ = try await client.events()
            } catch BridgeError.unauthorized {
                print("\(bridge.name) at \(bridge.host): certificate matches, ready to connect")
            } catch {
                print("\(bridge.name) at \(bridge.host): \(error.localizedDescription)")
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = Model()
    private let popover = NSPopover()
    private var item: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "Glimmer"
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.toolTip = "Glimmer – right-click to switch the lights"

        let host = NSHostingController(rootView: PanelView(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient

        model.onChange = { [weak self] in self?.updateIcon() }
        updateIcon()
        model.start()

        if model.phase != .paired {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showPanel() }
        }
    }

    /// Opening the app again shows the panel, even if the icon is hidden behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp, model.quickToggle() { return }
        popover.isShown ? popover.performClose(nil) : showPanel()
    }

    private func showPanel() {
        guard let button = item.button, !popover.isShown else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateIcon() {
        let on = model.home.lightsOn > 0
        let image = NSImage(systemSymbolName: on ? "lightbulb.fill" : "lightbulb",
                            accessibilityDescription: on ? "Glimmer, lights on" : "Glimmer, lights off")
        image?.isTemplate = true
        item?.button?.image = image
    }
}
