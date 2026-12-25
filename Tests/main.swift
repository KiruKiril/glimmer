import Foundation
var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); if !ok { failed += 1 } }

let list = try! JSONDecoder().decode(ResourceList.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/demo.json")))
var home = Home(list.resources)
func group(_ id: String) -> LightGroup { home.groups.first { $0.id == id }! }
func light(_ id: String) -> Light { home.lights.first { $0.id == id }! }

check("odd values don't break the rest", home.lights.count == 8 && light("odd").brightness == nil)
check("rooms before zones, empty rooms hidden", home.groups.map(\.name) == ["Bedroom", "Kitchen", "Living Room", "Evening"])
check("rooms via devices, zones via lights", group("r1").lights.count == 3 && group("z9").lights.map(\.id) == ["l4", "l2"])
check("whole home", home.control == "ghome" && home.lightsOn == 3)
check("unreachable light", !light("l3").reachable && light("l1").reachable)
check("scenes", group("r1").scenes.first { $0.active }?.name == "Relax" && group("r2").scenes.count == 1)
check("plug has no dimming or color", light("l7").brightness == nil && !light("l7").hasWhites && !light("l7").hasColors)

let line = #"data: [{"type":"update","data":[{"id":"l5","type":"light","on":{"on":true}},{"id":"gr2","type":"grouped_light","dimming":{"brightness":40}}]}]"#
check("event is complete", home.apply(BridgeEvent.parse(line: line)!))
check("event keeps other fields", light("l5").isOn && light("l5").brightness == 20 && group("r2").brightness == 40 && group("r2").isOn)
check("stream comments ignored", BridgeEvent.parse(line: ": hi") == nil && BridgeEvent.parse(line: "id: 1:0") == nil)
check("added devices need a reload", !home.apply(BridgeEvent.parse(line: #"data: [{"type":"add","data":[{"id":"n","type":"light"}]}]"#)!))

home.apply(Change(on: true, brightness: 80), to: "gr3")
check("room change reaches its lights", light("l6").isOn && light("l6").brightness == 80 && light("l7").isOn && light("l7").brightness == nil)
home.apply(Change(on: false), to: "ghome")
check("all off", home.lightsOn == 0 && !home.groups.contains(where: \.isOn))
home.activate(scene: "s2")
check("one active scene per room", group("r1").scenes.filter(\.active).map(\.name) == ["Read"])

let merged = Change(on: true, brightness: 10, mirek: 300).merged(with: Change(brightness: 50, xy: .init(x: 0.3, y: 0.3)))
check("later changes win", merged == Change(on: true, brightness: 50, mirek: nil, xy: .init(x: 0.3, y: 0.3)))
check("only changed fields are sent", Set(Change(on: false).body.keys) == ["on"])

let red = RGB(1, 0, 0).xy, back = RGB(xy: RGB(0.2, 1, 0.4).xy)
check("red in xy", abs(red.x - 0.64) < 0.005 && abs(red.y - 0.33) < 0.005)
check("color there and back", abs(back.r - 0.2) < 0.02 && abs(back.g - 1) < 0.02 && abs(back.b - 0.4) < 0.02)
check("candlelight is warmer than daylight", RGB(mirek: 480).b < RGB(mirek: 160).b && RGB(mirek: 480).r == 1)
exit(failed == 0 ? 0 : 1)
