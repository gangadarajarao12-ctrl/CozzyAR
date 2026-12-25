import Foundation

var failures = 0
func check(_ ok:Bool,_ name:String) { print(ok ? "PASS" : "FAIL",name); if !ok { failures += 1 } }

/// A plausible hand observation with configurable thumb-index gap, confidence, chirality and tilt.
func hand(at tip:V2,gap:Float,open:Bool = false,size s:Float = 0.2,side:HandSide = .right,
          depth:Float? = 0.45,tipDepth:Float? = 0.4,conf:Float = 1.0) -> HandObservation {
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
    let measured = HandObservation(joints:j,side:side,depth:nil,tipDepth:nil,conf:conf).palmScale
    j[4] = real+V2(gap*measured,0); j[3] = j[4]!+V2(0.1,-0.2)*s; j[2] = w+V2(-0.3,0.5)*s; j[1] = w+V2(-0.15,0.2)*s
    return HandObservation(joints:j,side:side,depth:depth,tipDepth:tipDepth,conf:conf)
}

let dock = Win(id:0,kind:.launcher,half:V2(0.3,0.17),spots:[Spot(id:"a",c:V2(-0.15,0.05),h:V2(0.05,0.05)),Spot(id:"b",c:V2(0.15,0.05),h:V2(0.05,0.05))],view:nil)
struct Sim {
    var t = 0.0, head = Pose(), desk = Desk(dock:dock), hands = HandGestureEngine(), events:[Desk.Event] = []
    mutating func run(_ seconds:Double,steady:Bool = true,_ make:(Double)->[HandObservation]) {
        let end = t+seconds; var n = 0
        while t < end {
            t += 1.0/60; n += 1
            if n%2 == 0 { let r = make(t); if !r.isEmpty { hands.ingest(r,head:head,at:t-0.03) } }
            events += desk.step(t,head:head,steady:steady,hands:&hands.slots)
        }
    }
    mutating func place() { run(6) { _ in [] } }
    mutating func web() -> Int {
        place(); desk.showDock(false,head:head)
        let id = desk.open(.web,half:V2(0.38,0.26),spots:[Spot(id:"x",c:V2(0.3,0.23),h:V2(0.02,0.02))],view:Area(c:V2(0,-0.02),h:V2(0.36,0.2025)),head:head)!
        run(1.2) { _ in [] }; events = []
        return id
    }
    func spot(_ id:Int,_ p:V2) -> V2 { let w = desk[id]!; return head.project(w.pose.p+(w.pose.x*p.x+w.pose.y*p.y)*w.size-head.p)! }
    mutating func pinch(_ at:V2) { run(0.4) { _ in [hand(at:at,gap:0.9)] }; run(0.25) { _ in [hand(at:at,gap:0.12)] }; run(0.3) { _ in [hand(at:at,gap:0.9)] } }
}

// Saved eye settings still decode and give the accepted numbers.
let saved = #"{"viewer":{"displayWidth":158.3635,"separation":68,"trayAligned":true,"leftX":2,"leftY":0,"rightX":0,"rightY":-1,"inset":1.5,"focal":45,"strength":1,"matched":true,"economy":true,"still":false},"twoHands":false,"ipd":63,"scale":1,"stereo":true,"hands":true,"dwell":false,"mesh":false,"darken":0.22,"distance":1.85}"#
let lens = try! JSONDecoder().decode(Lens.self,from:Data(saved.utf8))
check(lens.viewer.centers() == SIMD4(-32,6,34,5),"saved eye offsets are kept")
check(lens.viewer.warp == SIMD2(0.34,0.55),"lens correction is unchanged")
let fullScreen = viewport(CGSize(width:1320,height:2868),scale:1)
check(fullScreen.width == 2868 && fullScreen.height == 1320,"full screen size")

// Placement.
var s = Sim(); s.run(3) { _ in [] }
check(s.desk.following,"apps follow at first")
s.run(3) { _ in [] }
check(!s.desk.following && s.events == [.placed(0)],"apps are placed once the head is still")
let home = s.desk[0]!.pose.p
s.head = Pose(x:V3(0.8,0,-0.6),y:V3(0,1,0),z:V3(0.6,0,0.8),p:V3(0.2,0,0)); s.run(1) { _ in [] }
check(len(s.desk[0]!.pose.p-home) < 0.001,"apps stay put when the head moves")
var lost = Sim(); lost.run(9,steady:false) { _ in [] }
check(lost.desk.following,"placement waits for good room tracking")

// Click.
s = Sim(); s.place(); let b = s.spot(0,V2(0.15,0.05)); s.events = []
s.run(0.6) { _ in [hand(at:b,gap:0.9)] }
check(s.desk[0]!.hover > 0.9 && s.desk[0]!.lit == 1,"pointing at an app glows")
s.run(0.3) { _ in [hand(at:b,gap:0.12)] }
check(s.events.isEmpty && s.desk[0]!.press > 0.8,"pinch presses without clicking yet")
s.run(0.3) { _ in [hand(at:b,gap:0.9)] }
check(s.events == [.tap(0,"b")],"opening the fingers clicks once")
s.run(1) { t in [hand(at:b,gap:0.55+0.03*Float(sin(t*40)))] }
check(s.events.count == 1,"half closed fingers never click")
s = Sim(); s.place(); s.events = []
s.run(0.4) { _ in [hand(at:b,gap:0.9)] }; s.run(0.25) { _ in [hand(at:b,gap:0.12)] }; s.run(0.8) { _ in [] }
check(s.events.isEmpty,"a hand that disappears does not click")
s = Sim(); s.place(); s.events = []
s.run(0.4) { _ in [hand(at:b,gap:0.9)] }; s.run(0.25) { _ in [hand(at:b,gap:0.12)] }
s.run(0.15) { _ in [] }; s.run(0.15) { _ in [hand(at:b,gap:0.12)] }; s.run(0.25) { _ in [hand(at:b,gap:0.9)] }
check(s.events == [.tap(0,"b")],"a short dropout keeps the pinch")

// Websites: Pinching a page always clicks (even with slight hand wobble); dedicated 2-Finger Glide scrolls cleanly!
s = Sim(); var w = s.web(); s.pinch(s.spot(w,V2(0.18,-0.12)))
if case .click(let id,let uv)? = s.events.first { check(id == w && abs(uv.x-0.75) < 0.025 && abs(uv.y-0.747) < 0.03,"pinch clicks the right place on a page (\(uv.x), \(uv.y))") }
else { check(false,"pinch clicks a page") }

// Wobbling hand while pinching on YouTube still clicks without being hijacked into scrolling.
s = Sim(); w = s.web(); let pmW = s.spot(w,V2(0.12,-0.08)); s.events = []
s.run(0.35) { _ in [hand(at:pmW,gap:0.9)] }
s.run(0.22) { _ in [hand(at:pmW,gap:0.12)] }
s.run(0.22) { _ in [hand(at:pmW+V2(0.05,-0.04),gap:0.12)] }
s.run(0.25) { _ in [hand(at:pmW+V2(0.05,-0.04),gap:0.9)] }
check(s.events.count == 1 && { if case .click(let cid,_) = s.events[0] { return cid == w }; return false }(),"pinch + wobble on YouTube still clicks without scroll hijack")

// Dedicated Two-Finger Scroll pose (✌️ Index + Middle extended, Ring + Pinky curled):
func twoFingerHand(at tip:V2,s size:Float = 0.2,side:HandSide = .right) -> HandObservation {
    var j = hand(at:tip,gap:0.95,open:false,size:size,side:side).samples.map { $0?.pos }
    let w = j[0]!
    let dirM = V2(0,1)
    j[9] = w + dirM*size
    for k in 1...3 { j[9+k] = w + dirM*size*(1 + 0.3*Float(k)) }
    return HandObservation(joints:j,side:side,depth:0.45,tipDepth:nil,conf:1.0)
}
s = Sim(); w = s.web(); let m = s.spot(w,V2(0,0)); s.events = []
s.run(0.25) { _ in [twoFingerHand(at:m)] }; var start = s.t
s.run(0.75) { t in [twoFingerHand(at:m+V2(0,0.16)*Float(min(1,(t-start)/0.6)))] }
s.run(0.25) { _ in [hand(at:m+V2(0,0.16),gap:0.9,open:false)] }
var total = V2(0,0), clicks = 0
for e in s.events { if case .drag(_,_,let d) = e { total += d }; if case .click = e { clicks += 1 } }
check(total.y > 0.2 && clicks == 0,"two-finger glide scrolls a page without clicking (\(total.y))")
check(s.desk[w]!.pose.p.y > -0.02 && s.desk[w]!.pose.p.y < 0.02,"two-finger scrolling never moves the window")

// Move and resize.
s = Sim(); w = s.web(); let bar = s.spot(w,s.desk[w]!.barAt), before = s.desk[w]!.pose.p
s.run(0.4) { _ in [hand(at:bar,gap:0.9)] }; start = s.t
s.run(0.85) { t in [hand(at:bar+V2(0.25,0)*Float(min(1,(t-start)/0.6)),gap:0.12)] }; s.run(0.5) { _ in [hand(at:bar+V2(0.25,0),gap:0.9)] }
let after = s.desk[w]!.pose.p
check(after.x-before.x > 0.16 && after.x-before.x < 0.36 && s.events.contains(.placed(w)),"the bar moves the window (\(after.x-before.x))")
check(abs(dot(s.desk[w]!.pose.z,unit(s.head.p-after))-1) < 0.02,"a moved window faces the viewer")
s = Sim(); w = s.web(); s.run(0.4) { _ in [hand(at:bar,gap:0.9)] }; start = s.t
s.run(1) { t in [hand(at:bar,gap:0.12,depth:0.5-0.2*Float(min(1,(t-start)/0.7)))] }
check(len(s.desk[w]!.pose.p) < 0.85,"pulling the pinch closer brings the window closer (\(len(s.desk[w]!.pose.p)))")
s = Sim(); w = s.web(); let l = s.spot(w,V2(-0.2,0)), r = s.spot(w,V2(0.2,0))
s.run(0.4) { _ in [hand(at:l,gap:0.9,side:.left),hand(at:r,gap:0.9,side:.right)] }; start = s.t
s.run(1) { t in let k = V2(0.10,0)*Float(max(0,min(1,(t-start-0.3)/0.5))); return [hand(at:l-k,gap:0.12,side:.left),hand(at:r+k,gap:0.12,side:.right)] }
check(s.desk[w]!.sizeGoal > 1.25 && s.desk[w]!.sizeGoal < 1.85,"two hands resize the window (\(s.desk[w]!.sizeGoal))")

// Many windows, bring everything here, cinema.
s = Sim(); s.place(); s.desk.showDock(false,head:s.head)
var ids:[Int] = []
for _ in 0..<10 { if let i = s.desk.open(.web,half:V2(0.38,0.26),spots:[],view:nil,head:s.head) { ids.append(i) } }
check(ids.count == 8,"eight windows open, more are refused")
let dirs = ids.map { unit(s.desk[$0]!.goal.p) }
check(dirs.indices.allSatisfy { i in dirs.indices.allSatisfy { $0 == i || len(dirs[i]-dirs[$0]) > 0.45 } },"new windows never cover each other")
s.head = Pose(x:V3(1,0,0),y:V3(0,0,1),z:V3(0,-1,0),p:V3(0,0,0))
_ = s.desk.bringAll(head:s.head); s.run(2) { _ in [] }
let up = s.desk[ids[0]]!.pose
check(up.p.y > 1.05 && dot(up.y,s.head.y) > 0.99,"bring here works lying down, facing the ceiling")
s = Sim(); w = s.web(); let normal = s.desk[w]!.goal.p
s.desk.cinema(w,head:s.head); s.run(1.5) { _ in [] }
check(s.desk.dim > 0.95 && s.desk[w]!.size > 2.8 && len(s.desk[w]!.pose.p) > 2.3,"cinema makes a big screen in a dark room")
s.desk.cinema(w,head:s.head); s.run(1.5) { _ in [] }
check(s.desk.dim < 0.05 && len(s.desk[w]!.pose.p-normal) < 0.01,"leaving cinema puts everything back")

// Open palm (now tolerant of a missing/occluded pinky, tighter hold guard avoids accidental waves).
s = Sim(); w = s.web(); s.run(1.35) { _ in [hand(at:V2(-0.1,0.1),gap:0.9,open:true)] }
check(s.desk[0]!.shown && s.events.filter { $0 == .palm }.count == 1,"open palm shows the apps once")
s.run(0.6) { _ in [] }; s.run(1.35) { _ in [hand(at:V2(-0.1,0.1),gap:0.9,open:true)] }
check(!s.desk[0]!.shown,"open palm again hides the apps")
s = Sim(); w = s.web(); s.run(2) { t in [hand(at:V2(0.4*Float(sin(t*4)),0.1),gap:0.9,open:true)] }
check(!s.events.contains(.palm),"a moving open hand is ignored")
var threeFinger = hand(at:V2(0,0),gap:0.9,open:true)
for i in 17...20 { threeFinger.samples[i] = nil }
check(threeFinger.isOpenPalm,"open palm works with 3 of 4 straight fingers (missing pinky)")

// Fingertip touch.
s = Sim(); s.place(); s.desk.change(0) { $0.goal = Pose.facing(Pose(),at:V3(0,0,-0.45)) }; s.run(1) { _ in [] }; s.events = []
let near = s.spot(0,V2(0.15,0.05)); start = s.t
let wall = -(s.desk[0]!.pose.p+s.desk[0]!.pose.x*0.15).z
s.run(1) { t in [hand(at:near,gap:0.9,tipDepth:wall-0.10+0.13*Float(min(1,(t-start)/0.6)))] }
check(s.events == [.tap(0,"b")],"pushing a fingertip through an app opens it once")

// Lens and picture maths for live websites.
let wp = V2(0.34,0.55)
for v in [V2(0.1,0.05),V2(0.5,-0.3),V2(-0.7,0.2)] {
    let g = throughLens(v,wp), q = (g*g).sum(); check(len(g*(1+q*(wp.x+q*wp.y))-v) < 1e-4,"lens maths runs backwards exactly")
}
let sq = [V2(0,0),V2(512,0),V2(512,288),V2(0,288)], to = [V2(100,90),V2(290,80),V2(280,210),V2(110,200)]
let hm = homography(sq,to)!
check(zip(sq,to).allSatisfy { p,q in let x = Double(p.x), y = Double(p.y), k = hm[6]*x+hm[7]*y+1
    return abs((hm[0]*x+hm[1]*y+hm[2])/k-Double(q.x)) < 0.01 && abs((hm[3]*x+hm[4]*y+hm[5])/k-Double(q.y)) < 0.01 },"websites are fitted onto the glass")
check(destination("lofi music",youtube:true)?.absoluteString == "https://m.youtube.com/results?search_query=lofi%20music","YouTube search")
check(destination("wikipedia.org",youtube:false)?.absoluteString == "https://wikipedia.org" && destination(" ",youtube:false) == nil,"web address")

// Games.
var g = Bubbles(); g.start(0); var tt = 0.0
while tt < 5 { tt += 1.0/60; _ = g.step(tt,head:Pose(),tips:[]) }
check(g.balls.count >= 5,"bubbles appear in the room")
let target = g.balls[0]; check(g.shoot(V3(0,0,0),unit(target.p)) && g.score == 1,"pinching a bubble pops it")
_ = g.step(tt+0.3,head:Pose(),tips:[g.balls[0].p]); check(g.score == 2,"touching a bubble pops it")
_ = g.step(61,head:Pose(),tips:[]); check(!g.playing && g.best == 2,"the round ends after a minute")
var mem = Memory(); let pair = mem.cards.indices.filter { mem.cards[$0] == mem.cards[0] }, other = mem.cards.firstIndex { $0 != mem.cards[0] }!
mem.flip(0,0); mem.flip(other,0); check(mem.open.count == 2 && mem.done.isEmpty,"wrong pair stays visible briefly")
mem.step(2); check(mem.open.isEmpty,"wrong pair turns back"); mem.flip(pair[0],3); mem.flip(pair[1],3); check(mem.done.count == 2,"matching pair stays open")

// Brand-new gesture engine unit tests.
var hs = HandGestureEngine()
hs.ingest([hand(at:V2(-0.3,0),gap:1,side:.left),hand(at:V2(0.3,0),gap:1,side:.right)],head:Pose(),at:1)
hs.ingest([hand(at:V2(0.31,0),gap:1,side:.left),hand(at:V2(-0.31,0),gap:1,side:.right)],head:Pose(),at:1.03)
check(hs.slots[0].side == .left && hs.slots[1].side == .right && hs.slots[0].center.x > 0,"chirality locks left and right hands even when they cross")

var pm = PinchMachine(close:0.38,releaseGap:0.14)
check(pm.step((0.05,1.0),at:1.0) == .none && !pm.closed,"one collapsed fingertip sample does not start a pinch")
check(pm.step((0.08,1.0),at:1.04) == .began && pm.closed && pm.progress == 1,"two confident samples start a pinch")
check(pm.step((0.95,0.12),at:1.08) == .none && pm.closed,"very low-confidence spike does not release a pinch")
check(pm.step((0.95,1.0),at:1.12) == .ended && !pm.closed,"wide confident opening releases cleanly")
var gentleOpen = PinchMachine(close:0.38,releaseGap:0.14)
_ = gentleOpen.step((0.15,1.0),at:1.0); _ = gentleOpen.step((0.15,1.0),at:1.04)
check(gentleOpen.step((0.55,1.0),at:1.08) == .none && gentleOpen.closed,"single borderline open frame holds the pinch")
check(gentleOpen.step((0.58,1.0),at:1.12) == .ended && !gentleOpen.closed,"two borderline open frames release cleanly")

var sep = PinchMachine(close:0.28,releaseGap:0.15)
_ = sep.step((0.15,1.0),at:2.0)
_ = sep.expire(at:2.6)
check(sep.step((0.15,1.0),at:2.64) == .none,"a returning hand cannot complete an old pinch")

var staleTip = TrackedHand()
staleTip.ingest(hand(at:V2(0,0),gap:1),head:Pose(),at:4)
var hiddenTip = hand(at:V2(0.1,0),gap:1); hiddenTip.samples[Joint.indexTip] = nil
staleTip.ingest(hiddenTip,head:Pose(),at:4.4)
check(staleTip.alive(4.4) && !staleTip.canPoint(4.4),"missing index tip keeps hand visible without phantom pointer")

let fullHand = hand(at:V2(0,0),gap:1)
var partialHand = fullHand
for i in [1,2,3,4,6,7,8,10,11,12,14,15,16,18,19,20] { partialHand.samples[i] = nil }
check(len(fullHand.palmCenter(head:Pose())!-partialHand.palmCenter(head:Pose())!) < 0.001,"finger occlusion does not move palm center")

// Pre-pinch aim lock: drifting thumb/index while closing stays pinned to the hovered target.
var lockHand = TrackedHand(close:0.28,releaseGap:0.15)
lockHand.ingest(hand(at:V2(0,0),gap:0.95),head:Pose(),at:10.0)
lockHand.ingest(hand(at:V2(0,0),gap:0.92),head:Pose(),at:10.04)
let beforeClose = lockHand.rawPointer(10.04)
lockHand.ingest(hand(at:V2(0.06,-0.05),gap:0.42),head:Pose(),at:10.08)
lockHand.ingest(hand(at:V2(0.08,-0.06),gap:0.12),head:Pose(),at:10.12)
check(len(lockHand.clickAim(at:10.12)-beforeClose) < 0.04,"pre-pinch aim lock prevents closing drift from missing the button")

// Tilt resilience: collapsing horizontal palm width preserves non-zero scale from finger bone spans.
var tilted = hand(at:V2(0,0),gap:0.9,open:true)
tilted.samples[Joint.littleBase] = tilted.samples[Joint.indexBase]
tilted.samples[Joint.middleBase] = nil
check(tilted.palmScale > 0.10,"tilted palm keeps stable scale from finger spans")

// Magnetic button assist & 2-tap auto-calibration.
let btn = Spot(id:"ok",c:V2(0.10,0.05),h:V2(0.04,0.04))
let snapped = snapToSpot(V2(0.12,0.06),spots:[btn])!
check(snapped.spot == 0 && len(snapped.point-btn.c) < len(V2(0.12,0.06)-btn.c),"magnetic snap gently pulls hover toward button center")
// Realistic back-of-hand pinch (0.34 gap + 0.24 contact dip) still triggers cleanly without LiDAR wall-bleed penalty.
var realPinch = PinchMachine(close:0.38,releaseGap:0.14)
_ = realPinch.step((0.88,0.8),at:5.0)
_ = realPinch.step((0.34,0.6),at:5.04)
check(realPinch.step((0.34,0.24),at:5.08) == .began && realPinch.closed,"back-of-hand pinch with contact confidence dip still triggers")
var wallBleed = hand(at:V2(0,0),gap:0.28,tipDepth:0.42)
wallBleed.thumbDepth = 1.25
check((wallBleed.pinchMetric?.value ?? 1) < 0.32,"noisy LiDAR background depth behind a fingertip does not block a pinch")

// App-icon pinch never turns into dragging the dock even if hand drifts during release.
var iconDrift = Sim(); iconDrift.place(); let ib = iconDrift.spot(0,V2(0.15,0.05)); iconDrift.events = []
iconDrift.run(0.35) { _ in [hand(at:ib,gap:0.9)] }
iconDrift.run(0.22) { _ in [hand(at:ib,gap:0.15)] }
iconDrift.run(0.22) { _ in [hand(at:ib+V2(0.08,-0.06),gap:0.15)] }
iconDrift.run(0.25) { _ in [hand(at:ib+V2(0.08,-0.06),gap:0.9)] }
check(iconDrift.events == [.tap(0,"b")],"drifting slightly while pinching an app icon still clicks instead of moving the dock")

let cal = PinchMachine.calibratedThreshold(openSample:0.92,closedSample:0.26)
check(cal > 0.45 && cal < 0.56,"2-tap auto-calibration computes personal threshold")

// MediaPipe 3D metric worldLandmarks: real 3D pinch, fake 2D crossing rejection, cm readout, 3D palm & open palm.
func worldHand(thumb:V3,index:V3,extended:Bool = false) -> [V3?] {
    var w:[V3?] = Array(repeating:V3(0,0,0),count:21)
    w[0] = V3(0,0,0)                      // wrist
    w[5] = V3(-0.032,0.085,0)             // index MCP
    w[6] = V3(-0.032,0.115,0)             // index PIP
    w[7] = mix(w[6]!,index,0.5)           // index DIP
    w[8] = index                          // index TIP
    w[9] = V3(0,0.090,0)                  // middle MCP
    w[10] = V3(0,0.125,0)                 // middle PIP
    w[11] = extended ? V3(0,0.147,0) : V3(0,0.125,-0.025)
    w[12] = extended ? V3(0,0.165,0) : V3(0,0.115,-0.042)
    w[13] = V3(0.028,0.082,0)             // ring MCP
    w[14] = V3(0.028,0.112,0)
    w[15] = extended ? V3(0.028,0.132,0) : V3(0.028,0.112,-0.024)
    w[16] = extended ? V3(0.028,0.150,0) : V3(0.028,0.102,-0.040)
    w[17] = V3(0.052,0.070,0)             // pinky MCP
    w[18] = V3(0.052,0.095,0)
    w[19] = extended ? V3(0.052,0.113,0) : V3(0.052,0.095,-0.022)
    w[20] = extended ? V3(0.052,0.128,0) : V3(0.052,0.086,-0.036)
    w[4] = thumb
    return w
}
var mpPinch = hand(at:V2(0,0),gap:0.90)
mpPinch.engine = .mediapipe
mpPinch.worldPoints = worldHand(thumb:V3(-0.020,0.130,0),index:V3(-0.025,0.145,0))
check((mpPinch.pinchMeters ?? 1) < 0.025 && (mpPinch.pinchMetric?.value ?? 1) < 0.25,"MediaPipe 3D detects real metric pinch even if 2D points look open")

var mpFake2DOverlap = hand(at:V2(0,0),gap:0.05)
mpFake2DOverlap.engine = .mediapipe
mpFake2DOverlap.worldPoints = worldHand(thumb:V3(-0.025,0.145,0),index:V3(-0.025,0.145,-0.075))
check((mpFake2DOverlap.pinchMeters ?? 0) > 0.07 && (mpFake2DOverlap.pinchMetric?.value ?? 0) > 0.60,"MediaPipe 3D rejects fake 2D crossing separated by depth")

var mpOpenPalm = hand(at:V2(0,0),gap:0.10)
mpOpenPalm.engine = .mediapipe
mpOpenPalm.worldPoints = worldHand(thumb:V3(-0.085,0.060,0),index:V3(-0.032,0.158,0),extended:true)
check(mpOpenPalm.isOpenPalm,"MediaPipe 3D recognizes open palm from metric bone lengths")

var mpScrollPose = hand(at:V2(0,0),gap:0.90)
mpScrollPose.engine = .mediapipe
mpScrollPose.worldPoints = worldHand(thumb:V3(-0.075,0.070,0),index:V3(-0.032,0.158,0),extended:false)
mpScrollPose.worldPoints?[10] = V3(0,0.125,0); mpScrollPose.worldPoints?[11] = V3(0,0.147,0); mpScrollPose.worldPoints?[12] = V3(0,0.165,0)
check(mpScrollPose.isTwoFingerScrollPose && !mpScrollPose.isOpenPalm,"MediaPipe 3D recognizes two-finger scroll pose from 3D curl angles")

var mpTilt = hand(at:V2(0,0),gap:0.90)
mpTilt.engine = .mediapipe
mpTilt.worldPoints = worldHand(thumb:V3(-0.020,0.130,0),index:V3(-0.025,0.145,0))
mpTilt.worldPoints?[5] = V3(0,0.085,0)
mpTilt.worldPoints?[17] = V3(0,0.085,0.06)
check((mpTilt.palmScale3D ?? 0) > 0.08,"MediaPipe 3D palm scale remains stable when hand rotates sideways")
check(TrackerMode.allCases == [.fusion,.mediapipe3D,.appleVision],"tracker mode exposes Fusion, 3D MP, and Vision")

// TrackerArbiter sticky Fusion hysteresis (replaces duplicated unlocked counters in HandEye).
var arb = TrackerArbiter(mode:.fusion)
check(arb.shouldTryMediaPipe && !arb.recordMediaPipe(handsFound:false) && !arb.usingFallback,"1-frame MP3D miss stays on MP3D without double-running Vision")
check(!arb.recordMediaPipe(handsFound:false) && !arb.recordMediaPipe(handsFound:false),"2-3 consecutive MP3D misses hold without flickering")
check(arb.recordMediaPipe(handsFound:false) && arb.usingFallback && !arb.shouldTryMediaPipe,"4th consecutive MP3D miss switches cleanly to sticky Vision fallback")
for _ in 0..<5 { arb.recordVisionFallbackFrame() }
check(!arb.shouldTryMediaPipe,"Vision fallback stays sticky during 5 frames")
arb.recordVisionFallbackFrame()
check(arb.shouldTryMediaPipe,"6th Vision fallback frame probes MP3D again")
check(!arb.recordMediaPipe(handsFound:true) && !arb.usingFallback && arb.mpMisses == 0,"MP3D finding a hand restores primary mode cleanly")
check(arb.recordMediaPipeUnavailable() && arb.usingFallback,"unavailable MP3D falls back immediately to Vision")
arb.setMode(.appleVision)
check(!arb.shouldTryMediaPipe && !arb.usingFallback && arb.mpMisses == 0,"switching tracker mode resets hysteresis counters")

// Mid-pinch tip occlusion, dim room, keyboard placement, cinema reach, FOV, touch latency.
var occludedPinch = Sim(); occludedPinch.place(); let oc = occludedPinch.spot(0,V2(0.15,0.05)); occludedPinch.events = []
occludedPinch.run(0.3) { _ in [hand(at:oc,gap:0.9)] }
occludedPinch.run(0.22) { _ in [hand(at:oc,gap:0.12)] }
var tipHidden = hand(at:oc,gap:0.12); tipHidden.samples[Joint.indexTip] = nil
occludedPinch.run(0.20) { _ in [tipHidden] }
occludedPinch.run(0.25) { _ in [hand(at:oc,gap:0.9)] }
check(occludedPinch.events == [.tap(0,"b")],"brief index-tip occlusion mid-pinch does not drop the click")

var dimPinch = Sim(); dimPinch.run(5,steady:false) { _ in [] }
let db = dimPinch.spot(0,V2(0.15,0.05)); dimPinch.events = []
dimPinch.run(0.3,steady:false) { _ in [hand(at:db,gap:0.9)] }
dimPinch.run(0.22,steady:false) { _ in [hand(at:db,gap:0.12)] }
dimPinch.run(0.25,steady:false) { _ in [hand(at:db,gap:0.9)] }
check(dimPinch.events == [.tap(0,"b")],"dock remains clickable in a dim room before tracking stabilizes")

var keySim = Sim(); let kw = keySim.web()
let kb = keySim.desk.openKeyboard(under:kw,half:V2(0.27,0.158),spots:[],head:keySim.head)
let webWin = keySim.desk[kw]!, keyWin = keySim.desk[kb]!
let webBottomAngle = atan2(webWin.goal.p.y - webWin.half.y*webWin.size, -webWin.goal.p.z)
let keyTopAngle = atan2(keyWin.goal.p.y + keyWin.half.y*keyWin.size, -keyWin.goal.p.z)
check(keyTopAngle < webBottomAngle - 0.01,"keyboard sits cleanly below the browser window without overlapping")

var cinKey = Sim(); let ckw = cinKey.web()
cinKey.desk.cinema(ckw,head:cinKey.head)
let ckb = cinKey.desk.openKeyboard(under:ckw,half:V2(0.27,0.158),spots:[],head:cinKey.head)
let ckbDist = len(cinKey.desk[ckb]!.goal.p-cinKey.head.p)
check(ckbDist < 1.0,"keyboard stays within readable reach in cinema mode (\(ckbDist))")

var fovSim = Sim(); fovSim.place(); fovSim.desk.showDock(false,head:fovSim.head)
_ = fovSim.desk.open(.bubbles,half:V2(0.25,0.15),spots:[],head:fovSim.head)!
let sideId = fovSim.desk.open(.memory,half:V2(0.25,0.20),spots:[],head:fovSim.head)!
let sideDir = unit(fovSim.desk[sideId]!.goal.p)
check(abs(atan2(sideDir.x,-sideDir.z)) <= 0.65,"second window opens comfortably inside the lens field of view")

var slowTip = Sim(); slowTip.place(); slowTip.desk.change(0) { $0.goal = Pose.facing(Pose(),at:V3(0,0,-0.45)) }; slowTip.run(1) { _ in [] }; slowTip.events = []
let sn = slowTip.spot(0,V2(0.15,0.05)); let sw = -(slowTip.desk[0]!.pose.p+slowTip.desk[0]!.pose.x*0.15).z
slowTip.t += 1.0/60
var slowDesk = slowTip.desk, slowHands = slowTip.hands
let st1 = slowTip.t, sh1 = slowTip.head
slowHands.ingest([hand(at:sn,gap:0.9,tipDepth:sw-0.10)],head:sh1,at:st1-0.17)
slowTip.events += slowDesk.step(st1,head:sh1,steady:true,hands:&slowHands.slots)
slowTip.t += 1.0/60
let st2 = slowTip.t, sh2 = slowTip.head
slowHands.ingest([hand(at:sn,gap:0.9,tipDepth:sw+0.02)],head:sh2,at:st2-0.17)
slowTip.events += slowDesk.step(st2,head:sh2,steady:true,hands:&slowHands.slots)
check(slowTip.events == [.tap(0,"b")],"fingertip touch handles 170 ms camera/Vision latency")

// VR pose packet, room mood cycle, Bubble Pop combo streak.
let posePacket = Pose().vrPacket()
check(posePacket.hasPrefix("pose:1.00000,0.00000,0.00000,0.00000,0.0000,0.0000,0.0000") && posePacket.count < 220,"identity VR pose packet matches PC/stereo.py format")
let turned = Pose(x:V3(0,0,-1),y:V3(0,1,0),z:V3(1,0,0),p:V3(9,0,0))
let tq = turned.quaternion
check(abs(tq.w*tq.w+tq.x*tq.x+tq.y*tq.y+tq.z*tq.z-1) < 0.001 && turned.vrPacket().contains(",2.5000,"),"turned VR pose stays unit-length and clamps extreme translation")
check(nextMood(0) == 0.55 && nextMood(0.55) == 0.88 && nextMood(0.88) == 0,"room mood cycles clear -> twilight -> cinema dark -> clear")
var combo = Bubbles(); combo.start(0)
var ct = 0.0
while ct < 4 { ct += 1.0/60; _ = combo.step(ct,head:Pose(),tips:[]) }
let cb0 = unit(combo.balls[0].p), cb1 = unit(combo.balls[1].p)
_ = combo.shoot(V3(0,0,0),cb0,at:1.0)
_ = combo.shoot(V3(0,0,0),cb1,at:2.2)
check(combo.streak == 2 && combo.bestStreak == 2,"rapid bubble pops build a combo streak")

// Vision Pro Look + Pinch mode: head aims at button "b" while hand pinches far off to the side.
var gazeSim = Sim()
gazeSim.desk.aimMode = .gazePinch
gazeSim.place()
let aimDir = unit(V3(0.15,0.05,-0.95))
let aimX = unit(cross(V3(0,1,0), -aimDir))
let aimY = cross(-aimDir, aimX)
gazeSim.head = Pose(x:aimX,y:aimY,z:-aimDir,p:V3(0,0,0))
gazeSim.events = []
let offHand = V2(-0.35,-0.30)
gazeSim.run(0.35) { _ in [hand(at:offHand,gap:0.95)] }
gazeSim.run(0.25) { _ in [hand(at:offHand,gap:0.12)] }
gazeSim.run(0.30) { _ in [hand(at:offHand,gap:0.95)] }
check(gazeSim.events == [.tap(0,"b")],"Look + Pinch clicks the looked-at button even when hand pinches low/off-axis")

// Relaxed hand with thumb tucked close to palm must not trigger Open Palm.
var tucked = hand(at:V2(0,0),gap:0.9,open:true)
tucked.samples[Joint.thumbTip] = tucked.samples[Joint.middleBase]
check(!tucked.isOpenPalm,"tucked thumb stops relaxed hand from falsely triggering open palm")

// Exact reproducer from iPhone headset screenshot: curled index (preparing to pinch) + middle/ring/pinky open must NOT trigger Open Palm!
var bentIndex = hand(at:V2(0,0),gap:0.75,open:true)
let mcp5 = bentIndex.samples[5]!.pos
bentIndex.samples[6] = JointSample(pos:mcp5+V2(-0.01,0.05),conf:1)
bentIndex.samples[7] = JointSample(pos:mcp5+V2(-0.02,0.02),conf:1)
bentIndex.samples[8] = JointSample(pos:mcp5+V2(-0.02,0.00),conf:1)
check((bentIndex.fingerCurl(Joint.indexBase) ?? 0) > 0.50,"bent index finger curl reads curled (> 0.50)")
check(!bentIndex.isOpenPalm,"curled index + 3 open fingers never falsely triggers Open Palm")

// Air-Tap fallback: isolated quick index flex clicks cleanly even when thumb is apart/hidden; whole-fist does not.
var airSim = Sim(); airSim.place(); let ab = airSim.spot(0,V2(0.15,0.05)); airSim.events = []
func airHand(at target:V2,curled:Bool) -> HandObservation {
    var obs = hand(at:target,gap:0.95,open:false)
    if curled {
        let m5 = obs.samples[5]!.pos
        obs.samples[6] = JointSample(pos:m5+V2(0,0.05),conf:1)
        obs.samples[7] = JointSample(pos:m5+V2(0,0.02),conf:1)
        obs.samples[8] = JointSample(pos:m5+V2(0,-0.01),conf:1)
        obs.samples[4] = JointSample(pos:obs.samples[0]!.pos+V2(-0.18,0.18),conf:1) // wide open thumb (no pinch!)
    } else {
        obs.samples[4] = JointSample(pos:obs.samples[0]!.pos+V2(-0.18,0.18),conf:1)
    }
    return obs
}
airSim.run(0.20) { _ in [airHand(at:ab,curled:false)] }
airSim.run(0.14) { _ in [airHand(at:ab,curled:true)] }
check(airSim.events == [.tap(0,"b")],"isolated quick index Air-Tap clicks cleanly when thumb is apart")

// Closing the whole fist (index + middle curling together) must NOT fire Air-Tap.
var fistSim = Sim(); fistSim.place(); let fb = fistSim.spot(0,V2(0.15,0.05)); fistSim.events = []
func twoUpHand(at target:V2) -> HandObservation { twoFingerHand(at:target) }
var fistCurled = airHand(at:fb,curled:true)
let m9 = fistCurled.samples[9]!.pos
fistCurled.samples[10] = JointSample(pos:m9+V2(0,0.04),conf:1)
fistCurled.samples[11] = JointSample(pos:m9+V2(0,0.01),conf:1)
fistCurled.samples[12] = JointSample(pos:m9+V2(0,-0.02),conf:1)
fistSim.run(0.15) { _ in [twoUpHand(at:fb)] }
fistSim.run(0.15) { _ in [fistCurled] }
check(fistSim.events.isEmpty,"closing middle finger along with index never triggers accidental Air-Tap")

// Dock space between icons stays passthrough so YouTube behind an open Dock stays clickable.
var ptSim = Sim(); let ptWeb = ptSim.web()
ptSim.desk.showDock(true,head:ptSim.head); ptSim.run(0.5) { _ in [] }; ptSim.events = []
let betweenDock = ptSim.spot(ptWeb,V2(0,-0.05))
ptSim.pinch(betweenDock)
check(ptSim.events.contains { if case .click(let id,_) = $0 { return id == ptWeb }; return false },"pinch aimed between Dock icons reaches background YouTube cleanly")

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
