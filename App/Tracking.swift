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
    private var useTranslation = false
    private var lastShift = SIMD3<Float>.zero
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
        useTranslation = mesh
        scanning = hands
        useAR = (room || hands || mesh) && ARWorldTrackingConfiguration.isSupported
        if useAR {
            let c = ARWorldTrackingConfiguration()
            if mesh {
                c.planeDetection = [.horizontal,.vertical]
                if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) { c.sceneReconstruction = .mesh }
                if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
            }
            ar.delegate = self
            ar.delegateQueue = .main
            ar.run(c,options:[.resetTracking,.removeExistingAnchors])
        }
        if !useAR || !mesh {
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
        lastHand = 0
        last = 0
        available = false
        hand = PinchFilter()
        spread = Spread()
        center()
    }
    func center() {
        reference = nil
        lastShift = .zero
        transform = matrix_identity_float4x4
    }
    func update() {
        var pose = matrix_identity_float4x4
        // Use one motion source throughout a session. Dropping a camera frame
        // while detecting fingers should never freeze or recenter the lounge.
        if let frame = camera {
            ready = CACurrentMediaTime() - frame.timestamp < 0.4
            if case .normal = frame.camera.trackingState { available = true } else { available = false }
            hasDepth = frame.sceneDepth != nil
        }
        if stationary && !room { transform = matrix_identity_float4x4; return }
        if useAR && useTranslation {
            guard ready, let frame = camera else { return }
            pose = frame.camera.viewMatrix(for:.landscapeRight).inverse
        } else if let att = motion.deviceMotion?.attitude {
            let m = att.rotationMatrix
            // Reference-to-device rotation transposed, then rotate to landscapeRight.
            pose.columns.0 = SIMD4(-Float(m.m21),-Float(m.m22),-Float(m.m23),0)
            pose.columns.1 = SIMD4(Float(m.m11),Float(m.m12),Float(m.m13),0)
            pose.columns.2 = SIMD4(Float(m.m31),Float(m.m32),Float(m.m33),0)
            if !useAR { ready = true }
        } else { return }
        if reference == nil { reference = pose.inverse }
        transform = (reference ?? matrix_identity_float4x4) * pose
        if useTranslation && available {
            let v = transform.columns.3
            let next = SIMD3(v.x,v.y,v.z)
            if simd_distance(next,lastShift) > 0.18 {
                // A relocalization should not throw the screen across the room.
                center()
                return
            }
            lastShift += (next-lastShift)*0.35
        }
        transform.columns.3 = SIMD4(lastShift,1)
    }
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard scanning, !busy, frame.timestamp - last >= (lightweight ? 0.075 : 0.05) else { return }
        busy = true
        last = frame.timestamp
        let run = generation
        let image = frame.capturedImage
        let captured = frame.timestamp
        let allowPair = twoHands
        visionQueue.async { [weak self] in
            let (signal,pair) = Self.detect(image,allowPair)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard self.generation == run, CACurrentMediaTime()-captured < 0.25 else { return }
                if signal != nil { self.lastHand = CACurrentMediaTime() }
                let factor = self.spread.ratio(pair)
                if pair != nil {
                    self.suppressUntil = CACurrentMediaTime()+0.45
                    self.zoom?(factor)
                }
                guard CACurrentMediaTime() > self.suppressUntil else { return }
                if self.hand.sample(signal) { self.select?() }
            }
        }
    }
    static func detect(_ image: CVPixelBuffer,_ two:Bool) -> (Float?,Float?) {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = two ? 2 : 1
        let handler = VNImageRequestHandler(cvPixelBuffer:image,orientation:.up,options:[:])
        guard (try? handler.perform([req])) != nil,
              let hands = req.results else { return (nil,nil) }
        let aspect = Float(CVPixelBufferGetWidth(image))/Float(CVPixelBufferGetHeight(image))
        func length(_ f: VNRecognizedPoint,_ g: VNRecognizedPoint) -> Float {
            hypot(Float(f.location.x-g.location.x)*aspect,Float(f.location.y-g.location.y))
        }
        let points = hands.compactMap { obs -> (Float,VNRecognizedPoint)? in
            guard let pts = try? obs.recognizedPoints(.all),
              let a = pts[.thumbTip], let b = pts[.indexTip],
              let c = pts[.wrist], let d = pts[.indexMCP],
              [a,b,c,d].allSatisfy({ $0.confidence > 0.42 }) else { return nil }
            let span = length(c,d)
            return span > 0.045 ? (length(a,b)/span,b) : nil
        }
        if points.count == 2 && points.allSatisfy({ $0.0 < 0.39 }) {
            return (points[0].0,length(points[0].1,points[1].1))
        }
        return (points.first?.0,nil)
    }
    func sessionWasInterrupted(_ session: ARSession) { interruption?() }
    func session(_ session: ARSession, didFailWithError error: Error) { interruption?() }
}
