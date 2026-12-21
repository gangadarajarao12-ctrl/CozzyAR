import ARKit
import Vision
import CoreMotion
import UIKit

final class Tracking: NSObject, ARSessionDelegate {
    let ar = ARSession()
    let motion = CMMotionManager()
    private var reference: simd_float4x4?
    private var hand = Grip()
    private let request = VNDetectHumanHandPoseRequest()
    // Vision reads this retained ARKit buffer on the serial vision queue.
    private struct Exposure: @unchecked Sendable { let pixels: CVPixelBuffer }
    var primary = HandMotion(), secondary = HandMotion()
    var coach = GestureCoach()
    var coaching = false, constrained = false
    var scans = 0
    var preferred = 0, stale = 0, lost = 0, swaps = 0, busySkips = 0
    var scanDelay = Timings()
    var visionDuration = Timings()
    private var owner = HandOwner()
    var cancelInput:(()->Void)?
    private var paused = false
    private var interruptedPose = false
    private var lastNormal:simd_float4x4?
    private(set) var heading:Float = 0
    private(set) var peakTurn:Float = 0
    var limitedCount = 0
    var canPinch:Bool { samples.first?.gap != nil && CACurrentMediaTime()-hand.lastGood < gestureTimeout }
    func clearInput() {
        cancelInput?()
        hand.release()
        closing = false
        samples = []
        poseHold = PoseHold()
        lastSign = .neutral
        lastHand = -10
        spread = Spread()
        primary = HandMotion()
        secondary = HandMotion()
        if coach.step == 1 { coach.gaps.removeAll() }
    }
    func setPaused(_ value:Bool) {
        guard value != paused else { return }
        paused = value
        generation += 1
        owner = HandOwner()
        clearInput()
    }
    var lastSign = PoseSign.neutral
    var threshold:Float {
        let t = UserDefaults.standard.float(forKey:"handThreshold5")
        return (0.29...0.45).contains(t) ? t : 0.36
    }
    func drawStep(_ now:Double,_ dt:Float) {
        primary.tick(now,dt)
        secondary.tick(now,dt)
        if now-hand.lastGood >= gestureTimeout && (hand.closed || hand.closing) {
            cancelInput?()
            hand.release()
            closing = false
        }
    }
    private var spread = Spread()
    var twoHands = false
    var stationary = false
    private var position = RoomPosition()
    var samples: [HandSample] = []
    var tips: SIMD4<Float>? { primary.tips }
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
        preferred = UserDefaults.standard.integer(forKey:"handSide6")
        scanDelay = Timings()
        visionDuration = Timings()
        stale = 0; lost = 0; swaps = 0; busySkips = 0; limitedCount = 0
        heading = 0; peakTurn = 0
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
        paused = false
        owner = HandOwner()
        hasDepth = false
        samples = []
        poseHold = PoseHold()
        closing = false
        lastScan = 0
        visionError = false
        lastHand = 0
        last = 0
        available = false
        hand = Grip()
        hand.threshold = threshold
        primary = HandMotion()
        secondary = HandMotion()
        coach = GestureCoach()
        scans = 0
        lastSign = .neutral
        constrained = false
        spread = Spread()
        center()
    }
    func center() {
        reference = nil
        position = RoomPosition()
        interruptedPose = false
        lastNormal = nil
        heading = 0
        transform = matrix_identity_float4x4
    }
    func update(_ frame: ARFrame?) {
        var pose = matrix_identity_float4x4
        if useAR {
            ready = false
            available = false
            guard let frame, CACurrentMediaTime() - frame.timestamp < 0.30 else {
                position.update(.zero,reliable:false)
                return
            }
            if case .normal = frame.camera.trackingState { available = true }
            hasDepth = frame.sceneDepth != nil
            if case .notAvailable = frame.camera.trackingState {
                position.update(.zero,reliable:false)
                return
            }
            ready = true
            pose = frame.camera.transform
            if !available {
                if !interruptedPose { limitedCount += 1 }
                interruptedPose = true
                position.update(.zero,reliable:false)
            }
        } else if let att = motion.deviceMotion?.attitude {
            let m = att.rotationMatrix
            // Device to reference, landscapeRight. Map Z-up into Y-up as (x,z,-y).
            pose.columns.0 = SIMD4(-Float(m.m21),-Float(m.m23),Float(m.m22),0)
            pose.columns.1 = SIMD4(Float(m.m11),Float(m.m13),-Float(m.m12),0)
            pose.columns.2 = SIMD4(Float(m.m31),Float(m.m33),-Float(m.m32),0)
            ready = true
        } else { return }
        if stationary && !room { transform = matrix_identity_float4x4; return }
        // Do not establish the world heading from an initializing camera.
        // The hand test and passthrough still run during limited tracking.
        if reference == nil && (!useAR || available) { reference = levelReference(pose) }
        if useAR && available {
            if interruptedPose, let prior = lastNormal, let old = levelReference(prior),
               let new = levelReference(pose), let base = reference {
                // Preserve the last stable yaw across a relocalization jump.
                // Ordinary small head turns still use the measured heading.
                let change = (old * pose).columns.2
                if abs(atan2(change.x,change.z)) > 0.45 {
                    reference = base * old.inverse * new
                }
            }
            interruptedPose = false
        }
        // Compare adjacent displayed poses, including real turns during limited tracking.
        if useAR { lastNormal = pose }
        guard let reference else { return }
        transform = reference * pose
        heading = atan2(transform.columns.2.x,transform.columns.2.z)*180 / Float.pi
        peakTurn = max(peakTurn,abs(heading))
        let t = transform.columns.3
        position.update(SIMD3(t.x,t.y,t.z),reliable:useAR && available)
        transform.columns.3 = SIMD4(position.offset,1)
    }
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let interval:Double = constrained ? 0.048 : 0.031
        guard scanning, !paused, frame.timestamp-last >= interval else { return }
        if busy { busySkips += 1; return }
        busy = true
        last = frame.timestamp
        let run = generation
        let image = Exposure(pixels:frame.capturedImage)
        let captured = frame.timestamp
        let allowPair = twoHands || preferred != 0
        let calibration = Self.intrinsics(frame)
        visionQueue.async { [weak self] in
            guard let detector = self?.request else { return }
            let started = CACurrentMediaTime()
            let detection = autoreleasepool { try? Self.detect(image.pixels,allowPair,calibration,detector) }
            let duration = CACurrentMediaTime()-started
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard self.generation == run, !self.paused else { return }
                let age = CACurrentMediaTime()-captured
                self.visionDuration.add(duration)
                self.scanDelay.add(age)
                guard age >= 0 && age < gestureTimeout else { self.stale += 1; return }
                self.visionError = detection == nil
                self.lastScan = captured
                self.scans += 1
                var readings = detection?.hands ?? []
                let locked = self.pinched || self.closing
                guard let i = self.owner.pick(readings,prefer:self.preferred,locked:locked,now:captured) else {
                    if !readings.isEmpty && locked { self.clearInput() }
                    self.lost += 1
                    self.observe([],pair:nil,at:captured)
                    return
                }
                if self.owner.changed && self.primary.resetID > 0 {
                    self.swaps += 1
                    self.clearInput()
                }
                if i != 0 { readings.swapAt(0,i) }
                if !self.twoHands { readings = Array(readings.prefix(1)) }
                self.observe(readings,pair:self.twoHands ? detection?.pair : nil,at:captured)
            }
        }
    }
    func observe(_ readings:[HandSample], pair:Float?, at captured:Double) {
        samples = readings
        guard let sample = readings.first else {
            if captured-lastHand >= gestureTimeout {
                if hand.closed || hand.closing { cancelInput?() }
                hand.release()
                closing = false
                lastSign = .neutral
                _ = spread.ratio(nil)
            }
            return
        }
        let identity = primary.resetID
        primary.ingest(sample,at:captured)
        if identity > 0 && identity != primary.resetID {
            cancelInput?()
            hand.release()
            poseHold = PoseHold()
            _ = spread.ratio(nil)
        }
        if readings.count > 1 { secondary.ingest(readings[1],at:captured) }
        lastHand = captured
        let sign = sample.sign
        lastSign = sign
        if pair != nil {
            if hand.closed || hand.closing { cancelInput?() }
            poseHold = PoseHold()
            hand.release()
            closing = false
            suppressUntil = captured+0.23
            zoom?(spread.ratio(pair))
            return
        }
        _ = spread.ratio(nil)
        if let held = poseHold.update(sign,point:sample.palmRoot ?? .zero,now:captured) {
            if coaching {
                coach.pose(held,captured)
                if coach.step == 4, let t = coach.calibrated {
                    UserDefaults.standard.set(t,forKey:"handThreshold5")
                }
            } else { signalPose?(held) }
        }
        if sign == .fist {
            if hand.closed || hand.closing { cancelInput?() }
            closing = false
            hand.release()
            return
        }
        if coaching {
            let was = coach.calibrated
            coach.observe(sample.gap,at:captured)
            if was == nil, let t = coach.calibrated {
                hand.threshold = t
                hand.release()
            }
        }
        guard captured > suppressUntil else { return }
        // A neutral open reading after a fist is required before a new selection.
        if hand.sample(sample.gap,at:captured) {
            if coaching { coach.pinch(captured) }
            select?()
        }
        closing = hand.closing
    }
    static func intrinsics(_ frame: ARFrame) -> SIMD4<Float> {
        let k = frame.camera.intrinsics
        let w = Float(CVPixelBufferGetWidth(frame.capturedImage))
        let h = Float(CVPixelBufferGetHeight(frame.capturedImage))
        return SIMD4(k[0].x/w,k[1].y/h,k[2].x/w,k[2].y/h)
    }
    static func detect(_ image: CVPixelBuffer,_ two:Bool,_ k:SIMD4<Float>,_ req:VNDetectHumanHandPoseRequest) throws
        -> (hands:[HandSample],pair:Float?) {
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
            guard let pts = try? obs.recognizedPoints(.all) else { return nil }
            let wrist = pts[.wrist], index = pts[.indexMCP], middle = pts[.middleMCP], little = pts[.littleMCP]
            var span:Float = 0
            if let c = wrist, c.confidence > 0.22, let d = index, d.confidence > 0.22 { span = length(c,d) }
            else if let c = wrist, c.confidence > 0.22, let d = middle, d.confidence > 0.28 { span = length(c,d)*0.95 }
            else if let c = wrist, c.confidence > 0.23, let d = pts[.ringMCP], d.confidence > 0.29 { span = length(c,d) }
            else if let c = index, let d = little, min(c.confidence,d.confidence) > 0.38 { span = length(c,d)*1.18 }
            guard span > 0.034 else { return nil }
            let joints = names.map { name -> Point2? in
                guard let point = pts[name], point.confidence > 0.23 else { return nil }
                return ray(point)
            }
            var gap: Float?
            if let a = pts[.thumbTip], let b = pts[.indexTip], min(a.confidence,b.confidence) > 0.32 {
                gap = length(a,b)/span
            }
            let side = obs.chirality == .left ? -1 : (obs.chirality == .right ? 1 : 0)
            return HandSample(joints:joints,gap:gap,side:side)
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
