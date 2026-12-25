import ARKit
import Vision

extension Pose {
    init(_ m:simd_float4x4) {
        func v(_ c:SIMD4<Float>) -> V3 { V3(c.x,c.y,c.z) }
        self.init(x:v(m.columns.0),y:v(m.columns.1),z:v(m.columns.2),p:v(m.columns.3))
    }
    var matrix:simd_float4x4 { simd_float4x4(SIMD4(x,0),SIMD4(y,0),SIMD4(z,0),SIMD4(p,1)) }
}

/// Focal lengths and centre relative to the picture size.
func calibration(_ camera:ARCamera) -> SIMD4<Float> {
    let k = camera.intrinsics, w = Float(camera.imageResolution.width), h = Float(camera.imageResolution.height)
    return SIMD4(k.columns.0.x/w,k.columns.1.y/h,k.columns.2.x/w,k.columns.2.y/h)
}

/// Hybrid dual-engine hand detector combining Google MediaPipe 3D metric landmarks
/// with Apple Vision fallback and rear LiDAR palm-depth anchoring.
/// Shared by BOTH the live headset and the Hand Setup calibration screen.
final class HandEye: @unchecked Sendable {
    struct Result { let hands:[HandObservation], head:Pose, time:Double, engine:String }
    private struct Picture: @unchecked Sendable { let image:CVPixelBuffer, depth:CVPixelBuffer?, depthConf:CVPixelBuffer? }
    private let queue = DispatchQueue(label:"cozzy.hands",qos:.userInitiated)
    private let lock = NSLock()
    private let request = VNDetectHumanHandPoseRequest()
    private let mediaPipe = MediaPipeHands()
    private var busy = false, last = 0.0, lastFound = 0.0, run = 0
    private var ready:Result?
    private var failed = false
    private var isHot = false
    private var mode:TrackerMode = .fusion
    private var mpMisses = 0
    private var usingFallback = false
    private var visProbeCount = 0
    private(set) var lastEngine = "idle"
    private(set) var lastMs = 0
    var trackerMode:TrackerMode {
        get { lock.lock(); defer { lock.unlock() }; return mode }
        set { lock.lock(); mode = newValue; mpMisses = 0; usingFallback = false; visProbeCount = 0; lock.unlock() }
    }
    var mediaPipeStatus:String { mediaPipe.backendName }
    var hot:Bool {
        get { lock.lock(); defer { lock.unlock() }; return isHot }
        set { lock.lock(); isHot = newValue; lock.unlock() }
    }
    /// Set while a PC code should be looked for. Called on the main thread.
    var code:((String)->Void)? { get { lock.lock(); defer { lock.unlock() }; return seen } set { lock.lock(); seen = newValue; lock.unlock() } }
    private var seen:((String)->Void)?
    private var round = 0

    init() { request.maximumHandCount = 2 }
    func reset() { lock.lock(); run += 1; ready = nil; last = 0; failed = false; lock.unlock() }

    /// Newest unread result.
    func take() -> Result? { lock.lock(); defer { lock.unlock() }; let r = ready; ready = nil; return r }

    /// Synchronous dual-engine detection used by HandSetup preview camera (already off main thread).
    /// Uses sticky hysteresis so Fusion never flickers frame-by-frame between 3D MP and 2D Vision.
    func detectBuffer(_ buf:CVPixelBuffer,calibration k:SIMD4<Float>,at t:Double) -> (hands:[HandObservation],engine:String) {
        let began = CACurrentMediaTime()
        let activeMode = trackerMode
        var result:([HandObservation],String) = ([],"ERR")
        if activeMode == .appleVision {
            result = runVision(buf,k:k,depth:nil,depthConf:nil,tag:"VIS")
        } else if activeMode == .mediapipe3D {
            let mp = mediaPipe.detect(pixelBuffer:buf,calibration:k,depth:nil,depthConf:nil,at:t) ?? []
            result = (mp,"MP3D·\(mediaPipe.backendName.prefix(1))")
        } else {
            // Sticky Fusion: try MP3D unless already resting on Vision fallback (probe MP3D every 6th frame).
            let shouldTryMP = !usingFallback || visProbeCount >= 6
            if shouldTryMP {
                visProbeCount = 0
                if let mpHands = mediaPipe.detect(pixelBuffer:buf,calibration:k,depth:nil,depthConf:nil,at:t) {
                    if !mpHands.isEmpty {
                        mpMisses = 0; usingFallback = false
                        result = (mpHands,"MP3D·\(mediaPipe.backendName.prefix(1))")
                    } else {
                        mpMisses += 1
                        if mpMisses >= 4 {
                            usingFallback = true
                            result = runVision(buf,k:k,depth:nil,depthConf:nil,tag:"VIS(fb)")
                        } else {
                            // Hold briefly on MP3D rather than flickering into Vision on a 1-frame miss.
                            result = ([],"MP3D·\(mediaPipe.backendName.prefix(1))")
                        }
                    }
                } else {
                    usingFallback = true
                    result = runVision(buf,k:k,depth:nil,depthConf:nil,tag:"VIS(fb)")
                }
            } else {
                visProbeCount += 1
                result = runVision(buf,k:k,depth:nil,depthConf:nil,tag:"VIS(fb)")
            }
        }
        let ms = Int(((CACurrentMediaTime()-began)*1000).rounded())
        let label = "\(result.1) \(ms)ms"
        lock.lock(); lastEngine = label; lastMs = ms; lock.unlock()
        return (result.0,label)
    }

    private func runVision(_ buf:CVPixelBuffer,k:SIMD4<Float>,depth:CVPixelBuffer?,depthConf:CVPixelBuffer?,tag:String) -> ([HandObservation],String) {
        do {
            try VNImageRequestHandler(cvPixelBuffer:buf,orientation:.up,options:[:]).perform([request])
            return ((request.results ?? []).compactMap { Self.read($0,k,depth,depthConf) },tag)
        } catch {
            return ([],"ERR")
        }
    }

    func offer(_ frame:ARFrame) {
        let t = frame.timestamp
        lock.lock()
        // Smooth 30 Hz active scan (55 ms when warm/idle) keeps GPU headroom clear for stereo video.
        let every = isHot ? 0.055 : (t-lastFound > 3.5 ? 0.055 : 0.033)
        guard t-last >= every else { lock.unlock(); return }
        guard !busy else { lock.unlock(); Report.shared.skip(); return }
        busy = true; last = t
        let id = run, activeMode = mode
        lock.unlock()
        let picture = Picture(image:frame.capturedImage,depth:frame.sceneDepth?.depthMap,depthConf:frame.sceneDepth?.confidenceMap)
        let head = Pose(frame.camera.transform), k = calibration(frame.camera)
        queue.async { [self] in
            let began = CACurrentMediaTime()
            var hands:[HandObservation] = [], problem:String?, used = "VIS"
            autoreleasepool {
                if activeMode == .appleVision {
                    do {
                        try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([request])
                        hands = (request.results ?? []).compactMap { Self.read($0,k,picture.depth,picture.depthConf) }
                        used = "VIS"
                    } catch { problem = error.localizedDescription }
                } else if activeMode == .mediapipe3D {
                    hands = mediaPipe.detect(pixelBuffer:picture.image,calibration:k,depth:picture.depth,depthConf:picture.depthConf,at:t) ?? []
                    used = "MP3D·\(mediaPipe.backendName.prefix(1))"
                } else {
                    // Sticky Fusion: never run both detectors back-to-back on a single-frame miss.
                    let shouldTryMP = !usingFallback || visProbeCount >= 6
                    if shouldTryMP {
                        visProbeCount = 0
                        if let mpHands = mediaPipe.detect(pixelBuffer:picture.image,calibration:k,depth:picture.depth,depthConf:picture.depthConf,at:t) {
                            if !mpHands.isEmpty {
                                mpMisses = 0; usingFallback = false
                                hands = mpHands
                                used = "MP3D·\(mediaPipe.backendName.prefix(1))"
                            } else {
                                mpMisses += 1
                                if mpMisses >= 4 {
                                    usingFallback = true
                                    do {
                                        try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([request])
                                        hands = (request.results ?? []).compactMap { Self.read($0,k,picture.depth,picture.depthConf) }
                                        used = "VIS(fb)"
                                    } catch { problem = error.localizedDescription }
                                } else {
                                    used = "MP3D·\(mediaPipe.backendName.prefix(1))"
                                }
                            }
                        } else {
                            usingFallback = true
                            do {
                                try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([request])
                                hands = (request.results ?? []).compactMap { Self.read($0,k,picture.depth,picture.depthConf) }
                                used = "VIS(fb)"
                            } catch { problem = error.localizedDescription }
                        }
                    } else {
                        visProbeCount += 1
                        do {
                            try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([request])
                            hands = (request.results ?? []).compactMap { Self.read($0,k,picture.depth,picture.depthConf) }
                            used = "VIS(fb)"
                        } catch { problem = error.localizedDescription }
                    }
                }
                round += 1
                if let code, round%8 == 0 {
                    do {
                        let look = VNDetectBarcodesRequest(); look.symbologies = [.qr]
                        try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([look])
                        if let text = look.results?.compactMap(\.payloadStringValue).first(where:{ $0.split(separator:"|").count == 3 }) {
                            DispatchQueue.main.async { code(text) }
                        }
                    } catch { }
                }
            }
            let now = CACurrentMediaTime()
            let ms = Int(((now-began)*1000).rounded())
            let label = "\(used) \(ms)ms"
            Report.shared.scan(found:hands.count,took:now-began,age:now-t)
            lock.lock()
            busy = false
            lastEngine = label
            lastMs = ms
            if id == run {
                ready = Result(hands:hands,head:head,time:t,engine:label)
                if !hands.isEmpty { lastFound = t }
            }
            let tell = problem != nil && !failed
            if tell { failed = true }
            lock.unlock()
            if tell { Report.shared.note("hand recognition problem: "+problem!) }
        }
    }

    static let names:[VNHumanHandPoseObservation.JointName] = [
        .wrist,.thumbCMC,.thumbMP,.thumbIP,.thumbTip,.indexMCP,.indexPIP,.indexDIP,.indexTip,
        .middleMCP,.middlePIP,.middleDIP,.middleTip,.ringMCP,.ringPIP,.ringDIP,.ringTip,
        .littleMCP,.littlePIP,.littleDIP,.littleTip]

    /// Reads one Vision hand observation into a confidence-weighted, chirality-tagged HandObservation.
    /// Used by both Headset AR tracking and the Hand Setup calibration preview.
    static func read(_ hand:VNHumanHandPoseObservation,_ k:SIMD4<Float>,_ depth:CVPixelBuffer?,_ depthConf:CVPixelBuffer? = nil) -> HandObservation? {
        guard let points = try? hand.recognizedPoints(.all) else { return nil }
        var spots:[V2?] = []
        var samples:[JointSample?] = []
        var validCount = 0
        for name in names {
            guard let p = points[name], p.confidence >= 0.20 else {
                spots.append(nil)
                samples.append(nil)
                continue
            }
            let u = Float(p.location.x), v = 1-Float(p.location.y)
            spots.append(V2(u,v))
            let dir = V2((u-k.z)/k.x,(k.w-v)/k.y)
            samples.append(JointSample(pos:dir,conf:Float(p.confidence)))
            validCount += 1
        }
        guard validCount >= 8 else { return nil }
        let side:HandSide
        switch hand.chirality {
        case .left: side = .left
        case .right: side = .right
        default: side = .unknown
        }
        var obs = HandObservation(samples:samples,side:side,depth:nil,tipDepth:nil,engine:.vision)
        guard obs.palmScale > 0.028 else { return nil }
        guard attachDepth(to:&obs,spots:spots,depth:depth,depthConf:depthConf) else { return nil }
        return obs
    }

    /// Attaches confidence-filtered LiDAR palm depth (background rejection & occlusion mask)
    /// and index-tip depth (direct touch). Never used to penalize fingertip-to-fingertip pinches.
    static func attachDepth(to obs:inout HandObservation,spots:[V2?],depth:CVPixelBuffer?,depthConf:CVPixelBuffer? = nil) -> Bool {
        guard let depth else { return true }
        CVPixelBufferLockBaseAddress(depth,.readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depth,.readOnly) }
        if let depthConf { CVPixelBufferLockBaseAddress(depthConf,.readOnly) }
        defer { if let depthConf { CVPixelBufferUnlockBaseAddress(depthConf,.readOnly) } }
        let palm = [0,5,9,13,17].compactMap { spots[$0] }.compactMap { metres(depth,depthConf,$0) }.sorted()
        if !palm.isEmpty {
            let d = palm[palm.count/2]
            // Ignore distant background hands/false positives past arm's reach.
            if d > 1.15 { return false }
            obs.depth = d
        }
        // Read slightly behind the index tip for direct touch (do not penalize pinches with LiDAR fingertip deltas).
        if let tip = spots[Joint.indexTip], let near = spots[7] {
            obs.tipDepth = metres(depth,depthConf,mix(tip,near,0.3))
        }
        return true
    }

    /// Confidence-filtered median LiDAR distance around one spot (ignores low-confidence spikes).
    private static func metres(_ map:CVPixelBuffer,_ confMap:CVPixelBuffer?,_ at:V2) -> Float? {
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        let x = Int(at.x*Float(w)), y = Int(at.y*Float(h))
        guard x >= 1, y >= 1, x < w-1, y < h-1 else { return nil }
        let cBase = confMap.flatMap { CVPixelBufferGetWidth($0) == w && CVPixelBufferGetHeight($0) == h ? CVPixelBufferGetBaseAddress($0) : nil }
        let cRow = confMap.map { CVPixelBufferGetBytesPerRow($0) } ?? 0
        var samples:[Float] = []
        var fallback:[Float] = []
        for j in y-1...y+1 {
            let line = base.advanced(by:j*row).assumingMemoryBound(to:Float32.self)
            let cLine = cBase?.advanced(by:j*cRow).assumingMemoryBound(to:UInt8.self)
            for i in x-1...x+1 {
                let d = line[i]
                guard d.isFinite, d > 0.1, d < 1.25 else { continue }
                fallback.append(d)
                if cLine == nil || cLine![i] >= 1 { samples.append(d) }
            }
        }
        let chosen = (samples.isEmpty ? fallback : samples).sorted()
        return chosen.isEmpty ? nil : chosen[chosen.count/2]
    }
}
