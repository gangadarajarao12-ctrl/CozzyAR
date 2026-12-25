import CoreImage
import CoreVideo
import Foundation
import Metal

#if canImport(MediaPipeTasksVision)
import MediaPipeTasksVision

/// On-device Google MediaPipe Hand Landmarker 3D bridge.
/// Produces 21 normalized image landmarks + 21 true 3D metric world landmarks (meters)
/// for Vision Pro-grade back-of-hand and depth-aware pinch tracking.
final class MediaPipeHands: @unchecked Sendable {
    private var landmarker: HandLandmarker?
    private var initAttempted = false
    private var lastTimestampMs = 0
    private(set) var backendName = "off"

    private let ciContext: CIContext = {
        // Low-priority Metal context so downscaling never stalls the stereo headset frame.
        if let dev = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: dev, options: [.cacheIntermediates: false, .priorityRequestLow: true])
        }
        return CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    }()
    private var pool: CVPixelBufferPool?
    private var poolSize = (w: 0, h: 0)

    var isAvailable: Bool {
        ensureLoaded()
        return landmarker != nil
    }

    private func ensureLoaded() {
        guard !initAttempted else { return }
        initAttempted = true
        guard let modelPath = Bundle.main.path(forResource: "hand_landmarker", ofType: "task") else {
            backendName = "no-model"
            Report.shared.note("MediaPipe: hand_landmarker.task missing from bundle; using Vision")
            return
        }
        // Try Metal GPU delegate first; fall back cleanly to CPU if GPU init fails.
        for (delegate, name) in [(Delegate.GPU, "GPU"), (Delegate.CPU, "CPU")] {
            let options = HandLandmarkerOptions()
            options.baseOptions.modelAssetPath = modelPath
            options.baseOptions.delegate = delegate
            options.runningMode = .video
            options.numHands = 2
            options.minHandDetectionConfidence = 0.38
            options.minHandPresenceConfidence = 0.38
            options.minTrackingConfidence = 0.28
            do {
                landmarker = try HandLandmarker(options: options)
                backendName = name
                Report.shared.note("MediaPipe 3D ready (\(name))")
                return
            } catch {
                Report.shared.note("MediaPipe \(name) init failed: \(error.localizedDescription)")
            }
        }
        backendName = "failed"
    }

    /// Detects up to 2 hands from a YUV (ARKit) or BGRA (AVCapture) pixel buffer.
    /// Automatically converts YUV bi-planar frames to a compact aspect-matched BGRA buffer (~640px wide).
    func detect(
        pixelBuffer: CVPixelBuffer,
        calibration k: SIMD4<Float>,
        depth: CVPixelBuffer?,
        depthConf: CVPixelBuffer?,
        at time: Double,
        isMirrored: Bool = false
    ) -> [HandObservation]? {
        ensureLoaded()
        guard let landmarker else { return nil }
        guard let bgra = prepareBGRA(pixelBuffer) else { return nil }
        let ms = max(lastTimestampMs + 1, Int(time * 1000.0))
        lastTimestampMs = ms
        guard let mpImage = try? MPImage(pixelBuffer: bgra) else { return nil }
        let result: HandLandmarkerResult
        do {
            result = try landmarker.detect(videoFrame: mpImage, timestampInMilliseconds: ms)
        } catch {
            return nil
        }
        let count = result.landmarks.count
        guard count > 0 else { return [] }

        var observations: [HandObservation] = []
        observations.reserveCapacity(count)
        for idx in 0..<count {
            let lms = result.landmarks[idx]
            guard lms.count == 21 else { continue }
            var spots: [V2?] = []
            var samples: [JointSample?] = []
            spots.reserveCapacity(21)
            samples.reserveCapacity(21)
            for lm in lms {
                let u = lm.x, v = lm.y
                guard u.isFinite, v.isFinite else {
                    spots.append(nil)
                    samples.append(nil)
                    continue
                }
                let rawP = lm.presence?.floatValue ?? 0
                let rawV = lm.visibility?.floatValue ?? 0
                let rawConf = rawP > 0.01 ? rawP : (rawV > 0.01 ? rawV : 0.92)
                let conf = min(1.0, max(0.35, rawConf))
                spots.append(V2(u, v))
                let dir = V2((u - k.z) / k.x, (k.w - v) / k.y)
                samples.append(JointSample(pos: dir, conf: conf))
            }

            var worldPts: [V3?]? = nil
            if idx < result.worldLandmarks.count, result.worldLandmarks[idx].count == 21 {
                worldPts = result.worldLandmarks[idx].map { lm in
                    guard lm.x.isFinite, lm.y.isFinite, lm.z.isFinite else { return nil }
                    return V3(lm.x, lm.y, lm.z)
                }
            }

            var side: HandSide = .unknown
            if idx < result.handedness.count, let cat = result.handedness[idx].first,
               let name = cat.categoryName?.lowercased() {
                // MediaPipe reports handedness using mirrored selfie convention; invert for rear non-mirrored frames.
                if name == "left" { side = isMirrored ? .left : .right }
                else if name == "right" { side = isMirrored ? .right : .left }
            }

            var obs = HandObservation(
                samples: samples,
                side: side,
                depth: nil,
                tipDepth: nil,
                worldPoints: worldPts,
                engine: .mediapipe
            )
            if obs.palmScale <= 0.025 && obs.palmScale3D == nil { continue }
            if !HandEye.attachDepth(to: &obs, spots: spots, depth: depth, depthConf: depthConf) { continue }
            observations.append(obs)
        }
        return observations
    }

    private func prepareBGRA(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(src)
        let w = CVPixelBufferGetWidth(src)
        let h = CVPixelBufferGetHeight(src)
        guard w > 0, h > 0 else { return nil }
        // Fast path: already compact BGRA (e.g. from HandSetup preview camera).
        if format == kCVPixelFormatType_32BGRA && w <= 720 { return src }

        // Downscale uniformly to ~640px wide so normalized (0...1) UVs match identically with minimal bandwidth.
        let targetW = min(w, 640)
        let scale = CGFloat(targetW) / CGFloat(w)
        let targetH = max(2, Int((CGFloat(h) * scale).rounded()))
        guard let dst = dequeueBuffer(width: targetW, height: targetH) else { return nil }
        let ci = CIImage(cvPixelBuffer: src).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = CGRect(x: 0, y: 0, width: targetW, height: targetH)
        ciContext.render(ci, to: dst, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return dst
    }

    private func dequeueBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool == nil || poolSize.w != width || poolSize.h != height {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            var next: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &next)
            pool = next
            poolSize = (width, height)
        }
        guard let pool else { return nil }
        var buf: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buf) == kCVReturnSuccess else { return nil }
        return buf
    }
}
#else
/// Compile-time stub used for pure simulator builds (`x86_64`) where MediaPipe arm64 slices are unavailable.
final class MediaPipeHands: @unchecked Sendable {
    var isAvailable: Bool { false }
    var backendName: String { "sim-off" }
    func detect(
        pixelBuffer: CVPixelBuffer,
        calibration k: SIMD4<Float>,
        depth: CVPixelBuffer?,
        depthConf: CVPixelBuffer?,
        at time: Double,
        isMirrored: Bool = false
    ) -> [HandObservation]? { nil }
}
#endif
