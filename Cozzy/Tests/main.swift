import Foundation

var failures = 0
func check(_ ok:Bool,_ name:String) { print(ok ? "PASS" : "FAIL",name); if !ok { failures += 1 } }

/// A plausible hand. `gap` is the thumb to index distance in palms, `at` the index fingertip.
func hand(at tip:V2,gap:Float,open:Bool = false,size s:Float = 0.2,depth:Float? = 0.45,tipDepth:Float? = 0.4) -> HandReading {
    var j = Array<V2?>(repeating:nil,count:21)
    let w = tip+V2(0.35,-1.75)*s
    j[0] = w
    let bases = [5:V2(-0.25,0.97),9:V2(0,1),13:V2(0.2,0.95),17:V2(0.42,0.85)]
    for (b,v) in bases {
        j[b] = w+v*s
        for k in 1...3 { j[b+k] = w+v*s*(open ? 1+0.3*Float(k) : 1+(k == 1 ? 0.25 : 0.1-0.1*Float(k))) }
    }
    if !open { j[6] = tip+V2(0,-0.5)*s; j[7] = tip+V2(0,-0.25)*s; j[8] = tip }
    let real = open ? j[8]! : tip
    let measured = HandReading(joints:j,depth:nil,tipDepth:nil).size
    j[4] = real+V2(gap*measured,0); j[3] = j[4]!+V2(0.1,-0.2)*s; j[2] = w+V2(-0.3,0.5)*s; j[1] = w+V2(-0.15,0.2)*s
    return HandReading(joints:j,depth:depth,tipDepth:tipDepth)
}

struct Sim {
    var t = 0.0, head = Pose(), stage = Stage(), hands = Hands(), events:[Stage.Event] = []
    mutating func run(_ seconds:Double,steady:Bool = true,_ make:(Double)->HandReading?) {
        let end = t+seconds; var n = 0
        while t < end {
            t += 1.0/60; n += 1
            if n % 2 == 0, let r = make(t) { hands.add([r],head:head,at:t-0.03) }
            events += stage.step(t,head:head,steady:steady,hands:&hands.slots)
        }
    }
    mutating func place() { run(6) { _ in nil } }
    func spot(_ p:V2) -> V2 { head.project(stage.panel.pose.p+stage.panel.pose.x*p.x+stage.panel.pose.y*p.y-head.p)! }
}

// Saved eye settings still decode and give the accepted numbers.
let saved = #"{"viewer":{"displayWidth":158.3635,"separation":68,"trayAligned":true,"leftX":2,"leftY":0,"rightX":0,"rightY":-1,"inset":1.5,"focal":45,"strength":1,"matched":true,"economy":true,"still":false},"twoHands":false,"ipd":63,"scale":1,"stereo":true,"hands":true,"dwell":false,"mesh":false,"darken":0.22,"distance":1.85}"#
let lens = try! JSONDecoder().decode(Lens.self,from:Data(saved.utf8))
check(lens.viewer.centers() == SIMD4(-32,6,34,5),"saved eye offsets are kept")
check(lens.viewer.warp == SIMD2(0.34,0.55),"lens correction is unchanged")
check(viewport(CGSize(width:1320,height:2868),scale:1) == CGSize(width:2868,height:1320),"full screen size")

// Placement.
var s = Sim(); s.run(3) { _ in nil }
check(s.stage.following,"window follows at first")
s.run(3) { _ in nil }
check(!s.stage.following && s.events.filter { $0 == .placed }.count == 1,"window is placed once the head is still")
let home = s.stage.panel.pose.p
s.head = Pose(x:V3(0.8,0,-0.6),y:V3(0,1,0),z:V3(0.6,0,0.8),p:V3(0.2,0,0)); s.run(1) { _ in nil }
check(len(s.stage.panel.pose.p-home) < 0.001,"window stays put when the head moves")
var lost = Sim(); lost.run(9,steady:false) { _ in nil }
check(lost.stage.following,"window waits for good room tracking")

// Tap.
s = Sim(); s.place(); let b = s.spot(Panel.button.center)
s.run(0.6) { _ in hand(at:b,gap:0.9) }
check(s.stage.hover > 0.9,"pointing at the button glows")
s.run(0.3) { _ in hand(at:b,gap:0.15) }
check(!s.stage.dimmed && s.stage.press > 0.8,"pinch presses without clicking yet")
s.run(0.3) { _ in hand(at:b,gap:0.9) }
check(s.stage.dimmed && s.events.filter { $0 == .tap }.count == 1,"opening the fingers clicks once")
s.run(1) { t in hand(at:b,gap:0.40+0.03*Float(sin(t*40))) }
check(s.events.filter { $0 == .tap }.count == 1,"half closed fingers never click")

// Lost hand must not click.
s = Sim(); s.place()
s.run(0.4) { _ in hand(at:b,gap:0.9) }; s.run(0.2) { _ in hand(at:b,gap:0.15) }; s.run(0.8) { _ in nil }
check(!s.events.contains(.tap),"a hand that disappears does not click")
s = Sim(); s.place()
s.run(0.4) { _ in hand(at:b,gap:0.9) }; s.run(0.2) { _ in hand(at:b,gap:0.15) }
s.run(0.15) { _ in nil }; s.run(0.1) { _ in hand(at:b,gap:0.15) }; s.run(0.2) { _ in hand(at:b,gap:0.9) }
check(s.events.filter { $0 == .tap }.count == 1,"a short dropout keeps the pinch")

// Drag.
s = Sim(); s.place(); let g = s.spot(V2(-0.15,0.10)); let before = s.stage.panel.pose.p
s.run(0.4) { _ in hand(at:g,gap:0.9) }
var start = s.t
s.run(0.8) { t in hand(at:g+V2(0.25,0)*Float(min(1,(t-start)/0.6)),gap:0.15) }
s.run(0.5) { _ in hand(at:g+V2(0.25,0),gap:0.9) }
let after = s.stage.panel.pose.p
check(after.x-before.x > 0.15 && after.x-before.x < 0.36,"pinch and move drags the window (\(after.x-before.x))")
check(!s.stage.dimmed,"dragging does not click")
check(abs(dot(s.stage.panel.pose.z,unit(s.head.p-after))-1) < 0.02,"dragged window faces the viewer")
s = Sim(); s.place(); s.run(0.4) { _ in hand(at:g,gap:0.9) }; start = s.t
s.run(1) { t in hand(at:g,gap:0.15,depth:0.5-0.2*Float(min(1,(t-start)/0.7))) }
check(len(s.stage.panel.pose.p) < 0.75,"pulling the pinch closer brings the window closer (\(len(s.stage.panel.pose.p)))")

// Bring here, and lying down.
s = Sim(); s.place()
s.head = Pose(x:V3(1,0,0),y:V3(0,0,1),z:V3(0,-1,0),p:V3(0,0,0))
s.run(2.5) { _ in hand(at:V2(-0.1,0.1),gap:0.9,open:true) }
let up = s.stage.panel.pose
check(up.p.y > 0.95,"open palm brings the window here, even on the ceiling")
check(dot(up.x,s.head.x) > 0.99 && dot(up.y,s.head.y) > 0.99,"window lines up with someone lying down")
check(s.events.filter { $0 == .placed }.count == 2,"holding the palm brings it once")
s = Sim(); s.place(); s.run(2) { t in hand(at:V2(0.4*Float(sin(t*4)),0.1),gap:0.9,open:true) }
check(s.events.filter { $0 == .placed }.count == 1,"a moving open hand is ignored")

// Fingertip touch at arm's length: pull close, then push through the button.
s = Sim(); s.place()
s.run(0.4) { _ in hand(at:g,gap:0.9) }; start = s.t
s.run(1) { t in hand(at:g,gap:0.15,depth:0.6-0.25*Float(min(1,(t-start)/0.7))) }
s.run(0.4) { _ in hand(at:g,gap:0.9,depth:0.35) }
let near = s.spot(Panel.button.center)
let wall = -(s.stage.panel.pose.p+s.stage.panel.pose.y*Panel.button.center.y).z
start = s.t
s.run(1) { t in hand(at:near,gap:0.9,tipDepth:wall-0.10+0.13*Float(min(1,(t-start)/0.6))) }
check(s.events.filter { $0 == .tap }.count == 1,"pushing a fingertip through the button clicks once")

// Tracking details.
var hs = Hands(); hs.add([hand(at:V2(-0.3,0),gap:1),hand(at:V2(0.3,0),gap:1)],head:Pose(),at:1)
hs.add([hand(at:V2(0.31,0),gap:1),hand(at:V2(-0.31,0),gap:1)],head:Pose(),at:1.03)
check(hs.slots[0].center.x < hs.slots[1].center.x,"two hands do not swap places")
check(hand(at:V2(0,0),gap:0.9,open:true).open && !hand(at:V2(0,0),gap:0.9).open,"open palm differs from pointing")
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
