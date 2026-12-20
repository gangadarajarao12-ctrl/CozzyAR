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
