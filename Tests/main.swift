import Foundation
import CoreGraphics
import simd
var viewer = Viewer()
let nativeAspect:Float = 2868.0/1320.0
let metrics = viewer.parameters(aspect:nativeAspect)
precondition(abs(metrics.x - 158.36348) < 0.001 && abs(metrics.y - 72.887) < 0.01)
precondition(viewer.centers() == SIMD4<Float>(-34,6,34,6))
precondition(viewer.warp == SIMD2<Float>(0.34,0.55))
viewer.trayAligned = false
viewer.leftX = 1.25
viewer.rightY = -2
precondition(viewer.centers() == SIMD4<Float>(-32.75,0,34,-2))
for spacing: Float in [55,63,68,75] {
    viewer.separation = spacing
    for offset:Float in [-4,0,4] {
        viewer.leftX = offset
        viewer.rightX = offset
        let centers = viewer.centers()
        let bounds = viewer.parameters(aspect:nativeAspect)
        precondition(centers.x + bounds.z <= 0 && centers.z - bounds.z >= 0)
        precondition(max(abs(centers.x),abs(centers.z))+bounds.z <= bounds.x/2)
        precondition(max(abs(centers.y),abs(centers.w))+bounds.z <= bounds.y/2)
    }
}
let serializedViewer = try JSONEncoder().encode(viewer)
let decodedViewer = try JSONDecoder().decode(Viewer.self,from:serializedViewer)
precondition(decodedViewer.centers() == viewer.centers())
print("PASS physical lens centers, dual distortion coefficients, aperture bounds and calibration persistence")
let fallback = viewport(CGSize(width:CGFloat.nan,height:0),scale:0.9)
let landscape = viewport(CGSize(width:1320,height:2868),scale:0.9)
precondition(fallback.width == 1200 && fallback.height == 600)
precondition(landscape.width == 2580 && landscape.height == 1188)
for size in [CGSize(width:0,height:0), CGSize(width:1188,height:2580), CGSize(width:2868,height:1320)] {
    let result = viewport(size,scale:0.66)
    precondition(result.width.isFinite && result.height.isFinite && result.height > 0)
    precondition(result.width > result.height && Int(result.width) % 2 == 0)
}
var spread = Spread()
precondition(spread.ratio(0.2) == 1)
precondition(spread.ratio(0.3) > 1)
precondition(spread.ratio(nil) == 1 && spread.ratio(0.1) == 1)
var filter = PinchFilter()
precondition(!filter.sample(0.23))
precondition(filter.sample(0.21))
precondition(!filter.sample(0.12))
precondition(!filter.sample(nil))
precondition(!filter.sample(0.22))
precondition(!filter.sample(0.6))
precondition(!filter.sample(0.23))
precondition(filter.sample(0.22))
let cues = Cue.parse("1\r\n00:01:00,400 --> 00:01:02,500\r\nA\r\nB\r\n\r\n2\r\nbad --> 0\r\n")
precondition(cues.count == 1 && cues[0].text == "A\nB" && abs(cues[0].start-60.4) < 0.001)
precondition(aimSlot(x:0,y:0,count:7) == 3)
precondition(aimSlot(x:0,y:0.1,count:7) == nil)
precondition(aimSlot(x:Float.nan,y:0,count:7) == nil)
precondition(clockTime(66) == "01:06" && clockTime(.nan) == "--:--")
for i in 0..<6 {
    precondition(aimSlot(x:(Float(i)-2.5)*0.149,y:0,count:6) == i)
}
print("PASS pinch hysteresis, lost landmarks, captions, dock selection, clock")


let worldUp = SIMD3<Float>(0,1,0)
for yaw: Float in [-3,-0.35,0,0.7,3.1] {
    let turn = simd_quatf(angle:yaw,axis:worldUp)
    let pitch = simd_quatf(angle:0.32,axis:SIMD3<Float>(1,0,0))
    let roll = simd_quatf(angle:-0.15,axis:SIMD3<Float>(0,0,1))
    var pose = simd_float4x4(turn * pitch * roll)
    pose.columns.3 = SIMD4(1.5,2,3,1)
    let base = levelReference(pose)!
    precondition(simd_distance(base * SIMD4<Float>(worldUp,0), SIMD4<Float>(worldUp,0)) < 0.0001)
    precondition(simd_distance((base * pose).columns.3,SIMD4<Float>(0,0,0,1)) < 0.0001)
    let level = base * simd_float4x4(turn)
    precondition(simd_distance(level.columns.2,SIMD4<Float>(0,0,1,0)) < 0.0001)
}
let ceiling = simd_float4x4(simd_quatf(angle:Float.pi/2,axis:SIMD3<Float>(1,0,0)))
precondition(levelReference(ceiling) == nil)
var roomPosition = RoomPosition()
roomPosition.update(.zero,reliable:true)
roomPosition.update(SIMD3(0.06,0,0),reliable:true)
roomPosition.update(SIMD3(0.09,0,0),reliable:false)
precondition(roomPosition.offset.x == 0.06)
roomPosition.update(SIMD3(1,0,0),reliable:true)
precondition(abs(roomPosition.offset.x-0.06) < 0.0001)
roomPosition.update(SIMD3(1.01,0,0),reliable:true)
precondition(abs(roomPosition.offset.x-0.07) < 0.0001)
var drag = WindowDrag()
let original = SIMD2<Float>(0.1,0.19)
let first = drag.place(original,at:SIMD2(-0.1,-0.22))
precondition(simd_distance(first,original)<0.0001)
let moved = drag.place(first,at:SIMD2(-0.04,-0.20))
precondition(simd_distance(moved,SIMD2(0.16,0.21))<0.0001)
precondition(drag.place(moved,at:SIMD2(2,2)) == moved)
let calibration = SIMD4<Float>(0.7,1.2,0.49,0.52)
let tip = fingertipRay(SIMD2(0.56,0.72),calibration)
precondition(simd_distance(tip,SIMD2(0.1,0.2))<0.0001)
print("PASS level horizon, yaw recenter, position recovery, grab offset, fingertip projection")

var sample = HandSample(joints:Array(repeating:nil,count:21),gap:0.8)
sample.joints[0] = .zero
sample.joints[9] = Point2(0,0.10)
for i in [8,12,16,20] {
    sample.joints[i-2] = Point2(0,0.15)
    sample.joints[i] = Point2(0,0.20)
}
precondition(sample.sign == .palm)
var poseHold = PoseHold()
for i in 0...5 { precondition(poseHold.update(sample.sign,point:.zero,now:Double(i)/10) == nil) }
precondition(poseHold.update(sample.sign,point:.zero,now:0.61) == .palm)
precondition(poseHold.update(sample.sign,point:.zero,now:0.73) == nil)
for i in [8,12,16,20] { sample.joints[i] = Point2(0,0.09) }
precondition(sample.sign == .fist)
for i in 0...3 { precondition(poseHold.update(sample.sign,point:.zero,now:1+Double(i)/10) == nil) }
precondition(poseHold.update(sample.sign,point:.zero,now:1.45) == .fist)
sample.joints[0] = nil
precondition(sample.sign == .neutral)
for mode: Surface in [.ring,.more,.keyboard,.gallery,.solid,.ink,.theater,.game] {
    for numbers in [true,false] {
        let keys = Pads.items(mode,numbers:numbers)
        precondition(!keys.isEmpty)
        for key in keys {
            precondition(keys.filter { $0.contains(key.center) }.count == 1)
            precondition(simd_length(key.center) < 0.56)
        }
    }
}
var room = Placement()
room.centers[.photo] = Point2(-0.25,0.20)
room.resize(.photo,by:5)
room.resize(.time,by:0.1)
let saved = try JSONEncoder().encode(room)
let recalled = try JSONDecoder().decode(Placement.self,from:saved)
precondition(recalled.centers == room.centers && recalled.sizes[.photo] == 1.85 && recalled.sizes[.time] == 0.45)
var game = StarRound()
game.restart(10)
game.update(10.3)
game.score(game.target,at:10.3)
precondition(game.points == 1)
game.update(41)
game.score(game.target,at:41)
precondition(game.remaining == 0 && game.points == 1)
game.restart(45,change:true)
game.update(47)
precondition(game.beat && game.misses == 1 && game.points == 0)
precondition(AudioPacket.frames(AudioPacket.tag + Data(count:3840)) == 960)
precondition(AudioPacket.frames(AudioPacket.cd + Data(count:3528)) == 882)
precondition(AudioPacket.frames(AudioPacket.tag + Data(count:1)) == nil)
precondition(AudioPacket.frames(Data(count:3844)) == nil)
print("PASS palm, fist, missing joints, launcher, tool controls, keyboard, window storage, games and PCM")

let shortID = "Btf4mN37OsU"
precondition(youTubeVideoID("https://youtu.be/\(shortID)?si=abc") == shortID)
precondition(youTubeVideoID("https://www.youtube.com/watch?v=\(shortID)&t=20") == shortID)
precondition(youTubeVideoID("https://www.youtube.com/shorts/\(shortID)") == shortID)
precondition(youTubeVideoID("https://youtu.be.example/\(shortID)") == nil)
precondition(youTubeVideoID("https://www.youtube.com/watch?v=broken") == nil)
precondition(youTubeVideoID("http://youtu.be/\(shortID)") == nil)
for custom in [false,true] {
    var lenses = Viewer()
    if custom { lenses.leftX = 2; lenses.rightY = -1; lenses.trayAligned = false }
    let preview = PreviewGeometry(CGSize(width:956,height:440),viewer:lenses)!
    let left = preview.primary
    let right = left.offsetBy(dx:preview.offset.x,dy:preview.offset.y)
    let c = lenses.centers()
    let unit = 956 / CGFloat(lenses.displayWidth)
    precondition(abs(left.midX-478-CGFloat(c.x)*unit)<0.001)
    precondition(abs(left.midY-220+CGFloat(c.y)*unit)<0.001)
    precondition(abs(right.midX-478-CGFloat(c.z)*unit)<0.001)
    precondition(abs(right.midY-220+CGFloat(c.w)*unit)<0.001)
    precondition(left.width >= 200 && left.height >= 200)
    precondition(hypot(left.width/2,left.height/2) < CGFloat(lenses.parameters(aspect:nativeAspect).z)*unit)
}
print("PASS YouTube link validation, single-player viewport bounds and both adjusted optical centers")

var grip = Grip()
precondition(!grip.sample(0.8,at:0))
precondition(!grip.sample(0.20,at:0.032))
precondition(!grip.sample(nil,at:0.065))
precondition(grip.sample(0.22,at:0.099))
precondition(!grip.sample(0.15,at:0.135))
precondition(grip.closed)
precondition(!grip.sample(nil,at:0.38))
precondition(!grip.closed)
for t in 1...4 { precondition(!grip.sample(0.15,at:0.4+Double(t)*0.032)) }
precondition(!grip.sample(0.8,at:0.60))
precondition(!grip.sample(0.22,at:0.64))
precondition(grip.sample(0.18,at:0.68))
var coach = GestureCoach()
coach.pose(.palm,1)
for i in 0..<8 { coach.observe(0.25,at:2+Double(i)*0.033) }
precondition(coach.step == 2 && abs((coach.calibrated ?? 0)-0.39) < 0.001)
coach.pinch(3)
coach.pose(.fist,4)
precondition(coach.step == 4)
var motion = HandMotion()
sample.joints[0] = .zero
sample.joints[8] = Point2(0.12,0.03)
motion.ingest(sample,at:1)
motion.tick(1.04,0.05)
let fixed = motion.rendered[8]
precondition(fixed != nil && motion.alpha == 1)
sample.joints[8] = nil
motion.ingest(sample,at:1.06)
motion.tick(1.09,0.05)
precondition(motion.rendered[8] == fixed)
motion.tick(1.25,0.05)
precondition(motion.alpha>0 && motion.alpha<1)
motion.tick(1.36,0.03)
precondition(motion.alpha==0)
var swipe = ScrollGesture()
precondition(swipe.update(.zero,0)==0 && swipe.update(Point2(0,0.17),0.11)==1)
precondition(searchDestination("the sea",site:"youtube")?.host == "m.youtube.com")
precondition(searchDestination("file:///x",site:"browser") == nil)
precondition(searchDestination("https://tom@example.com",site:"browser") == nil)
precondition(searchDestination("example.com",site:"browser")?.host == "example.com")
var perfCheck = Performance()
for n in 0...150 { perfCheck.tick(1+Double(n)*0.025,n) }
precondition(perfCheck.reduced)
for n in 0...550 { perfCheck.tick(5+Double(n)/60,n+151) }
precondition(!perfCheck.reduced)
print("PASS hand fade, pinch recovery, repeat suppression, coach, swipes, HTTPS search, load reduction")

precondition(!validAim(fingers:true,controller:false,age:0.15,fist:false))
precondition(!validAim(fingers:true,controller:false,age:0.04,fist:true))
precondition(validAim(fingers:true,controller:false,age:0.05,fist:false))
precondition(validAim(fingers:false,controller:false,age:2,fist:false))
precondition(validAim(fingers:true,controller:true,age:2,fist:false))
var cold = Grip()
for i in 0...4 { precondition(!cold.sample(0.15,at:Double(i)*0.04)) }
game.restart(60,night:true)
game.update(61)
game.score(game.target,at:61)
precondition(game.night && game.beat && game.points==1)
game.restart(62,night:false)
precondition(!game.night && !game.beat)
print("PASS dwell lockout on loss, initial closed-hand lockout, head fallback, Night Watch")

// Replay observations on the capture clock, independently of display ticks.
var replayFailures = 0
func verifyReplay(_ condition: Bool, _ label: String) {
    if !condition { replayFailures += 1 }
    print((condition ? "PASS " : "FAIL ") + label)
}
var openHand = HandSample(joints:Array(repeating:nil,count:21),gap:0.9)
openHand.joints[0] = .zero
openHand.joints[4] = Point2(-0.09,0.12)
for digit in 0..<4 {
    let base = 5+digit*4
    let x = Float(digit)*0.03-0.045
    for joint in 0..<4 {
        openHand.joints[base+joint] = Point2(x,0.11+Float(joint)*0.038)
    }
}
var occluded = openHand
occluded.joints[9] = nil
verifyReplay(occluded.sign == .palm,"palm survives a missing middle knuckle")
for i in [8,12,16,20] { occluded.joints[i] = Point2(0,0.07) }
occluded.gap = nil
verifyReplay(occluded.sign == .fist,"fist survives a missing middle knuckle")
var handReplay = HandMotion()
handReplay.ingest(openHand,at:10)
handReplay.tick(10.01,0.03)
var missing = openHand
missing.joints[0] = nil
missing.joints[8] = nil
missing.gap = nil
for n in 1...6 {
    let t = 10+Double(n)/30
    handReplay.ingest(missing,at:t)
    handReplay.tick(t+0.01,0.033)
}
verifyReplay(handReplay.rendered[0] != nil && handReplay.stamped[0] == 10,
             "wrist occlusion keeps a visual hand without reporting a fresh wrist")
verifyReplay(handReplay.rendered[8] == nil,"missing fingertip expires")
handReplay.tick(10.306,0.033)
// Repeat with a later final wrist observation relative to the last hand.
var flicker = HandMotion()
flicker.ingest(openHand,at:15)
flicker.tick(15.01,0.03)
flicker.ingest(missing,at:15.10)
flicker.tick(15.16,0.03)
let expired = flicker.rendered[8] == nil
flicker.tick(15.22,0.03)
verifyReplay(expired && flicker.rendered[8] == nil,"lost fingertip never flashes back during fade")
var interruptedPinch = GestureCoach()
interruptedPinch.pose(.palm,20)
for i in 0..<4 { interruptedPinch.observe(0.26,at:20.1+Double(i)*0.034) }
interruptedPinch.observe(0.85,at:20.26)
for i in 0..<4 { interruptedPinch.observe(0.25,at:21+Double(i)*0.034) }
verifyReplay(interruptedPinch.step == 1,"calibration requires one continuous pinch")
interruptedPinch.pose(.fist,21.2)
verifyReplay(!interruptedPinch.instruction(21.25).contains("Fist OK"),"coach rejects out-of-order gestures")
var slowGrip = Grip()
_ = slowGrip.sample(0.90,at:30)
_ = slowGrip.sample(0.18,at:30.125)
verifyReplay(slowGrip.sample(0.20,at:30.25),"intentional pinch works at eight scans per second")
if replayFailures != 0 { print("Failed hand replays: \(replayFailures)"); exit(1) }

// Returning from limited AR tracking must not move a seated viewer's windows.
var recovery = RoomPosition()
recovery.update(.zero,reliable:true)
recovery.update(SIMD3(0.04,0,0),reliable:true)
recovery.update(SIMD3(0.09,0,0),reliable:false)
recovery.update(SIMD3(0.12,0,0),reliable:true)
verifyReplay(abs(recovery.offset.x-0.04) < 0.0001,"no small window jump when tracking recovers")
recovery.update(SIMD3(0.13,0,0),reliable:true)
verifyReplay(abs(recovery.offset.x-0.05) < 0.0001,"normal motion resumes after recovery")
var fragmented = PoseHold()
for i in 0...4 { _ = fragmented.update(.palm,point:.zero,now:40+0.1*Double(i)) }
verifyReplay(fragmented.update(.palm,point:.zero,now:40.58) == nil,"a palm cannot fire across an input timeout")
var sparse = Grip()
_ = sparse.sample(0.8,at:41)
_ = sparse.sample(0.15,at:41.02)
_ = sparse.sample(0.14,at:41.07)
_ = sparse.sample(nil,at:41.22)
verifyReplay(!sparse.closed,"a missing pinch releases at the same deadline as drawing")
if replayFailures != 0 { print("Failed continuity replays: \(replayFailures)"); exit(1) }

// v0.6 contracts for the parts of the pipeline shared by both modes.
var interruption = FrameGate()
precondition(interruption.step(fresh:false,now:1) == .waiting)
precondition(interruption.step(fresh:true,now:1.1) == .waiting)
precondition(interruption.step(fresh:true,now:1.15) == .live)
precondition(interruption.step(fresh:false,now:10) == .waiting)
precondition(interruption.step(fresh:true,now:10.1) == .waiting)
precondition(interruption.step(fresh:true,now:10.2) == .live)
precondition(interruption.step(fresh:false,now:15) == .waiting)
precondition(interruption.step(fresh:false,now:19.2) == .expired)
var order = HandOwner()
var leftHand = openHand, rightHand = openHand
leftHand.side = -1
rightHand.side = 1
rightHand.joints[0] = Point2(0.2,0)
precondition(order.pick([leftHand,rightHand],prefer:1,locked:false,now:0)==1)
precondition(order.pick([rightHand,leftHand],prefer:1,locked:true,now:0.03)==0)
precondition(order.pick([leftHand],prefer:1,locked:true,now:0.05)==nil)
precondition(order.pick([leftHand],prefer:1,locked:false,now:0.6)==0)
precondition(order.pick([],prefer:0,locked:false,now:1)==nil)
precondition(order.pick([rightHand,leftHand],prefer:-1,locked:false,now:1.2)==1)
precondition(order.pick([leftHand,leftHand],prefer:-1,locked:true,now:1.23)==nil)
var times = Timings()
precondition(times.summary == "—")
for i in 1...300 { times.add(Double(i)/1000.0) }
times.add(.nan)
precondition(times.count == 240 && times.percentile(0.95)==288)
var stored = Placement()
stored.scene = "Forest"
stored.mix = 0.5
let loadedScene = try JSONDecoder().decode(Placement.self,from:JSONEncoder().encode(stored))
precondition(loadedScene.restored(camera:true).world == 5 && loadedScene.restored(camera:true).cover==0.5)
precondition(loadedScene.restored(camera:false).cover==1)
stored.scene = "Unknown"
stored.mix = 12
precondition(stored.restored(camera:true).world == 0 && stored.restored(camera:true).cover==1)
precondition(movieKey(URL(fileURLWithPath:"/a/movie.mp4")) != movieKey(URL(fileURLWithPath:"/b/movie.mp4")))
precondition(!movieKey(URL(fileURLWithPath:"/a/movie.mp4")).contains("movie.mp4"))
precondition(searchDestination("One Piece ep. 3",site:"youtube")?.host=="m.youtube.com")
precondition(searchDestination("https://youtu.be/Btf4mN37OsU",site:"youtube")?.host=="m.youtube.com")
precondition(!validAim(fingers:true,controller:false,age:gestureTimeout,fist:false))
precondition(validAim(fingers:true,controller:false,age:0.13,fist:false))
print("PASS v0.6 interruption recovery, hand ownership, timings, resume, scenes, YouTube, aim")

// Compare display-rate interpolation against the same 20 Hz observations.
for hz in [60,120] {
    var model = HandMotion()
    var point = openHand
    var previousX:Float = -1
    for frame in 0..<(hz/2) {
        let now = 10+Double(frame)/Double(hz)
        if frame % (hz/20) == 0 {
            point.joints[8] = Point2(Float(frame)/Float(hz)*0.5,0)
            model.ingest(point,at:now)
        }
        model.tick(now,1/Float(hz))
        let x = model.rendered[8]!.x
        precondition(x >= previousX && x <= 0.226)
        previousX = x
    }
    precondition(previousX > 0.20 && model.alpha == 1)
    model.tick(10.64,1/Float(hz))
    let fading = model.alpha
    model.tick(10.75,1/Float(hz))
    precondition(fading > 0 && fading < 1 && model.alpha == 0)
}
print("PASS continuous synthetic finger movement and fade at 60 and 120 display steps per second")
