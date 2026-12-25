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
    private(set) var lastEngine = "idle"
    var trackerMode:TrackerMode {
        get { lock.lock(); defer { lock.unlock() }; return mode }
        set { lock.lock(); mode = newValue; lock.unlock() }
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
    func detectBuffer(_ buf:CVPixelBuffer,calibration k:SIMD4<Float>,at t:Double) -> (hands:[HandObservation],engine:String) {
        let activeMode = trackerMode
        var used = "VIS"
        if activeMode != .appleVision,
           let mpHands = mediaPipe.detect(pixelBuffer:buf,calibration:k,depth:nil,depthConf:nil,at:t) {
            if !mpHands.isEmpty || activeMode == .mediapipe3D {
                used = "MP3D"
                lock.lock(); lastEngine = used; lock.unlock()
                return (mpHands,used)
            }
        }
        do {
            try VNImageRequestHandler(cvPixelBuffer:buf,orientation:.up,options:[:]).perform([request])
            let vis = (request.results ?? []).compactMap { Self.read($0,k,nil) }
            used = activeMode == .fusion ? "VIS(fb)" : "VIS"
            lock.lock(); lastEngine = used; lock.unlock()
            return (vis,used)
        } catch {
            return ([],"ERR")
        }
    }

    func offer(_ frame:ARFrame) {
        let t = frame.timestamp
        lock.lock()
        // Slightly faster scan cadence while hands are active; calm down when idle or warm.
        let every = isHot ? 0.055 : (t-lastFound > 3.5 ? 0.055 : 0.025)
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
                var needVision = activeMode == .appleVision
                if activeMode != .appleVision {
                    if let mpHands = mediaPipe.detect(pixelBuffer:picture.image,calibration:k,depth:picture.depth,depthConf:picture.depthConf,at:t) {
                        if !mpHands.isEmpty || activeMode == .mediapipe3D {
                            hands = mpHands
                            used = "MP3D"
                        } else {
                            needVision = true
                        }
                    } else {
                        needVision = true
                    }
                }
                if needVision {
                    do {
                        try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([request])
                        hands = (request.results ?? []).compactMap { Self.read($0,k,picture.depth,picture.depthConf) }
                        used = activeMode == .fusion ? "VIS(fb)" : "VIS"
                    } catch { problem = error.localizedDescription }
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
            Report.shared.scan(found:hands.count,took:now-began,age:now-t)
            lock.lock()
            busy = false
            lastEngine = used
            if id == run {
                ready = Result(hands:hands,head:head,time:t,engine:used)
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
