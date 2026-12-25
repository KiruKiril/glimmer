import SwiftUI
// Draws the panel with the demo home into a PNG, without a bridge.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.appearance = NSAppearance(named: .darkAqua)
    let model = Model()
    model.home = Home(try! JSONDecoder().decode(ResourceList.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        .resources.filter { $0.id != "odd" })
    model.phase = .paired
    model.online = true
    let host = NSHostingView(rootView: PanelView(model: model, expanded: "r1")
        .environment(\.controlActiveState, .key).background(Color(white: 0.12)))
    let window = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 320, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    window.orderFrontRegardless()
    for _ in 0..<10 {
        RunLoop.main.run(until: .now + 0.1)
        window.setContentSize(host.fittingSize)
    }
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
