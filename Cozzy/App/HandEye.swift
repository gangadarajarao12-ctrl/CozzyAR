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
    private var arbiter = TrackerArbiter(mode:.fusion)
    private var engineLabel = "idle"
    private var engineMs = 0
    var trackerMode:TrackerMode {
        get { lock.lock(); defer { lock.unlock() }; return arbiter.mode }
        set { lock.lock(); arbiter.setMode(newValue); lock.unlock() }
    }
    var lastEngine:String {
        get { lock.lock(); defer { lock.unlock() }; return engineLabel }
    }
    var lastMs:Int {
        get { lock.lock(); defer { lock.unlock() }; return engineMs }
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

    /// Shared thread-safe detection pass used by both HandSetup preview and ARKit headset queue.
    private func detectLocked(_ buf:CVPixelBuffer,calibration k:SIMD4<Float>,depth:CVPixelBuffer?,depthConf:CVPixelBuffer?,at t:Double) -> (hands:[HandObservation],tag:String,error:String?) {
        lock.lock()
        let activeMode = arbiter.mode
        let tryMP = arbiter.shouldTryMediaPipe
        lock.unlock()

        if !tryMP {
            if activeMode == .fusion {
                lock.lock(); arbiter.recordVisionFallbackFrame(); lock.unlock()
            }
            let (vis, err) = runVision(buf,k:k,depth:depth,depthConf:depthConf)
            return (vis,activeMode == .fusion ? "VIS(fb)" : "VIS",err)
        }

        if let mpHands = mediaPipe.detect(pixelBuffer:buf,calibration:k,depth:depth,depthConf:depthConf,at:t) {
            lock.lock()
            let needFB = arbiter.recordMediaPipe(handsFound:!mpHands.isEmpty)
            lock.unlock()
            if !needFB {
                return (mpHands,"MP3D·\(mediaPipe.backendName.prefix(1))",nil)
            }
            let (vis, err) = runVision(buf,k:k,depth:depth,depthConf:depthConf)
            return (vis,"VIS(fb)",err)
        }

        lock.lock()
        let needFB = arbiter.recordMediaPipeUnavailable()
        lock.unlock()
        if !needFB {
            return ([],"MP3D·\(mediaPipe.backendName.prefix(1))",nil)
        }
        let (vis, err) = runVision(buf,k:k,depth:depth,depthConf:depthConf)
        return (vis,"VIS(fb)",err)
    }

    /// Synchronous dual-engine detection used by HandSetup preview camera (already off main thread).
    func detectBuffer(_ buf:CVPixelBuffer,calibration k:SIMD4<Float>,at t:Double) -> (hands:[HandObservation],engine:String) {
        let began = CACurrentMediaTime()
        let out = detectLocked(buf,calibration:k,depth:nil,depthConf:nil,at:t)
        let ms = Int(((CACurrentMediaTime()-began)*1000).rounded())
        let label = "\(out.tag) \(ms)ms"
        lock.lock(); engineLabel = label; engineMs = ms; lock.unlock()
        return (out.hands,label)
    }

    private func runVision(_ buf:CVPixelBuffer,k:SIMD4<Float>,depth:CVPixelBuffer?,depthConf:CVPixelBuffer?) -> ([HandObservation],String?) {
        do {
            try VNImageRequestHandler(cvPixelBuffer:buf,orientation:.up,options:[:]).perform([request])
            return ((request.results ?? []).compactMap { Self.read($0,k,depth,depthConf) },nil)
        } catch {
            return ([],error.localizedDescription)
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
        let id = run
        lock.unlock()
        let picture = Picture(image:frame.capturedImage,depth:frame.sceneDepth?.depthMap,depthConf:frame.sceneDepth?.confidenceMap)
        let head = Pose(frame.camera.transform), k = calibration(frame.camera)
        queue.async { [self] in
            let began = CACurrentMediaTime()
            var hands:[HandObservation] = [], problem:String?, used = "VIS"
            autoreleasepool {
                let out = detectLocked(picture.image,calibration:k,depth:picture.depth,depthConf:picture.depthConf,at:t)
                hands = out.hands; used = out.tag; problem = out.error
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
            engineLabel = label
            engineMs = ms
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
