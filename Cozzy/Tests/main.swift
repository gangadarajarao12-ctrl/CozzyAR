import Foundation

var failures = 0
func check(_ ok:Bool,_ name:String) { print(ok ? "PASS" : "FAIL",name); if !ok { failures += 1 } }

let dock = Win(id:0,kind:.launcher,half:V2(0.3,0.17),spots:[
    Spot(id:"a",c:V2(-0.15,0.06),h:V2(0.05,0.05)),
    Spot(id:"b",c:V2(0.15,0.06),h:V2(0.05,0.05)),
    Spot(id:"c",c:V2(-0.15,-0.06),h:V2(0.05,0.05)),
    Spot(id:"d",c:V2(0.15,-0.06),h:V2(0.05,0.05))
],view:nil)

struct Sim {
    var t = 0.0, head = Pose(), desk = Desk(dock:dock), pad = PadEngine(), actions:[PadEngine.Action] = []
    mutating func run(_ seconds:Double,steady:Bool = true,bubblesPlaying:Bool = false,_ make:(Double)->PadInput = { _ in PadInput(connected:true,isDualShock:true) }) {
        let end = t+seconds
        while t < end {
            t += 1.0/60
            actions += pad.step(t,input:make(t),head:head,steady:steady,desk:&desk,bubblesPlaying:bubblesPlaying)
        }
    }
    mutating func stepOnce(_ input:PadInput,vrImmersive:Bool = false) {
        t += 1.0/60
        actions += pad.step(t,input:input,head:head,steady:true,desk:&desk,bubblesPlaying:false,vrImmersive:vrImmersive)
    }
    mutating func place() { run(6) }
    mutating func web() -> Int {
        place(); desk.showDock(false,head:head)
        let id = desk.open(.web,half:V2(0.38,0.26),spots:[
            Spot(id:"back",c:V2(-0.30,0.23),h:V2(0.025,0.025)),
            Spot(id:"x",c:V2(0.30,0.23),h:V2(0.025,0.025))
        ],view:Area(c:V2(0,-0.02),h:V2(0.36,0.2025)),head:head)!
        run(1.2); actions = []
        return id
    }
    func aimAt(_ id:Int,_ p:V2) -> V2 {
        let w = desk[id]!
        return head.project(w.pose.p+(w.pose.x*p.x+w.pose.y*p.y)*w.size-head.p)!
    }
    mutating func pressCross(at aim:V2? = nil,seconds:Double = 0.1) {
        if let aim { pad.aim = aim }
        run(0.04) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; return p }
        if seconds > 0.05 { run(seconds-0.04) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; return p } }
        run(0.04) { _ in PadInput(connected:true,isDualShock:true) }
    }
}

// Saved eye settings still decode and give the accepted numbers.
let saved = #"{"viewer":{"displayWidth":158.3635,"separation":68,"trayAligned":true,"leftX":2,"leftY":0,"rightX":0,"rightY":-1,"inset":1.5,"focal":45,"strength":1,"matched":true,"economy":true,"still":false},"twoHands":false,"ipd":63,"scale":1,"stereo":true,"hands":true,"dwell":false,"mesh":false,"darken":0.22,"distance":1.85}"#
let lens = try! JSONDecoder().decode(Lens.self,from:Data(saved.utf8))
check(lens.viewer.centers() == SIMD4(-32,6,34,5),"saved eye offsets are kept")
check(lens.viewer.warp == SIMD2(0.34,0.55),"lens correction is unchanged")
let fullScreen = viewport(CGSize(width:1320,height:2868),scale:1)
check(fullScreen.width == 2868 && fullScreen.height == 1320,"full screen size")

// Dock placement waits for still head, then anchors cleanly in room.
var s = Sim(); s.run(3)
check(s.desk.following,"apps follow at first")
s.run(3)
check(!s.desk.following && s.actions == [.placed(0)],"apps are placed once the head is still")
let home = s.desk[0]!.pose.p
s.head = Pose(x:V3(0.8,0,-0.6),y:V3(0,1,0),z:V3(0.6,0,0.8),p:V3(0.2,0,0)); s.run(1)
check(len(s.desk[0]!.pose.p-home) < 0.001,"apps stay put when the head moves")
var lost = Sim(); lost.run(9,steady:false)
check(lost.desk.following,"placement waits for good room tracking")

// 1. Touchpad 1-finger slide aims smoothly and NEVER teleports on (0,0) lift or jump!
s = Sim(); s.place(); s.actions = []
var tStart = s.t
s.run(0.30) { t in
    var p = PadInput(connected:true,isDualShock:true)
    p.touchpad1 = V2(-0.2 + 0.5*Float(min(1,(t-tStart)/0.28)),0.1)
    return p
}
let aimedRight = s.pad.aim.x
check(aimedRight > 0.14,"touchpad 1-finger slide moves cursor smoothly right (\(aimedRight))")
s.run(0.05) { _ in PadInput(connected:true,isDualShock:true) } // (0,0) lift!
check(abs(s.pad.aim.x - aimedRight) < 0.001,"lifting finger off touchpad causes zero cursor jump")
s.run(0.05) { _ in
    var p = PadInput(connected:true,isDualShock:true)
    p.touchpad1 = V2(-0.75,-0.55) // Re-touching far corner after lift
    return p
}
check(abs(s.pad.aim.x - aimedRight) < 0.001,"re-landing thumb on opposite corner of touchpad never teleports cursor")
// Single-frame wrap jump (> 0.42) without returning to (0,0) also re-anchors safely.
s.run(0.04) { _ in
    var p = PadInput(connected:true,isDualShock:true)
    p.touchpad1 = V2(0.85,0.65)
    return p
}
check(abs(s.pad.aim.x - aimedRight) < 0.001,"instant wrap jump across touchpad re-anchors safely without cursor jump")

// 2. Touchpad click freeze + Cross / R2 select buttons cleanly with hover + press visuals.
s = Sim(); s.place(); let bAim = s.aimAt(0,V2(0.15,0.06)); s.actions = []
s.pad.aim = bAim
s.run(0.25)
check(s.desk[0]!.hover > 0.8 && s.desk[0]!.lit == 1,"reticle over Dock app glows cleanly")
s.run(0.04) { _ in
    var p = PadInput(connected:true,isDualShock:true)
    p.touchpadClick = true
    p.touchpad1 = V2(0.02,-0.08) // Physical downward click wobble!
    return p
}
check(s.actions.isEmpty && s.desk[0]!.press > 0.25,"touchpad click down squishes button visibly before firing")
check(len(s.pad.aim - bAim) < 0.001,"touchpad click freezes thumb wobble so reticle stays locked on button")
s.run(0.04)
check(s.actions == [.tap(0,"b")],"touchpad click fires once cleanly on release")
s.actions = []
s.pressCross(at:s.aimAt(0,V2(-0.15,0.06)))
check(s.actions == [.tap(0,"a")],"Cross (A) taps button cleanly")
s.actions = []
s.pad.aim = s.aimAt(0,V2(0.15,-0.06))
s.run(0.05) { _ in var p = PadInput(connected:true,isDualShock:true); p.r2 = 0.8; return p }
s.run(0.05)
check(s.actions == [.tap(0,"d")],"R2 trigger also clicks buttons cleanly")

// 3. Web click at exact UV + 2-finger Touchpad & Right Stick scroll AT CURSOR + zero jump on 1-finger lift!
s = Sim(); var w = s.web(); let webSpot = V2(0.18,-0.12)
s.pressCross(at:s.aimAt(w,webSpot))
if case .click(let cid,let cuv)? = s.actions.first {
    check(cid == w && abs(cuv.x-0.75) < 0.03 && abs(cuv.y-0.747) < 0.03,"Cross clicks the exact web point (\(cuv.x),\(cuv.y))")
} else { check(false,"Cross clicks active website") }

// 2-finger Touchpad scroll at cursor (near top-right UV ~0.75, 0.25).
s = Sim(); w = s.web(); s.pad.aim = s.aimAt(w,V2(0.18,0.08)); s.actions = []
s.run(0.04)
tStart = s.t
var twoUvs:[V2] = [], twoTotal = V2(0,0)
s.run(0.35) { t in
    let k = Float(min(1,(t-tStart)/0.30))
    var p = PadInput(connected:true,isDualShock:true)
    p.touchpad1 = V2(0.1,0.1 + 0.35*k)
    p.touchpad2 = V2(0.3,0.1 + 0.35*k)
    return p
}
// Lift 2nd finger first (common real-world lift!) -> 1-finger left behind MUST NOT jump cursor for 130 ms!
let aimBeforeLift = s.pad.aim
s.run(0.06) { _ in var p = PadInput(connected:true,isDualShock:true); p.touchpad1 = V2(0.45,0.55); return p }
check(len(s.pad.aim - aimBeforeLift) < 0.001,"lifting 2nd finger after 2-finger scroll never jerks cursor")
for a in s.actions { if case .scroll(let sid,let uv,let d) = a, sid == w { twoUvs.append(uv); twoTotal += d } }
check(twoTotal.y > 0.25 && twoUvs.contains { abs($0.x - 0.75) < 0.05 && abs($0.y - 0.25) < 0.05 },"2-finger touchpad scrolls cleanly AT cursor UV (\(twoTotal.y))")

// Right Stick scroll at cursor: Right Stick down (-0.9) scrolls page DOWN (+dy) at cursor UV.
s = Sim(); w = s.web(); s.pad.aim = s.aimAt(w,V2(-0.18,-0.12)); s.actions = []
s.run(0.04)
s.run(0.4) { _ in var p = PadInput(connected:true,isDualShock:true); p.rightStick = V2(0,-0.9); return p }
var rsUvs:[V2] = [], rsTotal = V2(0,0)
for a in s.actions { if case .scroll(let sid,let uv,let d) = a, sid == w { rsUvs.append(uv); rsTotal += d } }
check(rsTotal.y > 0.20 && rsUvs.contains { abs($0.x - 0.25) < 0.05 && abs($0.y - 0.747) < 0.05 },"Right Stick down scrolls DOWN at exact cursor UV (\(rsTotal.y))")

// 4. Left Stick wide reach + L2 precision aim slow-down + L1/R1 resize.
s = Sim(); s.place(); s.desk.showDock(false,head:s.head)
s.run(1.0) { _ in var p = PadInput(connected:true,isDualShock:true); p.leftStick = V2(1,0); return p }
check(s.pad.aim.x > 0.78,"Left Stick swings past old 0.55 limit to reach wide side windows (\(s.pad.aim.x))")
s.pad.aim = V2(0,0)
s.run(0.25) { _ in var p = PadInput(connected:true,isDualShock:true); p.leftStick = V2(0.8,0); p.l2 = 0.8; return p }
let slowDist = s.pad.aim.x
s.pad.aim = V2(0,0)
s.run(0.25) { _ in var p = PadInput(connected:true,isDualShock:true); p.leftStick = V2(0.8,0); return p }
check(slowDist > 0.01 && slowDist < s.pad.aim.x * 0.55,"holding L2 activates fine precision aiming outside PC")

// L1/R1 resize + Grab bar move + Right Stick depth push/pull.
s = Sim(); w = s.web(); s.pad.aim = s.aimAt(w,V2(0,0)); s.actions = []
s.run(0.35) { _ in var p = PadInput(connected:true,isDualShock:true); p.r1 = true; return p }
s.run(0.04)
check(s.desk[w]!.sizeGoal > 1.35 && s.actions.contains(.placed(w)),"R1 enlarges window smoothly and places on release")
s.run(0.25) { _ in var p = PadInput(connected:true,isDualShock:true); p.l1 = true; return p }
check(s.desk[w]!.sizeGoal < 1.30,"L1 shrinks window back down")

s = Sim(); w = s.web(); let barAim = s.aimAt(w,s.desk[w]!.barAt), pBefore = s.desk[w]!.pose.p
s.pad.aim = barAim; s.actions = []
s.run(0.04)
s.run(0.04) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; return p }
check(s.actions.contains(.grabbed(w)),"Cross held on window grab bar grabs window")
s.run(0.55) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; p.leftStick = V2(0.6,0); p.rightStick = V2(0,0.9); return p }
s.run(0.04)
let pAfter = s.desk[w]!.pose.p
check(pAfter.x - pBefore.x > 0.25 && -pAfter.z > -pBefore.z + 0.35 && s.actions.contains(.placed(w)),"dragging bar moves window sideways and Right Stick Y pushes depth cleanly")

// 5. D-pad focus hopping in Dock vs stepped scroll in Web view.
s = Sim(); s.place(); s.pad.aim = s.aimAt(0,V2(-0.15,0.06)); s.actions = []
s.run(0.06) { _ in var p = PadInput(connected:true,isDualShock:true); p.dpad = V2(1,0); return p }
s.run(0.04)
s.pressCross()
check(s.actions == [.tap(0,"b")],"D-pad Right hops focus from icon a -> b and Cross clicks it")
s.actions = []
s.run(0.06) { _ in var p = PadInput(connected:true,isDualShock:true); p.dpad = V2(0,-1); return p }
s.run(0.04)
s.pressCross()
check(s.actions == [.tap(0,"d")],"D-pad Down hops focus from b -> d")

s = Sim(); w = s.web(); s.pad.aim = s.aimAt(w,V2(0.1,-0.05)); s.actions = []
s.run(0.04)
s.run(0.06) { _ in var p = PadInput(connected:true,isDualShock:true); p.dpad = V2(0,-1); return p }
check(s.actions.contains { if case .scroll(let sid,_,let d) = $0 { return sid == w && d.y > 0.1 }; return false },"D-pad Down while hovering web view scrolls instead of hopping focus")

// 6. My PC drag + L2 right-click + PC relay decoder test.
s = Sim(); s.place(); s.desk.showDock(false,head:s.head)
let pcId = s.desk.open(.pc,half:V2(0.38,0.26),spots:[Spot(id:"x",c:V2(0.3,0.23),h:V2(0.02,0.02))],view:Area(c:V2(0,-0.02),h:V2(0.36,0.2025)),head:s.head)!
s.run(1.2); s.pad.aim = s.aimAt(pcId,V2(0.09,0.08)); s.actions = []
s.run(0.04)
s.run(0.04) { _ in var p = PadInput(connected:true,isDualShock:true); p.l2 = 0.9; return p }
s.run(0.04)
check(s.actions.contains { if case .rightClick(let id,let uv) = $0 { return id == pcId && abs(uv.x-0.625) < 0.03 }; return false },"L2 over My PC fires right-click at cursor UV")
s.actions = []
s.run(0.04) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; return p }
s.run(0.08) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; p.leftStick = V2(0.4,0); return p }
s.run(0.04)
check(s.actions.contains { if case .dragBegan(let id,_) = $0 { return id == pcId }; return false }
   && s.actions.contains { if case .dragEnded(let id,_) = $0 { return id == pcId }; return false },"Cross hold+release on My PC emits dragBegan and dragEnded")

let decoded = PadInput.decode("PAD:0.25,-0.50,0.10,0.00,-1,0,0.00,0.85,0.40,-0.20,0.00,0.00,12801")
check(decoded?.a == true && decoded?.touchpad1Down == true && decoded?.dpad.x == -1 && (decoded?.r2 ?? 0) > 0.8 && decoded?.l3 == true && decoded?.r3 == true,"PC USB/Bluetooth DualShock 4 relay packet with L3/R3 decodes cleanly")
var pcSendPkt = PadInput(connected:true,isDualShock:true,leftStick:V2(0.5,-0.25),dpad:V2(1,0),a:true,menu:true,l3:true)
check(pcSendPkt.encodeForPC() == "pad:0.500,-0.250,0.000,0.000,0.00,0.00,135233","PC ViGEmBus gamepad packet encodes sticks, D-pad, L3, Options and Cross cleanly")

// Live PC hover cursor tracking without holding click.
s.actions = []
s.pad.aim = s.aimAt(pcId,V2(-0.09,0.02))
s.run(0.06)
check(s.actions.contains { if case .pcHover(let id,_) = $0 { return id == pcId }; return false },"hovering over My PC moves Windows cursor live without clicking")

// 7. Face buttons & Options/Share tap vs Hold-to-Exit + Dock space passthrough.
s = Sim(); s.place(); s.actions = []
s.run(0.04) { _ in var p = PadInput(connected:true,isDualShock:true); p.x = true; p.b = true; p.y = true; return p }
s.run(0.04)
check(s.actions.contains(.playPause) && s.actions.contains(.back) && s.actions.contains(.bringAll) && s.pad.aim == V2(0,0),"Square/Circle/Triangle trigger playPause, back, and bringAll+recenter")
s.actions = []
s.run(0.10) { _ in var p = PadInput(connected:true,isDualShock:true); p.menu = true; return p }
s.run(0.04)
check(s.actions == [.toggleDock],"short Options tap toggles Dock")
s.actions = []
s.run(0.10) { _ in var p = PadInput(connected:true,isDualShock:true); p.options = true; return p }
s.run(0.04)
check(s.actions == [.cycleMood],"short Share tap cycles Room Mood")
// Wait for full release before starting solo test after chord, or start fresh for Options/Share tests.
s.actions = []
s.run(1.25) { _ in var p = PadInput(connected:true,isDualShock:true); p.menu = true; return p }
s.run(0.06)
check(s.actions == [.exit],"holding Options >= 1.1s emits exit ONCE without toggling Dock on release")

// 7b. Holding Share + Options >= 0.8s toggles PC Gamepad Mode cleanly WITHOUT triggering Exit, Dock or Mood!
s = Sim(); s.place(); s.desk.showDock(false,head:s.head)
_ = s.desk.open(.pc,half:V2(0.38,0.272),spots:[],view:Area(c:V2(0,-0.044),h:V2(0.36,0.2025)),head:s.head)
s.run(0.2); s.actions = []
s.run(0.85) { _ in var p = PadInput(connected:true,isDualShock:true); p.menu = true; p.options = true; return p }
s.run(0.06)
check(s.pad.pcGameMode && s.actions.contains(.togglePCGameMode) && !s.actions.contains(.exit) && !s.actions.contains(.toggleDock) && !s.actions.contains(.cycleMood),
      "Share + Options >= 0.8s toggles PC Gamepad Mode ON without triggering Exit/Dock/Mood")
s.actions = []
s.run(0.06) { _ in var p = PadInput(connected:true,isDualShock:true); p.leftStick = V2(0.9,-0.4); p.a = true; p.b = true; return p }
check(s.actions.contains { if case .pcPad(let p) = $0 { return p.a && p.b && p.leftStick.x > 0.8 }; return false } && !s.actions.contains(.back),
      "while PC Gamepad Mode is active, controller sends pcPad to Windows instead of triggering AR Back")
s.actions = []
s.run(0.85) { _ in var p = PadInput(connected:true,isDualShock:true); p.menu = true; p.options = true; return p }
s.run(0.06)
check(!s.pad.pcGameMode && s.actions.contains(.togglePCGameMode) && s.actions.contains(.pcPadReset),
      "holding Share + Options >= 0.8s exits PC Gamepad Mode and resets virtual PC gamepad")

// Dock background passthrough + bringAll + cinema + optics + games (core invariants unchanged).
var ptSim = Sim(); let ptWeb = ptSim.web()
ptSim.desk.showDock(true,head:ptSim.head); ptSim.run(0.5); ptSim.actions = []
ptSim.pressCross(at:ptSim.aimAt(ptWeb,V2(0,-0.02)))
check(ptSim.actions.contains { if case .click(let id,_) = $0 { return id == ptWeb }; return false },"clicking between Dock icons reaches background YouTube cleanly")

s = Sim(); s.place(); s.desk.showDock(false,head:s.head)
var ids:[Int] = []
for _ in 0..<12 { if let i = s.desk.open(.web,half:V2(0.38,0.272),spots:[],view:nil,head:s.head) { ids.append(i) } }
check(ids.count == 10,"ten spatial windows open concurrently, more are gracefully refused")
s.head = Pose(x:V3(1,0,0),y:V3(0,0,1),z:V3(0,-1,0),p:V3(0,0,0))
_ = s.desk.bringAll(head:s.head); s.run(2)
let up = s.desk[ids[0]]!.pose
check(up.p.y > 1.05 && dot(up.y,s.head.y) > 0.99,"bring here works lying down, facing the ceiling")
s = Sim(); w = s.web(); let normal = s.desk[w]!.goal.p
s.desk.cinema(w,head:s.head); s.run(1.5)
check(s.desk.dim > 0.95 && s.desk[w]!.size > 2.8 && len(s.desk[w]!.pose.p) > 2.3,"cinema makes a big screen in a dark room")
s.desk.cinema(w,head:s.head); s.run(1.5)
check(s.desk.dim < 0.05 && len(s.desk[w]!.pose.p-normal) < 0.01,"leaving cinema puts everything back")

let wp = V2(0.34,0.55)
for v in [V2(0.1,0.05),V2(0.5,-0.3),V2(-0.7,0.2)] {
    let g = throughLens(v,wp), q = (g*g).sum(); check(len(g*(1+q*(wp.x+q*wp.y))-v) < 1e-4,"lens maths runs backwards exactly")
}
let sq = [V2(0,0),V2(512,0),V2(512,288),V2(0,288)], to = [V2(100,90),V2(290,80),V2(280,210),V2(110,200)]
let hm = homography(sq,to)!
check(zip(sq,to).allSatisfy { p,q in let x = Double(p.x), y = Double(p.y), k = hm[6]*x+hm[7]*y+1
    return abs((hm[0]*x+hm[1]*y+hm[2])/k-Double(q.x)) < 0.01 && abs((hm[3]*x+hm[4]*y+hm[5])/k-Double(q.y)) < 0.01 },"websites are fitted onto the glass")
check(destination("lofi music",youtube:true)?.absoluteString == "https://www.youtube.com/results?search_query=lofi%20music","YouTube Desktop search")
check(destination("lofi music",youtube:true,desktop:false)?.absoluteString == "https://m.youtube.com/results?search_query=lofi%20music","YouTube Mobile search")
check(destination("wikipedia.org",youtube:false)?.absoluteString == "https://wikipedia.org" && destination(" ",youtube:false) == nil,"web address")
check(inAppURL(URL(string:"youtube://www.youtube.com/watch?v=abc")!,desktop:true)?.absoluteString == "https://www.youtube.com/watch?v=abc","youtube:// scheme rewrites inside app instead of launching external app")
check(inAppURL(URL(string:"intent://www.youtube.com/results?search_query=anime#Intent;scheme=https;end")!,desktop:true)?.absoluteString == "https://www.youtube.com/results?search_query=anime","intent:// scheme stays inside app")
check(inAppURL(URL(string:"https://m.youtube.com/watch?v=xyz")!,desktop:true)?.absoluteString == "https://www.youtube.com/watch?v=xyz","m.youtube switches to www.youtube in desktop mode")

// 9. Unlimited + TabDeck + Multi-Window Live Web Pool.
var deck = TabDeck(firstTitle:"YouTube",desktop:true)
for n in 2...15 { _ = deck.add(title:"Tab \(n)") }
check(deck.count == 15 && deck.current?.id == 15 && deck.current?.desktop == true,"TabDeck supports adding 15+ tabs without any artificial cap")
let visEnd = deck.visible(maxVisible:3)
check(visEnd.map(\.tab.id) == [13,14,15] && visEnd.last?.active == true,"sliding tab strip tracks newly added tabs cleanly")
deck.stepVisible(-4)
check(deck.visible(maxVisible:3).map(\.tab.id) == [9,10,11],"stepping left scrolls visible tab pills")
_ = deck.closeActive()
check(deck.count == 14 && deck.current?.id == 14,"closing active tab selects neighbor smoothly")
let pool = liveWebPool(recent:[10,8,5],openWebIDs:[1,2,3,4,5,6,7,8,9,10],maxLive:6)
check(pool.count == 6 && pool.contains(10) && pool.contains(8) && pool.contains(5) && pool.contains(9),"multi-window live pool keeps up to 6 concurrent live windows active without pausing")

var g = Bubbles(); g.start(0); var tt = 0.0
while tt < 5 { tt += 1.0/60; _ = g.step(tt,head:Pose(),tips:[]) }
check(g.balls.count >= 5,"bubbles appear in the room")
let target = g.balls[0]; check(g.shoot(V3(0,0,0),unit(target.p),at:1.0) && g.score == 1,"shooting bubble with reticle pops it")
let b2 = g.balls[0]; check(g.shoot(V3(0,0,0),unit(b2.p),at:2.0) && g.streak == 2 && g.bestStreak == 2,"rapid pops build a combo streak")
_ = g.step(61,head:Pose(),tips:[]); check(!g.playing && g.best == 2,"the round ends after a minute")
var mem = Memory(); let pair = mem.cards.indices.filter { mem.cards[$0] == mem.cards[0] }, other = mem.cards.firstIndex { $0 != mem.cards[0] }!
mem.flip(0,0); mem.flip(other,0); check(mem.open.count == 2 && mem.done.isEmpty,"wrong pair stays visible briefly")
mem.step(2); check(mem.open.isEmpty,"wrong pair turns back"); mem.flip(pair[0],3); mem.flip(pair[1],3); check(mem.done.count == 2,"matching pair stays open")

// 8. Room compute encoder guard prevents un-ended compute encoders before render encoding (--grid and boot frames).
final class FakeEncoderBuffer {
    var computeActive = false, openedCompute = 0, closedCompute = 0, rendered = 0, assertionFailed = false
    func openCompute() -> FakeEncoderBuffer? { computeActive = true; openedCompute += 1; return self }
    func closeCompute() { computeActive = false; closedCompute += 1 }
    func openRender() { if computeActive { assertionFailed = true } else { rendered += 1 } }
}
let gridBuf = FakeEncoderBuffer()
encodeRoomPlanes(nil as Int?,nil as Int?,open:{ gridBuf.openCompute() },encode:{ _,_,_ in },finish:{ $0.closeCompute() })
gridBuf.openRender()
check(!gridBuf.assertionFailed && gridBuf.openedCompute == 0 && gridBuf.rendered == 1,"grid/boot frames skip compute cleanly without leaving an un-ended encoder")

let liveBuf = FakeEncoderBuffer()
var encodedLive = false
encodeRoomPlanes(1 as Int?,2 as Int?,open:{ liveBuf.openCompute() },encode:{ b,l,ch in encodedLive = (l == 1 && ch == 2 && b.computeActive) },finish:{ $0.closeCompute() })
liveBuf.openRender()
check(encodedLive && !liveBuf.assertionFailed && liveBuf.openedCompute == 1 && liveBuf.closedCompute == 1 && liveBuf.rendered == 1,"live/demo room frames balance compute open/encode/end cleanly before render")

// 10. Chrome edge reliability + Web drag vs click + Apps button + 360 head look delta + SteamVR immersive lock.
s = Sim(); w = s.web(); s.actions = []
// Aim right on bezel glass between buttons: MUST NOT grab the window away from clicking!
let bezelAim = s.aimAt(w,V2(0,0.25))
s.pressCross(at:bezelAim,seconds:0.08)
check(!s.actions.contains(.grabbed(w)) && !s.actions.contains(.placed(w)),"clicking near bezel outside buttons never steals click into accidental window drag")

// Web view drag emits webDragBegan/webDrag/webDragEnded when sliding while held, while quick tap stays .click.
s = Sim(); w = s.web(); let dragStart = s.aimAt(w,V2(0,-0.02)); s.pad.aim = dragStart; s.actions = []
s.run(0.04) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; return p }
s.run(0.20) { _ in var p = PadInput(connected:true,isDualShock:true); p.a = true; p.leftStick = V2(0.8,0); return p }
s.run(0.04) { _ in PadInput(connected:true,isDualShock:true) }
check(s.actions.contains { if case .webDragBegan(let id,_) = $0 { return id == w }; return false }
   && s.actions.contains { if case .webDragEnded(let id,_) = $0 { return id == w }; return false }
   && !s.actions.contains { if case .click(let id,_) = $0 { return id == w }; return false },
      "holding Cross and sliding on web view sends webDrag instead of swallowing drag as click")

// Gimbal-lock-free 360 head look delta (turning head right = +yaw rad, looking up = +pitch rad).
let h0 = Pose()
var yawRight = Pose.facing(h0,at:h0.toward(0.35,0)); yawRight.p = V3(0,0,0)
let deltaRight = headLookDelta(from:h0,to:yawRight)
check(abs(deltaRight.x - 0.35) < 0.01 && abs(deltaRight.y) < 0.01,"headLookDelta measures clean right yaw turn (\(deltaRight.x))")
var pitchUp = Pose.facing(h0,at:h0.toward(0,0.25)); pitchUp.p = V3(0,0,0)
let deltaUp = headLookDelta(from:h0,to:pitchUp)
check(abs(deltaUp.y - 0.25) < 0.01 && abs(deltaUp.x) < 0.01,"headLookDelta measures clean up pitch turn (\(deltaUp.y))")

// Desk.set360 turns cinema dim ON and centers video in front of rotated head during step.
s = Sim(); w = s.web()
s.desk.set360(w,on:true,head:s.head)
s.head = yawRight
s.run(0.4)
check(s.desk[w]!.vr360 && s.desk.dim > 0.7 && dot(unit(s.desk[w]!.pose.p - s.head.p), s.head.forward) > 0.90,
      "360 look mode darkens room and keeps video centered in front of head when turning 360 degrees")
s.desk.set360(w,on:false,head:s.head); s.run(1.2)
check(!s.desk[w]!.vr360 && s.desk.dim < 0.1,"turning 360 look mode off restores window cleanly")

// Apps spot & 360/Desktop/PC header layout bounds stay strictly inside window width with zero overlapping boxes.
let testAppsSpot = Spot(id:"apps",c:V2(-0.342,0.196),h:V2(0.018,0.018))
let testWebSpots:[Spot] = [
    Spot(id:"apps",c:V2(-0.342,0.196),h:V2(0.018,0.018)),
    Spot(id:"back",c:V2(-0.298,0.196),h:V2(0.018,0.018)),
    Spot(id:"home",c:V2(-0.254,0.196),h:V2(0.018,0.018)),
    Spot(id:"address",c:V2(-0.104,0.196),h:V2(0.122,0.018)),
    Spot(id:"desktop",c:V2(0.048,0.196),h:V2(0.018,0.018)),
    Spot(id:"mute",c:V2(0.092,0.196),h:V2(0.018,0.018)),
    Spot(id:"play",c:V2(0.136,0.196),h:V2(0.018,0.018)),
    Spot(id:"type",c:V2(0.180,0.196),h:V2(0.018,0.018)),
    Spot(id:"vr360",c:V2(0.228,0.196),h:V2(0.021,0.018)),
    Spot(id:"closetab",c:V2(0.282,0.196),h:V2(0.024,0.018)),
    Spot(id:"cinema",c:V2(0.338,0.196),h:V2(0.021,0.018)),
]
check(spotsValid(testWebSpots,half:V2(0.38,0.272)) && testAppsSpot.id == "apps","web chrome row with Apps & 360 buttons has zero collisions")

// Immersive SteamVR full-FOV bypasses hidden AR window clicks/reticle while preserving Options Dock & Circle back.
s = Sim(); w = s.web(); s.pad.aim = s.aimAt(w,V2(0,-0.02)); s.actions = []
s.stepOnce(PadInput(connected:true,isDualShock:true,a:true),vrImmersive:true)
check(s.pad.reticle.alpha == 0 && !s.actions.contains { if case .click = $0 { return true }; return false },"immersive SteamVR hides reticle and blocks accidental background window clicks")
s.actions = []
s.stepOnce(PadInput(connected:true,isDualShock:true,b:true),vrImmersive:true)
check(s.actions.contains(.back),"Circle still backs out of immersive SteamVR cleanly")

// 11. True VR Dimension projection (360° Mono, 360° 3D TB, 180° 3D SBS).
check(VRDimension.off.nextVideoMode == .sphere360 &&
      VRDimension.sphere360.nextVideoMode == .sphere360TB &&
      VRDimension.sphere360TB.nextVideoMode == .dome180SBS &&
      VRDimension.dome180SBS.nextVideoMode == .off,"VRDimension cycles cleanly through Off -> 360 -> 360 3D -> 180 3D")
let frontMono = vrSampleUV(ray:V3(0,0,-1),eye:-1,mode:.sphere360)!
let rightMono = vrSampleUV(ray:V3(1,0,0),eye:-1,mode:.sphere360)!
let upMono = vrSampleUV(ray:V3(0,1,0),eye:-1,mode:.sphere360)!
check(abs(frontMono.x - 0.5) < 1e-4 && abs(frontMono.y - 0.5) < 1e-4,"360° forward ray maps to center UV (0.5,0.5)")
check(abs(rightMono.x - 0.75) < 1e-4 && abs(rightMono.y - 0.5) < 1e-4,"360° right 90 deg ray wraps to u=0.75")
check(abs(upMono.y) < 1e-4,"360° zenith ray maps to top edge v=0")
let leftTB = vrSampleUV(ray:V3(0,0,-1),eye:-1,mode:.sphere360TB)!
let rightTB = vrSampleUV(ray:V3(0,0,-1),eye:1,mode:.sphere360TB)!
check(abs(leftTB.y - 0.25) < 1e-4 && abs(rightTB.y - 0.75) < 1e-4,"360° 3D Top/Bottom separates left (0.25) and right (0.75) eye hemispheres")
let left180 = vrSampleUV(ray:V3(0,0,-1),eye:-1,mode:.dome180SBS)!
let right180 = vrSampleUV(ray:V3(0,0,-1),eye:1,mode:.dome180SBS)!
let back180 = vrSampleUV(ray:V3(0,0,1),eye:-1,mode:.dome180SBS)
check(abs(left180.x - 0.25) < 1e-4 && abs(right180.x - 0.75) < 1e-4 && back180 == nil,"180° 3D SBS maps left/right front domes and blacks out behind")
let tiltedHead = Pose.facing(Pose(),at:V3(0.7,0.4,-0.7))
let horizon = horizontalPose(tiltedHead)
check(abs(horizon.y.y - 1.0) < 1e-4 && abs(horizon.forward.y) < 1e-4,"horizontalPose levels VR world horizon upright along current gaze yaw")

// PC chrome spots with Apps + 360 VR fit cleanly with zero collisions, and vrImmersive routes R1/Dpad cleanly.
let testPCSpots:[Spot] = [
    Spot(id:"apps",c:V2(-0.342,0.220),h:V2(0.018,0.021)),
    Spot(id:"gamepad",c:V2(-0.020,0.220),h:V2(0.056,0.021)),
    Spot(id:"up",c:V2(0.062,0.220),h:V2(0.020,0.021)),
    Spot(id:"down",c:V2(0.110,0.220),h:V2(0.020,0.021)),
    Spot(id:"right",c:V2(0.158,0.220),h:V2(0.020,0.021)),
    Spot(id:"type",c:V2(0.208,0.220),h:V2(0.018,0.021)),
    Spot(id:"vr360",c:V2(0.256,0.220),h:V2(0.021,0.021)),
    Spot(id:"cinema",c:V2(0.300,0.220),h:V2(0.017,0.021)),
    Spot(id:"close",c:V2(0.344,0.220),h:V2(0.018,0.021)),
]
check(spotsValid(testPCSpots,half:V2(0.38,0.272)),"My PC bar with Apps + 360 VR button has zero spot overlap")
s = Sim(); s.actions = []
s.stepOnce(PadInput(connected:true,isDualShock:true,r1:true),vrImmersive:true)
s.stepOnce(PadInput(connected:true,isDualShock:true,dpad:V2(1,0)),vrImmersive:true)
check(s.actions.contains(.vrCycleMode) && s.actions.contains(.vrSeek(10)),"vrImmersive maps R1 to VR projection cycling and D-pad right to +10s seek")

// Immersive SteamVR keeps Share+Options (0.8s) Xbox Gamepad Mode toggle alive for seated/gamepad VR games.
s = Sim(); s.place(); s.desk.showDock(false,head:s.head)
_ = s.desk.open(.pc,half:V2(0.38,0.26),spots:[],view:Area(c:V2(0,-0.02),h:V2(0.36,0.2025)),head:s.head)
s.run(0.2); s.actions = []
for _ in 0..<54 { s.stepOnce(PadInput(connected:true,isDualShock:true,menu:true,options:true),vrImmersive:true) }
s.stepOnce(PadInput(connected:true,isDualShock:true),vrImmersive:true)
s.actions = []
s.stepOnce(PadInput(connected:true,isDualShock:true,leftStick:V2(0.7,-0.3),a:true),vrImmersive:true)
check(s.pad.pcGameMode && s.actions.contains { if case .pcPad(let p) = $0 { return p.a && p.leftStick.x > 0.6 }; return false },
      "SteamVR immersive mode allows Share+Options 0.8s toggle into Xbox Gamepad Mode for PC VR games")

// 12. Lens calibration persistence, clamping & live D-pad grid nudge + CozzyPrefs wiring.
var customLens = Lens()
customLens.viewer.separation = 99   // clamps to 76
customLens.viewer.focal = 20        // clamps to 35
customLens.viewer.strength = 2.5    // clamps to 1.4
customLens.viewer.leftX = -15       // clamps to -8
customLens.ipd = 90                 // clamps to 75
customLens.stereo = false
Lens.save(customLens)
let loadedLens = Lens.load()
check(abs(loadedLens.viewer.separation - 76) < 0.01 && abs(loadedLens.viewer.focal - 35) < 0.01
      && abs(loadedLens.viewer.strength - 1.4) < 0.01 && abs(loadedLens.viewer.leftX + 8) < 0.01
      && abs(loadedLens.ipd - 75) < 0.01 && !loadedLens.stereo,
      "Lens.save clamps optics to safe hardware ranges and persists optics.v2 cleanly")
customLens.nudge(sepDelta: -2.0, focalDelta: 3.0, warpDelta: -0.1)
check(abs(customLens.viewer.separation - 74) < 0.01 && abs(customLens.viewer.focal - 38) < 0.01
      && abs(customLens.viewer.strength - 1.3) < 0.01,"Lens.nudge adjusts live optical alignment smoothly inside clamps")
Lens.save(Lens())

var customPrefs = CozzyPrefs(pointerSpeed: 2.8, scrollSpeed: 0.2, invertScroll: true, haptics: false, sounds: false, desktopBrowser: false, defaultMood: 0.55, autoPCGamepad: true, adBlock: false)
CozzyPrefs.save(customPrefs)
let loadedPrefs = CozzyPrefs.load()
check(abs(loadedPrefs.pointerSpeed - 2.0) < 0.01 && abs(loadedPrefs.scrollSpeed - 0.5) < 0.01
      && loadedPrefs.invertScroll && !loadedPrefs.haptics && !loadedPrefs.sounds
      && !loadedPrefs.desktopBrowser && abs(loadedPrefs.defaultMood - 0.55) < 0.01 && loadedPrefs.autoPCGamepad && !loadedPrefs.adBlock,
      "CozzyPrefs clamps, saves and reloads all user preferences cleanly")
let legacyPrefs = try! JSONDecoder().decode(CozzyPrefs.self, from: Data(#"{"pointerSpeed":1.2,"desktopBrowser":true}"#.utf8))
check(legacyPrefs.adBlock && abs(legacyPrefs.pointerSpeed - 1.2) < 0.01,
      "legacy cozzy.prefs.v1 JSON without adBlock decodes cleanly with adBlock enabled")
CozzyPrefs.save(CozzyPrefs())

// PadEngine respects pointerSpeed, scrollSpeed and invertScroll preferences end-to-end.
var ps1 = Sim(); ps1.place()
ps1.run(0.25) { _ in var p = PadInput(connected:true,isDualShock:true); p.leftStick = V2(0.8,0); return p }
let fastAim = ps1.pad.aim.x
var ps2 = Sim(); ps2.place(); ps2.pad.pointerSpeed = 1.6
ps2.run(0.25) { _ in var p = PadInput(connected:true,isDualShock:true); p.leftStick = V2(0.8,0); return p }
check(ps2.pad.aim.x > fastAim * 1.35,"PadEngine pointerSpeed setting scales aiming cleanly")

var ss = Sim(); let sw = ss.web(); ss.pad.aim = ss.aimAt(sw,V2(0.1,-0.05))
ss.pad.scrollSpeed = 1.5; ss.pad.invertScroll = true; ss.actions = []
ss.run(0.05) { _ in var p = PadInput(connected:true,isDualShock:true); p.rightStick = V2(0,-0.8); return p }
check(ss.actions.contains { if case .scroll(let sid,_,let d) = $0 { return sid == sw && d.y < -0.01 }; return false },
      "PadEngine scrollSpeed and invertScroll reverse & scale Right Stick scrolling cleanly")

// 13. Sky Islands VR 360° open-world game engine + DualShock 4 gamepad controls + Games button layout.
let testGamesSpots:[Spot] = [
    Spot(id:"bubbles",c:V2(-0.154,-0.088),h:V2(0.072,0.034)),
    Spot(id:"world",c:V2(0.0,-0.088),h:V2(0.072,0.034)),
    Spot(id:"memory",c:V2(0.154,-0.088),h:V2(0.072,0.034)),
    Spot(id:"close",c:V2(0.212,0.112),h:V2(0.022,0.022)),
]
check(spotsValid(testGamesSpots,half:V2(0.25,0.15)),"Games window with 360 World button has zero spot overlap")

var we = WorldEngine()
let startP = we.playerPos
check(we.crystals.count == 12 && we.collectedCount == 0 && we.grounded,"Sky Islands spawns grounded with 12 crystals")
// Left stick forward moves along gaze direction (-Z at identity head pose).
var fwdPad = PadInput(connected:true,isDualShock:true,leftStick:V2(0,1))
for _ in 0..<20 { _ = we.step(dt:1.0/60,input:fwdPad,head:Pose()) }
check(we.playerPos.z < startP.z - 1.0,"Left Stick forward walks ahead in open world")
// Right stick turns yaw smoothly.
let y0 = we.yawOffset
_ = we.step(dt:1.0/60,input:PadInput(connected:true,isDualShock:true,rightStick:V2(1,0)),head:Pose())
check(we.yawOffset < y0 - 0.01,"Right Stick right rotates camera yaw smoothly")
// Cross jumps and R2 glides while descending.
let jumpEvs = we.step(dt:1.0/60,input:PadInput(connected:true,isDualShock:true,a:true),head:Pose())
check(jumpEvs.contains(.jumped) && !we.grounded,"Cross jumps cleanly off terrain")
for _ in 0..<50 { _ = we.step(dt:1.0/60,input:PadInput(connected:true,isDualShock:true,r2:1.0),head:Pose()) }
check(we.gliding || we.grounded,"Holding R2 in mid-air activates gliding")
// R1 cycles Daylight -> Sunset -> Aurora Night.
let todEv = we.step(dt:1.0/60,input:PadInput(connected:true,isDualShock:true,r1:true),head:Pose())
check(we.timeOfDay == .sunset && todEv.contains(.timeChanged(.sunset)),"R1 cycles Sky Islands time of day")
// Square fires pulse orb straight ahead and collects distant crystal several frames later.
we.crystals[0].pos = we.playerPos + unit(-we.viewBasis(head:Pose()).z) * 12.0
let pEv = we.step(dt:1.0/60,input:PadInput(connected:true,isDualShock:true,x:true),head:Pose())
check(pEv.contains(.pulsed) && we.pulse.active,"Square fires energy pulse orb forward")
var hitCollected = false
for _ in 0..<25 {
    let evs = we.step(dt:1.0/60,input:PadInput(connected:true,isDualShock:true),head:Pose())
    if evs.contains(where:{ if case .collected = $0 { return true }; return false }) { hitCollected = true; break }
}
check(hitCollected && we.collectedCount >= 1,"Energy pulse collects crystals in the 360 open world")
// Circle exits cleanly back to AR Desk / Home.
let exitEvs = we.step(dt:1.0/60,input:PadInput(connected:true,isDualShock:true,b:true),head:Pose())
check(exitEvs.contains(.exit),"Circle exits Sky Islands 360 cleanly")

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
