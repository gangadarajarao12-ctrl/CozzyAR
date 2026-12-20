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
    var tips: SIMD4<Float>?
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
        tips = nil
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
            let signal = detection?.gap, pair = detection?.pair
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard self.generation == run, CACurrentMediaTime()-captured < 0.25 else { return }
                self.visionError = detection == nil
                self.lastScan = captured
                if let tips = detection?.tips {
                    self.tips = tips
                    self.lastHand = captured
                }
                let factor = self.spread.ratio(pair)
                if pair != nil {
                    _ = self.hand.sample(nil)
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
        -> (gap:Float?,pair:Float?,tips:SIMD4<Float>?) {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = two ? 2 : 1
        let handler = VNImageRequestHandler(cvPixelBuffer:image,orientation:.up,options:[:])
        try handler.perform([req])
        guard let hands = req.results else { return (nil,nil,nil) }
        let aspect = Float(CVPixelBufferGetWidth(image))/Float(CVPixelBufferGetHeight(image))
        func length(_ f: VNRecognizedPoint,_ g: VNRecognizedPoint) -> Float {
            hypot(Float(f.location.x-g.location.x)*aspect,Float(f.location.y-g.location.y))
        }
        func ray(_ point: VNRecognizedPoint) -> SIMD2<Float> {
            fingertipRay(SIMD2(Float(point.location.x),Float(point.location.y)),k)
        }
        let points = hands.compactMap { obs -> (Float,VNRecognizedPoint,SIMD4<Float>)? in
            guard let pts = try? obs.recognizedPoints(.all),
              let a = pts[.thumbTip], let b = pts[.indexTip],
              let c = pts[.wrist], let d = pts[.indexMCP],
              [a,b,c,d].allSatisfy({ $0.confidence > 0.42 }) else { return nil }
            let span = length(c,d)
            guard span > 0.045 else { return nil }
            let thumb = ray(a), index = ray(b)
            return (length(a,b)/span,b,SIMD4(thumb.x,thumb.y,index.x,index.y))
        }
        if points.count == 2 && points.allSatisfy({ $0.0 < 0.39 }) {
            return (points[0].0,length(points[0].1,points[1].1),points[0].2)
        }
        return (points.first?.0,nil,points.first?.2)
    }
    func sessionWasInterrupted(_ session: ARSession) { interruption?() }
    func session(_ session: ARSession, didFailWithError error: Error) { interruption?() }
}
