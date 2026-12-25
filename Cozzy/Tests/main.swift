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

let dock = Win(id:0,kind:.launcher,half:V2(0.3,0.17),spots:[Spot(id:"a",c:V2(-0.15,0.05),h:V2(0.05,0.05)),Spot(id:"b",c:V2(0.15,0.05),h:V2(0.05,0.05))],view:nil)
struct Sim {
    var t = 0.0, head = Pose(), desk = Desk(dock:dock), hands = Hands(), events:[Desk.Event] = []
    mutating func run(_ seconds:Double,steady:Bool = true,_ make:(Double)->[HandReading]) {
        let end = t+seconds; var n = 0
        while t < end {
            t += 1.0/60; n += 1
            if n%2 == 0 { let r = make(t); if !r.isEmpty { hands.add(r,head:head,at:t-0.03) } }
            events += desk.step(t,head:head,steady:steady,hands:&hands.slots)
        }
    }
    mutating func place() { run(6) { _ in [] } }
    /// Places, hides the dock and opens one web window.
    mutating func web() -> Int {
        place(); desk.showDock(false,head:head)
        let id = desk.open(.web,half:V2(0.38,0.26),spots:[Spot(id:"x",c:V2(0.3,0.23),h:V2(0.02,0.02))],view:Area(c:V2(0,-0.02),h:V2(0.36,0.2025)),head:head)!
        run(1.2) { _ in [] }; events = []
        return id
    }
    func spot(_ id:Int,_ p:V2) -> V2 { let w = desk[id]!; return head.project(w.pose.p+(w.pose.x*p.x+w.pose.y*p.y)*w.size-head.p)! }
    mutating func pinch(_ at:V2) { run(0.4) { _ in [hand(at:at,gap:0.9)] }; run(0.2) { _ in [hand(at:at,gap:0.15)] }; run(0.25) { _ in [hand(at:at,gap:0.9)] } }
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
s.run(0.3) { _ in [hand(at:b,gap:0.15)] }
check(s.events.isEmpty && s.desk[0]!.press > 0.8,"pinch presses without clicking yet")
s.run(0.3) { _ in [hand(at:b,gap:0.9)] }
check(s.events == [.tap(0,"b")],"opening the fingers clicks once")
s.run(1) { t in [hand(at:b,gap:0.40+0.03*Float(sin(t*40)))] }
check(s.events.count == 1,"half closed fingers never click")
s = Sim(); s.place(); s.events = []
s.run(0.4) { _ in [hand(at:b,gap:0.9)] }; s.run(0.2) { _ in [hand(at:b,gap:0.15)] }; s.run(0.8) { _ in [] }
check(s.events.isEmpty,"a hand that disappears does not click")
s = Sim(); s.place(); s.events = []
s.run(0.4) { _ in [hand(at:b,gap:0.9)] }; s.run(0.2) { _ in [hand(at:b,gap:0.15)] }
s.run(0.15) { _ in [] }; s.run(0.1) { _ in [hand(at:b,gap:0.15)] }; s.run(0.2) { _ in [hand(at:b,gap:0.9)] }
check(s.events == [.tap(0,"b")],"a short dropout keeps the pinch")

// Websites.
s = Sim(); var w = s.web(); s.pinch(s.spot(w,V2(0.18,-0.12)))
if case .click(let id,let uv)? = s.events.first { check(id == w && abs(uv.x-0.75) < 0.02 && abs(uv.y-0.747) < 0.03,"pinch clicks the right place on a page (\(uv.x), \(uv.y))") }
else { check(false,"pinch clicks a page") }
s = Sim(); w = s.web(); let m = s.spot(w,V2(0,0)); s.run(0.4) { _ in [hand(at:m,gap:0.9)] }; var start = s.t
s.run(0.8) { t in [hand(at:m+V2(0,0.15)*Float(min(1,(t-start)/0.6)),gap:0.15)] }; s.run(0.3) { _ in [hand(at:m+V2(0,0.15),gap:0.9)] }
var total = V2(0,0), clicks = 0
for e in s.events { if case .drag(_,_,let d) = e { total += d }; if case .click = e { clicks += 1 } }
check(total.y > 0.25 && total.y < 0.5 && clicks == 0,"pinch and move scrolls a page without clicking (\(total.y))")
check(s.desk[w]!.pose.p.y > -0.02 && s.desk[w]!.pose.p.y < 0.02,"scrolling does not move the window")

// Move and resize.
s = Sim(); w = s.web(); let bar = s.spot(w,s.desk[w]!.barAt), before = s.desk[w]!.pose.p
s.run(0.4) { _ in [hand(at:bar,gap:0.9)] }; start = s.t
s.run(0.8) { t in [hand(at:bar+V2(0.25,0)*Float(min(1,(t-start)/0.6)),gap:0.15)] }; s.run(0.5) { _ in [hand(at:bar+V2(0.25,0),gap:0.9)] }
let after = s.desk[w]!.pose.p
check(after.x-before.x > 0.18 && after.x-before.x < 0.36 && s.events.contains(.placed(w)),"the bar moves the window (\(after.x-before.x))")
check(abs(dot(s.desk[w]!.pose.z,unit(s.head.p-after))-1) < 0.02,"a moved window faces the viewer")
s = Sim(); w = s.web(); s.run(0.4) { _ in [hand(at:bar,gap:0.9)] }; start = s.t
s.run(1) { t in [hand(at:bar,gap:0.15,depth:0.5-0.2*Float(min(1,(t-start)/0.7)))] }
check(len(s.desk[w]!.pose.p) < 0.8,"pulling the pinch closer brings the window closer (\(len(s.desk[w]!.pose.p)))")
s = Sim(); w = s.web(); let l = s.spot(w,V2(-0.2,0)), r = s.spot(w,V2(0.2,0))
s.run(0.4) { _ in [hand(at:l,gap:0.9),hand(at:r,gap:0.9)] }; start = s.t
s.run(1) { t in let k = V2(0.10,0)*Float(max(0,min(1,(t-start-0.3)/0.5))); return [hand(at:l-k,gap:0.15),hand(at:r+k,gap:0.15)] }
check(s.desk[w]!.sizeGoal > 1.3 && s.desk[w]!.sizeGoal < 1.8,"two hands resize the window (\(s.desk[w]!.sizeGoal))")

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

// Open palm.
s = Sim(); w = s.web(); s.run(1.6) { _ in [hand(at:V2(-0.1,0.1),gap:0.9,open:true)] }
check(s.desk[0]!.shown && s.events.filter { $0 == .palm }.count == 1,"open palm shows the apps once")
s.run(0.6) { _ in [] }; s.run(1.6) { _ in [hand(at:V2(-0.1,0.1),gap:0.9,open:true)] }
check(!s.desk[0]!.shown,"open palm again hides the apps")
s = Sim(); w = s.web(); s.run(2) { t in [hand(at:V2(0.4*Float(sin(t*4)),0.1),gap:0.9,open:true)] }
check(!s.events.contains(.palm),"a moving open hand is ignored")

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

// Tracking details.
var hs = Hands(); hs.add([hand(at:V2(-0.3,0),gap:1),hand(at:V2(0.3,0),gap:1)],head:Pose(),at:1)
hs.add([hand(at:V2(0.31,0),gap:1),hand(at:V2(-0.31,0),gap:1)],head:Pose(),at:1.03)
check(hs.slots[0].center.x < hs.slots[1].center.x,"two hands do not swap places")
check(hand(at:V2(0,0),gap:0.9,open:true).open && !hand(at:V2(0,0),gap:0.9).open,"open palm differs from pointing")
// Recognition glitches must not become clicks.
var noisyPinch = Pinch()
check(noisyPinch.read(0.05,1) == .none && !noisyPinch.closed,"one collapsed fingertip sample does not start a pinch")
_ = noisyPinch.read(0.1,1.04)
check(noisyPinch.closed,"two consistent samples start a pinch")
check(noisyPinch.read(1.0,1.08) == .none && noisyPinch.closed,"one open outlier does not release a pinch")
check(noisyPinch.read(1.0,1.12) == .ended,"two open samples release once")
var interruptedPinch = Pinch()
_ = interruptedPinch.read(0.25,2)
_ = interruptedPinch.read(nil,2.04)
check(interruptedPinch.read(0.25,2.08) == .none,"missing landmarks break pinch confirmation")
var separatedPinch = Pinch()
_ = separatedPinch.read(0.25,3)
_ = separatedPinch.expire(3.5)
check(separatedPinch.read(0.25,3.54) == .none,"a returning hand cannot complete an old pinch")
var staleTip = HandTrack()
staleTip.add(hand(at:V2(0,0),gap:1),head:Pose(),at:4)
var hiddenTip = hand(at:V2(0.1,0),gap:1)
hiddenTip.joints[Joint.indexTip] = nil
staleTip.add(hiddenTip,head:Pose(),at:4.4)
check(staleTip.alive(4.4) && !staleTip.canPoint(4.4),"a missing index tip keeps the hand visible without an invisible pointer")
let fullHand = hand(at:V2(0,0),gap:1)
var partialHand = fullHand
for i in [1,2,3,4,6,7,8,10,11,12,14,15,16,18,19,20] { partialHand.joints[i] = nil }
check(len(HandTrack.middle(fullHand,Pose())!-HandTrack.middle(partialHand,Pose())!) < 0.001,"finger occlusion does not move the hand identity center")
// Regression tests for real-world pinch occlusion, dim rooms, latency, keyboard clearance and FOV.
var occludedPinch = Sim(); occludedPinch.place(); let oc = occludedPinch.spot(0,V2(0.15,0.05)); occludedPinch.events = []
occludedPinch.run(0.3) { _ in [hand(at:oc,gap:0.9)] }
occludedPinch.run(0.15) { _ in [hand(at:oc,gap:0.15)] }
var tipHidden = hand(at:oc,gap:0.15); tipHidden.joints[Joint.indexTip] = nil
occludedPinch.run(0.24) { _ in [tipHidden] }
occludedPinch.run(0.2) { _ in [hand(at:oc,gap:0.9)] }
check(occludedPinch.events == [.tap(0,"b")],"brief index-tip occlusion mid-pinch does not drop the click")

var dimPinch = Sim(); dimPinch.run(5,steady:false) { _ in [] }
let db = dimPinch.spot(0,V2(0.15,0.05)); dimPinch.events = []
dimPinch.run(0.3,steady:false) { _ in [hand(at:db,gap:0.9)] }
dimPinch.run(0.15,steady:false) { _ in [hand(at:db,gap:0.15)] }
dimPinch.run(0.2,steady:false) { _ in [hand(at:db,gap:0.9)] }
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
let sideYaw = abs(atan2(sideDir.x,-sideDir.z))
check(sideYaw <= 0.65,"second window opens comfortably inside the lens field of view (\(sideYaw))")

var slowTip = Sim(); slowTip.place(); slowTip.desk.change(0) { $0.goal = Pose.facing(Pose(),at:V3(0,0,-0.45)) }; slowTip.run(1) { _ in [] }; slowTip.events = []
let sn = slowTip.spot(0,V2(0.15,0.05)); let sw = -(slowTip.desk[0]!.pose.p+slowTip.desk[0]!.pose.x*0.15).z
slowTip.t += 1.0/60
var slowDesk = slowTip.desk, slowHands = slowTip.hands
let st1 = slowTip.t, sh1 = slowTip.head
slowHands.add([hand(at:sn,gap:0.9,tipDepth:sw-0.10)],head:sh1,at:st1-0.17)
slowTip.events += slowDesk.step(st1,head:sh1,steady:true,hands:&slowHands.slots)
slowTip.t += 1.0/60
let st2 = slowTip.t, sh2 = slowTip.head
slowHands.add([hand(at:sn,gap:0.9,tipDepth:sw+0.02)],head:sh2,at:st2-0.17)
slowTip.events += slowDesk.step(st2,head:sh2,steady:true,hands:&slowHands.slots)
check(slowTip.events == [.tap(0,"b")],"fingertip touch handles 170 ms camera/Vision latency")

// Feature tests: VR pose packet, room mood cycle, Bubble Pop combo streak.
let posePacket = Pose().vrPacket()
check(posePacket.hasPrefix("pose:1.00000,0.00000,0.00000,0.00000,0.0000,0.0000,0.0000") && posePacket.count < 220,"identity VR pose packet matches PC/stereo.py format")
let turned = Pose(x:V3(0,0,-1),y:V3(0,1,0),z:V3(1,0,0),p:V3(9,0,0))
let tq = turned.quaternion
let tNorm = tq.w*tq.w+tq.x*tq.x+tq.y*tq.y+tq.z*tq.z
check(abs(tNorm-1) < 0.001 && turned.vrPacket().contains(",2.5000,"),"turned VR pose stays unit-length and clamps extreme translation")
check(nextMood(0) == 0.55 && nextMood(0.55) == 0.88 && nextMood(0.88) == 0,"room mood cycles clear -> twilight -> cinema dark -> clear")
var combo = Bubbles(); combo.start(0)
var ct = 0.0
while ct < 4 { ct += 1.0/60; _ = combo.step(ct,head:Pose(),tips:[]) }
let cb0 = unit(combo.balls[0].p), cb1 = unit(combo.balls[1].p)
_ = combo.shoot(V3(0,0,0),cb0,at:1.0)
_ = combo.shoot(V3(0,0,0),cb1,at:2.2)
check(combo.streak == 2 && combo.bestStreak == 2,"rapid bubble pops build a combo streak")

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
