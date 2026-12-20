import ARKit
import Vision
import CoreMotion
import UIKit

final class Tracking: NSObject, ARSessionDelegate {
    let ar = ARSession()
    let motion = CMMotionManager()
    private var reference: simd_float4x4?
    private var hand = PinchFilter()
    private var spread = Spread()
    var twoHands = false
    var lightweight = true
    var stationary = false
    private var position = RoomPosition()
    var samples: [HandSample] = []
    var tips: SIMD4<Float>? { samples.first?.tips }
    private var poseHold = PoseHold()
    var signalPose: ((PoseSign)->Void)?
    var closing = false
    var usablePinch: Bool { hand.closed && CACurrentMediaTime() > suppressUntil }
    var pinched: Bool { hand.closed }
    var lastScan: TimeInterval = 0
    var visionError = false
    var zoom: ((Float)->Void)?
    private var suppressUntil:TimeInterval = 0
    private let visionQueue = DispatchQueue(label:"cozzy.vision",qos:.userInitiated)
    private var busy = false, scanning = false
    private var last: TimeInterval = 0
    private var generation = 0
    var available = false
    var lastHand: TimeInterval = 0
    var select: (() -> Void)?
    var interruption: (() -> Void)?
    var ready = false
    var useAR = false
    var room = false
    var hasDepth = false
    var transform = matrix_identity_float4x4
    var camera: ARFrame? { useAR ? ar.currentFrame : nil }

    func start(hands: Bool, room: Bool, mesh: Bool) {
        stop()
        self.room = room
        scanning = hands
        useAR = (room || hands || mesh) && ARWorldTrackingConfiguration.isSupported
        if useAR {
            let c = ARWorldTrackingConfiguration()
            c.worldAlignment = .gravity
            if mesh {
                c.planeDetection = [.horizontal,.vertical]
                if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) { c.sceneReconstruction = .mesh }
                if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
            }
            ar.delegate = self
            ar.delegateQueue = .main
            ar.run(c,options:[.resetTracking,.removeExistingAnchors])
        }
        if !useAR {
            motion.deviceMotionUpdateInterval = 1.0/100
            motion.startDeviceMotionUpdates(using:.xArbitraryZVertical)
        }
    }
    func stop() {
        generation += 1
        ar.pause()
        ar.delegate = nil
        motion.stopDeviceMotionUpdates()
        suppressUntil = 0
        useAR = false
        ready = false
        scanning = false
        hasDepth = false
        samples = []
        poseHold = PoseHold()
        closing = false
        lastScan = 0
        visionError = false
        lastHand = 0
        last = 0
        available = false
        hand = PinchFilter()
        spread = Spread()
        center()
    }
    func center() {
        reference = nil
        position = RoomPosition()
        transform = matrix_identity_float4x4
    }
    func update(_ frame: ARFrame?) {
        var pose = matrix_identity_float4x4
        if useAR {
            ready = false
            available = false
            guard let frame, CACurrentMediaTime() - frame.timestamp < 0.30 else { return }
            ready = true
            if case .normal = frame.camera.trackingState { available = true }
            hasDepth = frame.sceneDepth != nil
            if case .notAvailable = frame.camera.trackingState { return }
            pose = frame.camera.transform
        } else if let att = motion.deviceMotion?.attitude {
            let m = att.rotationMatrix
            // Device to reference, landscapeRight. Map Z-up into Y-up as (x,z,-y).
            pose.columns.0 = SIMD4(-Float(m.m21),-Float(m.m23),Float(m.m22),0)
            pose.columns.1 = SIMD4(Float(m.m11),Float(m.m13),-Float(m.m12),0)
            pose.columns.2 = SIMD4(Float(m.m31),Float(m.m33),-Float(m.m32),0)
            ready = true
        } else { return }
        if stationary && !room { transform = matrix_identity_float4x4; return }
        if reference == nil { reference = levelReference(pose) }
        guard let reference else { return }
        transform = reference * pose
        let t = transform.columns.3
        position.update(SIMD3(t.x,t.y,t.z),reliable:useAR && available)
        transform.columns.3 = SIMD4(position.offset,1)
    }
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard scanning, !busy, frame.timestamp - last >= (lightweight ? 0.075 : 0.05) else { return }
        busy = true
        last = frame.timestamp
        let run = generation
        let image = frame.capturedImage
        let captured = frame.timestamp
        let allowPair = twoHands
        let calibration = Self.intrinsics(frame)
        visionQueue.async { [weak self] in
            let detection = try? Self.detect(image,allowPair,calibration)
            let pair = detection?.pair
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard self.generation == run, CACurrentMediaTime()-captured < 0.25 else { return }
                self.visionError = detection == nil
                self.lastScan = captured
                var readings = detection?.hands ?? []
                if readings.count == 2, let prev = self.samples.first?.joints[0] {
                    if let a = readings[0].joints[0], let b = readings[1].joints[0],
                       simd_distance(prev,b) < simd_distance(prev,a) { readings.reverse() }
                }
                self.samples = readings
                self.closing = (readings.first?.gap ?? 1) < 0.40 && !self.hand.closed
                let primary = readings.first
                if primary != nil { self.lastHand = captured }
                let signal = primary?.gap
                let sign = primary?.sign ?? .neutral
                if let held = self.poseHold.update(sign,point:primary?.joints[9] ?? .zero,now:captured) {
                    self.signalPose?(held)
                }
                if sign == .fist {
                    self.closing = false
                    _ = self.hand.sample(1)
                    return
                }
                let factor = self.spread.ratio(pair)
                if pair != nil {
                    _ = self.hand.sample(1)
                    self.suppressUntil = CACurrentMediaTime()+0.45
                    self.zoom?(factor)
                }
                guard CACurrentMediaTime() > self.suppressUntil else { return }
                if self.hand.sample(signal) { self.select?() }
            }
        }
    }
    static func intrinsics(_ frame: ARFrame) -> SIMD4<Float> {
        let k = frame.camera.intrinsics
        let w = Float(CVPixelBufferGetWidth(frame.capturedImage))
        let h = Float(CVPixelBufferGetHeight(frame.capturedImage))
        return SIMD4(k[0].x/w,k[1].y/h,k[2].x/w,k[2].y/h)
    }
    static func detect(_ image: CVPixelBuffer,_ two:Bool,_ k:SIMD4<Float>) throws
        -> (hands:[HandSample],pair:Float?) {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = two ? 2 : 1
        let handler = VNImageRequestHandler(cvPixelBuffer:image,orientation:.up,options:[:])
        try handler.perform([req])
        guard let hands = req.results else { return ([],nil) }
        let aspect = Float(CVPixelBufferGetWidth(image))/Float(CVPixelBufferGetHeight(image))
        func length(_ f: VNRecognizedPoint,_ g: VNRecognizedPoint) -> Float {
            hypot(Float(f.location.x-g.location.x)*aspect,Float(f.location.y-g.location.y))
        }
        func ray(_ point: VNRecognizedPoint) -> SIMD2<Float> {
            fingertipRay(SIMD2(Float(point.location.x),Float(point.location.y)),k)
        }
        let names: [VNHumanHandPoseObservation.JointName] = [
            .wrist,.thumbCMC,.thumbMP,.thumbIP,.thumbTip,
            .indexMCP,.indexPIP,.indexDIP,.indexTip,.middleMCP,.middlePIP,.middleDIP,.middleTip,
            .ringMCP,.ringPIP,.ringDIP,.ringTip,.littleMCP,.littlePIP,.littleDIP,.littleTip]
        let points = hands.compactMap { obs -> HandSample? in
            guard let pts = try? obs.recognizedPoints(.all),
                  let c = pts[.wrist], let d = pts[.indexMCP], c.confidence > 0.35, d.confidence > 0.35 else { return nil }
            let span = length(c,d)
            guard span > 0.045 else { return nil }
            let joints = names.map { name -> Point2? in
                guard let point = pts[name], point.confidence > 0.30 else { return nil }
                return ray(point)
            }
            var gap: Float?
            if let a = pts[.thumbTip], let b = pts[.indexTip], min(a.confidence,b.confidence) > 0.42 {
                gap = length(a,b)/span
            }
            return HandSample(joints:joints,gap:gap)
        }
        if points.count == 2 && points.allSatisfy({ ($0.gap ?? 1) < 0.39 && $0.sign != .fist }),
           let a = points[0].joints[8], let b = points[1].joints[8] {
            return (points,simd_distance(a,b))
        }
        return (points,nil)
    }
    func sessionWasInterrupted(_ session: ARSession) { interruption?() }
    func session(_ session: ARSession, didFailWithError error: Error) { interruption?() }
}
