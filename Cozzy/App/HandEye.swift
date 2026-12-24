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

/// Finds hands on its own queue. It works on one picture at a time and drops the rest,
/// so slow recognition can never hold up the screen.
final class HandEye: @unchecked Sendable {
    struct Result { let hands:[HandReading], head:Pose, time:Double }
    private struct Picture: @unchecked Sendable { let image:CVPixelBuffer, depth:CVPixelBuffer? }
    private let queue = DispatchQueue(label:"cozzy.hands",qos:.userInitiated)
    private let lock = NSLock()
    private let request = VNDetectHumanHandPoseRequest()
    private var busy = false, last = 0.0, lastFound = 0.0, run = 0
    private var ready:Result?
    private var failed = false
    private var isHot = false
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

    func offer(_ frame:ARFrame) {
        let t = frame.timestamp
        lock.lock()
        // Look less often when there is no hand or the phone is warm.
        let every = isHot ? 0.060 : (t-lastFound > 4 ? 0.060 : 0.030)
        guard t-last >= every else { lock.unlock(); return }
        guard !busy else { lock.unlock(); Report.shared.skip(); return }
        busy = true; last = t
        let id = run
        lock.unlock()
        let picture = Picture(image:frame.capturedImage,depth:frame.sceneDepth?.depthMap)
        let head = Pose(frame.camera.transform), k = calibration(frame.camera)
        queue.async { [self] in
            let began = CACurrentMediaTime()
            var hands:[HandReading] = [], problem:String?
            autoreleasepool {
                do {
                    try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([request])
                    hands = (request.results ?? []).compactMap { Self.read($0,k,picture.depth) }
                    round += 1
                    if let code, round%8 == 0 {
                        let look = VNDetectBarcodesRequest(); look.symbologies = [.qr]
                        try VNImageRequestHandler(cvPixelBuffer:picture.image,orientation:.up,options:[:]).perform([look])
                        if let text = look.results?.compactMap(\.payloadStringValue).first(where:{ $0.split(separator:"|").count == 3 }) {
                            DispatchQueue.main.async { code(text) }
                        }
                    }
                } catch { problem = error.localizedDescription }
            }
            let now = CACurrentMediaTime()
            Report.shared.scan(found:hands.count,took:now-began,age:now-t)
            lock.lock()
            busy = false
            if id == run {
                ready = Result(hands:hands,head:head,time:t)
                if !hands.isEmpty { lastFound = t }
            }
            let tell = problem != nil && !failed
            if tell { failed = true }
            lock.unlock()
            if tell { Report.shared.note("hand recognition problem: "+problem!) }
        }
    }

    private static let names:[VNHumanHandPoseObservation.JointName] = [
        .wrist,.thumbCMC,.thumbMP,.thumbIP,.thumbTip,.indexMCP,.indexPIP,.indexDIP,.indexTip,
        .middleMCP,.middlePIP,.middleDIP,.middleTip,.ringMCP,.ringPIP,.ringDIP,.ringTip,
        .littleMCP,.littlePIP,.littleDIP,.littleTip]

    private static func read(_ hand:VNHumanHandPoseObservation,_ k:SIMD4<Float>,_ depth:CVPixelBuffer?) -> HandReading? {
        guard let points = try? hand.recognizedPoints(.all) else { return nil }
        var spots:[V2?] = []
        let joints = names.map { name -> V2? in
            guard let p = points[name], p.confidence > 0.2 else { spots.append(nil); return nil }
            let u = Float(p.location.x), v = 1-Float(p.location.y)
            spots.append(V2(u,v))
            return V2((u-k.z)/k.x,(k.w-v)/k.y)
        }
        guard joints.compactMap({ $0 }).count >= 8 else { return nil }
        var reading = HandReading(joints:joints,depth:nil,tipDepth:nil)
        guard reading.size > 0.03 else { return nil }
        if let depth {
            CVPixelBufferLockBaseAddress(depth,.readOnly)
            defer { CVPixelBufferUnlockBaseAddress(depth,.readOnly) }
            let palm = [0,5,9,13,17].compactMap { spots[$0] }.compactMap { metres(depth,$0) }.sorted()
            if !palm.isEmpty { reading.depth = palm[palm.count/2] }
            // Read slightly behind the tip so the sample lands on the finger, not past it.
            if let tip = spots[Joint.indexTip], let near = spots[7] { reading.tipDepth = metres(depth,mix(tip,near,0.3)) }
        }
        return reading
    }
    /// Nearest believable distance around one spot.
    private static func metres(_ map:CVPixelBuffer,_ at:V2) -> Float? {
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        let x = Int(at.x*Float(w)), y = Int(at.y*Float(h))
        guard x >= 1, y >= 1, x < w-1, y < h-1 else { return nil }
        var best:Float = 2
        for j in y-1...y+1 {
            let line = base.advanced(by:j*row).assumingMemoryBound(to:Float32.self)
            for i in x-1...x+1 where line[i].isFinite && line[i] > 0.1 { best = min(best,line[i]) }
        }
        return best < 1.2 ? best : nil
    }
}
