import ARKit
import Vision
import CoreMotion
import UIKit

final class Tracking: NSObject, ARSessionDelegate {
    let ar = ARSession()
    let motion = CMMotionManager()
    private var reference: simd_float4x4?
    private var hand = PinchFilter()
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
            if mesh {
                c.planeDetection = [.horizontal,.vertical]
                if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) { c.sceneReconstruction = .mesh }
                if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
            }
            ar.delegate = self
            ar.delegateQueue = .main
            ar.run(c,options:[.resetTracking,.removeExistingAnchors])
        } else {
            motion.deviceMotionUpdateInterval = 1.0/100
            motion.startDeviceMotionUpdates(using:.xArbitraryZVertical)
        }
    }
    func stop() {
        generation += 1
        ar.pause()
        ar.delegate = nil
        motion.stopDeviceMotionUpdates()
        useAR = false
        ready = false
        scanning = false
        hasDepth = false
        lastHand = 0
        last = 0
        available = false
        hand = PinchFilter()
        center()
    }
    func center() {
        reference = nil
        transform = matrix_identity_float4x4
    }
    func update() {
        var pose = matrix_identity_float4x4
        if let frame = camera {
            ready = CACurrentMediaTime() - frame.timestamp < 0.4
            guard ready else { return }
            pose = frame.camera.viewMatrix(for:.landscapeRight).inverse
            if case .normal = frame.camera.trackingState { available = true } else { available = false }
            hasDepth = frame.sceneDepth != nil
        } else if !useAR, let att = motion.deviceMotion?.attitude {
            let m = att.rotationMatrix
            // Reference-to-device rotation transposed, then rotate to landscapeRight.
            pose.columns.0 = SIMD4(-Float(m.m21),-Float(m.m22),-Float(m.m23),0)
            pose.columns.1 = SIMD4(Float(m.m11),Float(m.m12),Float(m.m13),0)
            pose.columns.2 = SIMD4(Float(m.m31),Float(m.m32),Float(m.m33),0)
            ready = true
        } else { return }
        if reference == nil { reference = pose.inverse }
        transform = (reference ?? matrix_identity_float4x4) * pose
        if !available { transform.columns.3 = SIMD4(0,0,0,1) }
    }
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard scanning, !busy, frame.timestamp - last > 0.055 else { return }
        busy = true
        last = frame.timestamp
        let run = generation
        let image = frame.capturedImage
        visionQueue.async { [weak self] in
            let signal = Self.detect(image)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard self.generation == run else { return }
                if signal != nil { self.lastHand = CACurrentMediaTime() }
                if self.hand.sample(signal) { self.select?() }
            }
        }
    }
    static func detect(_ image: CVPixelBuffer) -> Float? {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 1
        let handler = VNImageRequestHandler(cvPixelBuffer:image,orientation:.up,options:[:])
        guard (try? handler.perform([req])) != nil,
              let obs = req.results?.first,
              let pts = try? obs.recognizedPoints(.all),
              let a = pts[.thumbTip], let b = pts[.indexTip],
              let c = pts[.wrist], let d = pts[.indexMCP],
              [a,b,c,d].allSatisfy({ $0.confidence > 0.42 }) else { return nil }
        let aspect = Float(CVPixelBufferGetWidth(image))/Float(CVPixelBufferGetHeight(image))
        func length(_ f: VNRecognizedPoint,_ g: VNRecognizedPoint) -> Float {
            hypot(Float(f.location.x-g.location.x)*aspect,Float(f.location.y-g.location.y))
        }
        let span = length(c,d)
        return span > 0.045 ? length(a,b)/span : nil
    }
    func sessionWasInterrupted(_ session: ARSession) { interruption?() }
    func session(_ session: ARSession, didFailWithError error: Error) { interruption?() }
}
