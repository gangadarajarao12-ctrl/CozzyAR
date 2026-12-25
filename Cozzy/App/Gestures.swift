import Foundation

// Brand-new hand gesture engine built from scratch.
// Pure maths (Foundation only) so every state transition can be tested directly.

/// Hand side as reported by Vision (`chirality`), keeping left and right hands locked to their own slots.
enum HandSide: Int, Equatable { case unknown = 0, left = 1, right = 2 }

/// Sensitivity preset chosen in the live Hand Setup screen.
/// Tuned for real rear-camera back-of-hand pinches (Vision 2D tips rarely reach 0.15 when occluded).
enum PinchPreset: String, CaseIterable {
    case easy, balanced, strict
    var defaultClose: Float {
        switch self {
        case .easy: return 0.48
        case .balanced: return 0.38
        case .strict: return 0.28
        }
    }
    var releaseGap: Float {
        switch self {
        case .easy: return 0.12
        case .balanced: return 0.14
        case .strict: return 0.16
        }
    }
}

/// Tracking backend selection: Fusion (MediaPipe 3D first + Vision fallback), pure MediaPipe 3D, or pure Apple Vision.
enum TrackerMode: String, CaseIterable {
    case fusion
    case mediapipe3D
    case appleVision
    var label: String {
        switch self {
        case .fusion: return "Fusion"
        case .mediapipe3D: return "3D MP"
        case .appleVision: return "Vision"
        }
    }
}

/// Identifies which detector produced a given observation for live diagnostics and telemetry.
enum HandEngineTag: String, Equatable {
    case vision = "VIS"
    case mediapipe = "MP3D"
}

/// Pure-Swift sticky hysteresis arbiter for dual-engine hand tracking (Fusion / 3D MP / Vision).
/// Prevents frame-by-frame flickering and avoids running both detectors back-to-back on a 1-frame miss.
struct TrackerArbiter: Equatable {
    var mode: TrackerMode
    private(set) var mpMisses = 0
    private(set) var usingFallback = false
    private(set) var visProbeCount = 0

    init(mode: TrackerMode = .fusion) { self.mode = mode }

    mutating func setMode(_ next: TrackerMode) {
        mode = next
        mpMisses = 0
        usingFallback = false
        visProbeCount = 0
    }

    /// True if this frame should run MediaPipe 3D before considering Vision.
    var shouldTryMediaPipe: Bool {
        switch mode {
        case .appleVision: return false
        case .mediapipe3D: return true
        case .fusion: return !usingFallback || visProbeCount >= 6
        }
    }

    /// Returns true if the caller should immediately run Vision fallback for this frame.
    mutating func recordMediaPipe(handsFound: Bool) -> Bool {
        visProbeCount = 0
        guard mode == .fusion else { return false }
        if handsFound {
            mpMisses = 0
            usingFallback = false
            return false
        }
        mpMisses += 1
        if mpMisses >= 4 {
            usingFallback = true
            return true
        }
        return false
    }

    /// Records that MediaPipe could not run (missing model / init failure / error).
    mutating func recordMediaPipeUnavailable() -> Bool {
        visProbeCount = 0
        guard mode == .fusion else { return false }
        usingFallback = true
        return true
    }

    mutating func recordVisionFallbackFrame() {
        visProbeCount += 1
    }
}

/// Hand aiming style: Apple Vision Pro-style Look + Pinch (head gaze + casual hand pinch),
/// or Meta Quest-style Hand Ray (aim directly with your pointing hand).
enum AimMode: String, CaseIterable {
    case gazePinch
    case handRay
    var label: String { self == .gazePinch ? "Look + Pinch" : "Hand Ray" }
}
/// High-level state of one hand, exposed directly to the renderer and Hand Setup calibration screen.
enum GestureState: String, Equatable {
    case absent, hover, closing, pinched, twoFingerScroll, openPalm
}

/// Joint observation carrying both flat camera-normalized direction and Vision confidence (0...1).
struct JointSample: Equatable {
    var pos: V2
    var conf: Float
}

/// One recognized hand in one camera picture, with per-joint confidence, optional 3D world landmarks (meters), and chirality.
struct HandObservation {
    var samples: [JointSample?]   // 21 joints in Joint order
    var side: HandSide
    var depth: Float?             // metres from camera to palm (LiDAR filtered)
    var tipDepth: Float?          // metres from camera to index fingertip (LiDAR filtered)
    var thumbDepth: Float?        // retained for compat only; never used to penalize pinch
    var worldPoints: [V3?]?       // 21 true 3D metric coordinates in meters (MediaPipe worldLandmarks)
    var engine: HandEngineTag     // detector that produced this hand

    /// Compatibility helper for code/tests passing bare positions (default confidence 1.0).
    init(samples: [JointSample?], side: HandSide = .unknown, depth: Float? = nil, tipDepth: Float? = nil, thumbDepth: Float? = nil, worldPoints: [V3?]? = nil, engine: HandEngineTag = .vision) {
        self.samples = samples
        self.side = side
        self.depth = depth
        self.tipDepth = tipDepth
        self.thumbDepth = thumbDepth
        self.worldPoints = worldPoints
        self.engine = engine
    }

    init(joints: [V2?], side: HandSide = .unknown, depth: Float? = nil, tipDepth: Float? = nil, thumbDepth: Float? = nil, worldPoints: [V3?]? = nil, engine: HandEngineTag = .vision, conf: Float = 1.0) {
        self.samples = joints.map { $0.map { JointSample(pos: $0, conf: conf) } }
        self.side = side
        self.depth = depth
        self.tipDepth = tipDepth
        self.thumbDepth = thumbDepth
        self.worldPoints = worldPoints
        self.engine = engine
    }

    func world(_ i: Int) -> V3? {
        guard let wp = worldPoints, wp.indices.contains(i), let p = wp[i],
              p.x.isFinite, p.y.isFinite, p.z.isFinite else { return nil }
        return p
    }

    /// True 3D palm scale in meters when MediaPipe worldLandmarks are available.
    var palmScale3D: Float? {
        func span3(_ a: Int, _ b: Int) -> Float {
            guard let p = world(a), let q = world(b) else { return 0 }
            return len(p - q)
        }
        let s = max(
            span3(0, Joint.indexBase),
            span3(0, Joint.middleBase),
            span3(Joint.indexBase, Joint.littleBase) * 1.32,
            span3(Joint.indexBase, 6) * 2.25,
            span3(Joint.middleBase, 10) * 2.10
        )
        return s > 0.03 ? s : nil
    }

    /// Physical thumb-to-index tip distance in meters (only when true 3D worldLandmarks are available).
    var pinchMeters: Float? {
        guard let t = world(Joint.thumbTip), let idx = world(Joint.indexTip) else { return nil }
        let d = len(t - idx)
        return d.isFinite ? d : nil
    }

    func pos(_ i: Int, minConf: Float = 0.20) -> V2? {
        guard samples.indices.contains(i), let s = samples[i], s.conf >= minConf,
              s.pos.x.isFinite, s.pos.y.isFinite else { return nil }
        return s.pos
    }

    func conf(_ i: Int) -> Float {
        guard samples.indices.contains(i), let s = samples[i] else { return 0 }
        return max(0, min(1, s.conf))
    }

    /// Multi-reference palm scale resilient to hand roll, pitch and foreshortening.
    /// Combines palm spans AND proximal phalanx spans so tilting sideways never collapses scale to 0.
    var palmScale: Float {
        func span(_ a: Int, _ b: Int) -> Float {
            guard let p = pos(a, minConf: 0.28), let q = pos(b, minConf: 0.28) else { return 0 }
            return len(p - q)
        }
        return max(
            span(0, Joint.indexBase),
            span(0, Joint.middleBase),
            span(Joint.indexBase, Joint.littleBase) * 1.32,
            span(Joint.indexBase, 6) * 2.25,
            span(Joint.middleBase, 10) * 2.10
        )
    }

    /// Pure thumb-tip to index-tip distance normalized by rigid palm scale.
    /// Uses true 3D metric worldLandmarks (meters) when MediaPipe provides them, rejecting fake 2D overlaps across depth.
    /// Falls back cleanly to 2D Vision tips without DIP blending or noisy LiDAR fingertip depth.
    var pinchMetric: (value: Float, quality: Float)? {
        if let s3 = palmScale3D, let d3 = pinchMeters {
            let metric = d3 / s3
            guard metric.isFinite else { return nil }
            let rawQ = (conf(Joint.thumbTip) + conf(Joint.indexTip)) * 0.5
            let q = rawQ > 0 ? max(0.30, rawQ) : 0.90
            return (metric, q)
        }
        let s = palmScale
        guard s > 0.025 else { return nil }
        let tTip = pos(Joint.thumbTip, minConf: 0.20)
        let iTip = pos(Joint.indexTip, minConf: 0.20)
        guard let t = tTip, let idx = iTip else { return nil }
        let metric = len(t - idx) / s
        guard metric.isFinite else { return nil }
        // Use average confidence (not min) so one momentarily self-occluded fingertip doesn't kill the pinch.
        let q = (conf(Joint.thumbTip) + conf(Joint.indexTip)) * 0.5
        return (metric, q)
    }

    /// Normalized finger bend (0 = straight, 1 = tightly curled) for index(5), middle(9), ring(13), pinky(17).
    /// Prefers true 3D metric bone angles from MediaPipe worldLandmarks, with perspective-safe 2D fallback.
    func fingerCurl(_ base: Int) -> Float? {
        guard [5, 9, 13, 17].contains(base) else { return nil }
        if let mcp = world(base), let pip = world(base + 1), let dip = world(base + 2), let tip = world(base + 3) {
            let l1 = len(pip - mcp), l2 = len(dip - pip), l3 = len(tip - dip)
            guard l1 > 0.005, l2 > 0.004 else { return nil }
            let u1 = (pip - mcp) / l1, u2 = (dip - pip) / l2
            let d12 = max(-1, min(1, dot(u1, u2)))
            let bend1 = (1 - d12) * 0.5
            let bend2: Float = l3 > 0.004 ? (1 - max(-1, min(1, dot(u2, (tip - dip) / l3)))) * 0.5 : bend1
            let fold = max(0, min(1, 1 - len(tip - mcp) / max(0.015, l1 * 1.9)))
            return min(1, max(0, max(bend1 * 0.75 + max(bend1, bend2) * 0.25, fold * 0.85)))
        }
        guard let w = pos(Joint.wrist, minConf: 0.22),
              let mcp = pos(base, minConf: 0.22),
              let pip = pos(base + 1, minConf: 0.22),
              let tip = pos(base + 3, minConf: 0.22) else { return nil }
        let dipPos = pos(base + 2, minConf: 0.20) ?? mix(pip, tip, 0.5)
        let s = max(0.025, palmScale)
        let v1 = pip - mcp, v2 = dipPos - pip
        let l1 = len(v1), l2 = len(v2)
        guard l1 > 1e-4, l2 > 1e-4 else { return nil }
        let u1 = v1 / l1, u2 = v2 / l2
        let angleBend = (1 - max(-1, min(1, u1.x * u2.x + u1.y * u2.y))) * 0.5
        let wristRatio = len(tip - w) / max(1e-4, len(pip - w))
        let radialFold = max(0, min(1, (1.20 - wristRatio) / 0.30))
        let spanFold = max(0, min(1, (0.62 - len(tip - mcp) / s) / 0.35))
        return min(1, max(0, max(angleBend * 0.72 + radialFold * 0.28, (radialFold + spanFold) * 0.5)))
    }

    /// True ONLY for a genuine open hand (index, middle, and ring ALL straight, pinky straight or occluded, thumb clear).
    /// Prevents pinching/pointing poses (bent index + 3 open fingers) from triggering Open Palm or drawing palm rings.
    var isOpenPalm: Bool {
        let idxCurl = fingerCurl(Joint.indexBase)
        let midCurl = fingerCurl(Joint.middleBase)
        let ringCurl = fingerCurl(Joint.ringBase)
        let pinkyCurl = fingerCurl(Joint.littleBase)
        guard let ic = idxCurl, let mc = midCurl, let rc = ringCurl,
              ic < 0.34, mc < 0.34, rc < 0.34 else { return false }
        if let pc = pinkyCurl, pc > 0.40 { return false }
        if let pm = pinchMetric, pm.value < 0.64 { return false }

        if let w = world(Joint.wrist), let s3 = palmScale3D {
            if let tTip = world(Joint.thumbTip), let mBase = world(Joint.middleBase),
               len(tTip - mBase) < s3 * 0.52 { return false }
            var extended = 0
            for base in [5, 9, 13, 17] {
                guard let knuckle = world(base), let mid = world(base + 1), let tip = world(base + 3) else { continue }
                if len(tip - w) > len(mid - w) * 1.12 && len(tip - knuckle) > s3 * 0.45 { extended += 1 }
            }
            return extended >= 3
        }
        guard let w = pos(Joint.wrist, minConf: 0.25) else { return false }
        let s = palmScale
        guard s > 0.025 else { return false }
        if let tTip = pos(Joint.thumbTip, minConf: 0.25),
           let mBase = pos(Joint.middleBase, minConf: 0.25),
           len(tTip - mBase) < s * 0.52 { return false }
        var extended = 0
        for base in [5, 9, 13, 17] {
            guard let knuckle = pos(base, minConf: 0.25),
                  let mid = pos(base + 1, minConf: 0.25),
                  let tip = pos(base + 3, minConf: 0.25) else { continue }
            if len(tip - w) > len(mid - w) * 1.12 && len(tip - knuckle) > s * 0.45 {
                extended += 1
            }
        }
        return extended >= 3
    }

    /// Dedicated two-finger scroll pose (✌️): Index + Middle straight, Pinky curled & Ring clearly bent, not pinching.
    /// Zero overlap with Pinch Click or Open Palm.
    var isTwoFingerScrollPose: Bool {
        guard let ic = fingerCurl(Joint.indexBase),
              let mc = fingerCurl(Joint.middleBase),
              let rc = fingerCurl(Joint.ringBase),
              let pc = fingerCurl(Joint.littleBase) else { return false }
        if let pm = pinchMetric, pm.value < 0.46 { return false }
        return ic < 0.34 && mc < 0.34 && pc > 0.45 && rc > 0.36 && rc > mc + 0.14
    }

    /// Robust anchor anchored strictly to palm/wrist joints (never fingertips).
    func palmCenter(head: Pose) -> V3? {
        var sum = V2(0, 0), weight: Float = 0
        for i in [0, 5, 9, 13, 17] {
            guard let p = pos(i, minConf: 0.25) else { continue }
            let w = conf(i)
            sum += p * w
            weight += w
        }
        guard weight > 0.01 else { return nil }
        return unit(head.world(V3(sum.x / weight, sum.y / weight, -1)))
    }
}

/// Confidence-weighted 1€ smoother: rock-steady when pointing at small buttons, crisp during fast sweeps.
struct AdaptiveFilter {
    private(set) var value = V3(0, 0, -1)
    private(set) var velocity = V3(0, 0, 0)
    private(set) var time = -1.0
    var minCutoff: Float = 1.25
    var beta: Float = 11.0

    mutating func reset(to v: V3, at t: Double) {
        value = v; velocity = V3(0, 0, 0); time = t
    }

    mutating func add(_ v: V3, at t: Double, confidence: Float = 1.0) {
        let dt = Float(t - time)
        guard time >= 0, dt < 0.35, len(v - value) < 0.42 else {
            reset(to: v, at: t); return
        }
        guard dt > 0.0005 else { return }
        let c = max(0.15, min(1.0, confidence))
        func alpha(_ cut: Float) -> Float {
            let r = 2 * Float.pi * cut * dt
            return r / (r + 1)
        }
        velocity = mix(velocity, (v - value) / dt, alpha(3.2) * c)
        // Low-confidence observations smooth aggressively instead of snapping the cursor.
        let cutoff = (minCutoff + beta * len(velocity)) * (0.35 + 0.65 * c)
        value = mix(value, v, alpha(cutoff))
        time = t
    }

    func at(_ t: Double) -> V3 {
        let lead = Float(min(0.035, max(0, t - time))) * 0.45
        return value + velocity * lead
    }
}

/// Auto-calibrating pinch state machine with continuous progress (0...1), asymmetric smoothing,
/// Schmitt-trigger hysteresis, occlusion-freeze (never drops a closing/active pinch on a brief tip dip),
/// and a plain-English diagnostic reason for Hand Setup / Report.
struct PinchMachine {
    enum Event: Equatable { case none, began, ended, lost }
    var closeThreshold: Float
    var releaseGap: Float
    private(set) var closed = false
    private(set) var progress: Float = 0     // 0 = open, 0.25..0.99 = closing, 1 = pinched
    private(set) var smoothed: Float = 1.0
    private(set) var state: GestureState = .absent
    private(set) var lastRaw: Float?
    private(set) var lastConf: Float = 0
    private(set) var debugReason = "No hand"
    private var hits = 0
    private var rawCloseHits = 0
    private var rawOpenHits = 0
    private var lastValid = -10.0
    private var lastSeen = -10.0
    // Adaptive calibration bounds learned lightly from confident open hands.
    private(set) var openBaseline: Float = 0.90

    init(close: Float = 0.38, releaseGap: Float = 0.14) {
        self.closeThreshold = close
        self.releaseGap = releaseGap
    }

    var openThreshold: Float { max(closeThreshold + releaseGap, openBaseline * 0.54) }
    /// Closing zone starts above the trigger point to lock aim before thumb-index pull happens.
    var lockZone: Float { closeThreshold + 0.16 }
    var isLockingAim: Bool { closed || (progress >= 0.30 && smoothed <= lockZone) }

    mutating func step(_ metric: (value: Float, quality: Float)?, at t: Double) -> Event {
        guard let m = metric, m.value.isFinite else {
            lastRaw = nil
            lastConf = 0
            // Occlusion-freeze: if already pinching or actively closing, hold state briefly instead of dropping.
            if closed || state == .closing {
                debugReason = "Tip occluded (holding)"
            } else {
                hits = 0
                rawCloseHits = 0
                rawOpenHits = 0
                debugReason = "Tip missing"
            }
            return expire(at: t)
        }
        lastRaw = m.value
        lastConf = m.quality

        // Require stricter confidence only for a brand-new idle reading; freeze on brief dips at contact.
        let minQ: Float = (closed || state == .closing) ? 0.20 : 0.30
        guard m.quality >= minQ else {
            if closed || state == .closing {
                debugReason = String(format: "Low conf %.2f (holding)", m.quality)
            } else {
                hits = 0
                rawCloseHits = 0
                rawOpenHits = 0
                debugReason = String(format: "Low conf %.2f", m.quality)
            }
            return expire(at: t)
        }

        if t - lastValid > 0.20 {
            hits = 0
            rawCloseHits = 0
            rawOpenHits = 0
            smoothed = m.value
        } else {
            // Asymmetric smoothing: very snappy when closing (0.84) and crisp when opening (0.72).
            let w: Float = m.value < smoothed ? 0.84 : 0.72
            smoothed = smoothed + (m.value - smoothed) * w
        }
        lastValid = t
        lastSeen = t

        // Gently adapt open baseline upward when hand is wide open and confident.
        if !closed && m.quality > 0.55 && m.value > 0.62 && m.value < 1.40 {
            openBaseline = openBaseline + (min(1.20, m.value) - openBaseline) * 0.04
        }

        let startSpan = max(0.20, openBaseline - closeThreshold)
        progress = closed ? 1 : max(0, min(1, (openBaseline - smoothed) / startSpan))

        if closed {
            rawCloseHits = 0
            rawOpenHits = m.value > openThreshold ? rawOpenHits + 1 : 0
            if smoothed > openThreshold || rawOpenHits >= 2 {
                hits += 1
                // Clean wide opening releases on 1 frame; gentle opening confirms on 2 consecutive frames.
                if hits >= 2 || rawOpenHits >= 2 || smoothed > openThreshold + 0.14 {
                    closed = false; hits = 0; rawOpenHits = 0; state = .hover; progress = 0
                    debugReason = "Released"
                    return .ended
                }
            } else {
                hits = 0
            }
            state = .pinched
            debugReason = String(format: "PINCHED (%.2f)", smoothed)
            return .none
        } else {
            rawOpenHits = 0
            rawCloseHits = m.value <= closeThreshold ? rawCloseHits + 1 : 0
            if smoothed <= closeThreshold || rawCloseHits >= 2 {
                hits += 1
                // Two consistent samples stop single-frame blips while catching fast 0.90 -> 0.34 taps on frame 2.
                if hits >= 2 || rawCloseHits >= 2 {
                    closed = true; hits = 0; rawCloseHits = 0; state = .pinched; progress = 1
                    debugReason = String(format: "PINCHED (%.2f)", min(smoothed, m.value))
                    return .began
                }
                state = .closing
                debugReason = String(format: "Closing (%.2f)", m.value)
                return .none
            } else {
                hits = 0
            }
            state = progress >= 0.30 ? .closing : .hover
            debugReason = String(format: "Gap %.2f > %.2f", smoothed, closeThreshold)
            return .none
        }
    }

    mutating func expire(at t: Double) -> Event {
        if t - lastValid > 0.22 { hits = 0; rawCloseHits = 0; rawOpenHits = 0 }
        // Hold briefly through real-world self-occlusion (0.42s), then safely drop without clicking.
        guard t - lastSeen > 0.42 else { return .none }
        let wasClosed = closed
        closed = false; hits = 0; rawCloseHits = 0; rawOpenHits = 0; progress = 0; state = .absent; debugReason = "No hand"
        return wasClosed ? .lost : .none
    }

    /// Instant two-step calibration helper used by the live Hand Setup screen.
    static func calibratedThreshold(openSample: Float, closedSample: Float) -> Float {
        guard openSample.isFinite, closedSample.isFinite, openSample > closedSample + 0.08 else { return 0.38 }
        return min(0.56, max(0.24, closedSample + (openSample - closedSample) * 0.38))
    }
}

/// One continuously tracked hand with confidence-weighted smoothing, pre-pinch aim locking,
/// and separate presence (`alive`) vs pointing (`canPoint`) checks.
struct TrackedHand {
    // Snappier visual joints so fingertip beads hug the skin; aim ray stays steadier via rayFilter.
    private(set) var joints = Array(repeating: AdaptiveFilter(minCutoff: 2.4, beta: 22.0), count: 21)
    private(set) var ok = Array(repeating: -10.0, count: 21)
    private(set) var confs = Array(repeating: Float(0), count: 21)
    private(set) var side: HandSide = .unknown
    private(set) var seen = -10.0
    private(set) var palmScale: Float = 0.20
    private(set) var depth: Float?
    private(set) var tipDepth: Float?
    private(set) var tipTime = -10.0
    private(set) var openPalm = false
    private(set) var twoFingerScrolling = false
    private(set) var scrollProgress: Float = 0
    private(set) var indexCurl: Float = 0
    private(set) var engine: HandEngineTag = .vision
    private(set) var pinchMeters: Float?
    private(set) var pinch: PinchMachine
    private(set) var lockedAim: V3?
    private var rayFilter = AdaptiveFilter(minCutoff: 0.90, beta: 10.0)
    private var scrollFilter = AdaptiveFilter(minCutoff: 3.5, beta: 20.0)
    private var trail: [(Double, V3)] = []
    private var curlTrail: [(t: Double, idx: Float, mid: Float, ring: Float)] = []
    private var twoFingerSince: Double?
    private var twoFingerLostAt: Double = -10.0
    private var lastAirTapAt: Double = -10.0
    var pendingEvent: PinchMachine.Event = .none
    var pendingAirTap = false
    private(set) var airTapAim: V3?

    init(close: Float = 0.38, releaseGap: Float = 0.14) {
        pinch = PinchMachine(close: close, releaseGap: releaseGap)
    }
    mutating func setThresholds(close: Float, releaseGap: Float) {
        pinch.closeThreshold = close
        pinch.releaseGap = releaseGap
    }

    func alive(_ t: Double) -> Bool { t - seen < 0.36 }
    func canPoint(_ t: Double) -> Bool { alive(t) && t - ok[Joint.indexTip] < 0.22 && confs[Joint.indexTip] >= 0.28 }
    func fade(_ t: Double) -> Float { 1 - ramp(0.16, 0.36, Float(t - seen)) }
    var gestureState: GestureState {
        if seen < -1 { return .absent }
        if pinch.closed { return .pinched }
        if twoFingerScrolling { return .twoFingerScroll }
        if openPalm { return .openPalm }
        return pinch.state
    }

    var center: V3 {
        var sum = V3(0, 0, 0)
        for i in [0, 5, 9, 13, 17] where seen - ok[i] < 0.32 {
            sum += joints[i].value * max(0.2, confs[i])
        }
        return len(sum) > 1e-5 ? unit(sum) : V3(0, 0, -1)
    }

    mutating func ingest(_ obs: HandObservation, head: Pose, at t: Double) {
        guard t > seen else { return }
        if obs.side != .unknown { side = obs.side }
        var moved = V3(0, 0, 0), count: Float = 0
        for i in 0..<21 {
            guard let p = obs.pos(i, minConf: 0.20) else { continue }
            let c = obs.conf(i)
            let d = unit(head.world(V3(p.x, p.y, -1)))
            if t - ok[i] < 0.22 { moved += (d - joints[i].value) * c; count += c }
            joints[i].add(d, at: t, confidence: c)
            ok[i] = t
            confs[i] = c
        }
        // Carry briefly occluded fingers smoothly along with the palm motion.
        if count > 0.01 {
            let delta = moved / count
            for i in 0..<21 where obs.pos(i, minConf: 0.20) == nil && t - ok[i] < 0.32 {
                joints[i].add(unit(joints[i].value + delta), at: t, confidence: 0.45)
            }
        }
        if t - seen > 0.25 {
            curlTrail.removeAll()
            twoFingerSince = nil
            twoFingerScrolling = false
            scrollProgress = 0
        }
        seen = t
        let s = obs.palmScale
        if s > 0.025 { palmScale += (s - palmScale) * 0.30 }
        if let d = obs.depth { depth = depth.map { $0 + (d - $0) * 0.32 } ?? d }
        if let td = obs.tipDepth { tipDepth = td; tipTime = t }
        engine = obs.engine
        pinchMeters = obs.pinchMeters
        openPalm = obs.isOpenPalm

        // Update Two-Finger Scroll pose (✌️ Index + Middle up, Ring + Pinky curled).
        let isScrollPose = !pinch.closed && !openPalm && obs.isTwoFingerScrollPose
        if isScrollPose {
            twoFingerLostAt = t
            if twoFingerSince == nil { twoFingerSince = t }
            let held = Float(t - twoFingerSince!)
            scrollProgress = min(1, held / 0.10)
            if held >= 0.08 { twoFingerScrolling = true }
        } else if twoFingerScrolling && t - twoFingerLostAt < 0.14 && !pinch.closed && !openPalm {
            scrollProgress = 1
        } else {
            twoFingerSince = nil
            twoFingerScrolling = false
            scrollProgress = 0
        }
        if t - ok[Joint.indexBase] < 0.22 && t - ok[Joint.middleBase] < 0.22 {
            let knMid = unit((joints[Joint.indexBase].at(t) + joints[Joint.middleBase].at(t)) * 0.5)
            let tipMid = (t - ok[Joint.indexTip] < 0.22 && t - ok[Joint.middleBase + 3] < 0.22)
                ? unit((joints[Joint.indexTip].at(t) + joints[Joint.middleBase + 3].at(t)) * 0.5)
                : knMid
            scrollFilter.add(unit(mix(knMid, tipMid, 0.35)), at: t, confidence: 0.9)
        }

        let wasLocking = pinch.isLockingAim
        pendingEvent = pinch.step(obs.pinchMetric, at: t)

        // Update stabilized aim trail only when index tip is genuinely observed.
        if t - ok[Joint.indexTip] < 0.22 && confs[Joint.indexTip] >= 0.28 {
            let unsmoothed = rawPointer(t)
            rayFilter.add(unsmoothed, at: t, confidence: confs[Joint.indexTip])
            let aimNow = unit(rayFilter.value)
            trail.append((t, aimNow))
            if trail.count > 14 { trail.removeFirst() }
            // Pre-pinch aim lock: freeze target the instant fingers start closing.
            if pinch.isLockingAim && !wasLocking {
                lockedAim = trail.last(where: { $0.0 <= t - 0.06 })?.1 ?? aimNow
            } else if !pinch.isLockingAim {
                lockedAim = nil
            }
        } else if !pinch.isLockingAim {
            lockedAim = nil
        }

        // Air-Tap fallback: quick isolated downward index-finger flex when not pinching, scrolling, or holding Open Palm.
        if let ic = obs.fingerCurl(Joint.indexBase) {
            indexCurl = ic
            let mc = obs.fingerCurl(Joint.middleBase) ?? 0.5
            let rc = obs.fingerCurl(Joint.ringBase) ?? 0.5
            curlTrail.append((t, ic, mc, rc))
            curlTrail.removeAll { t - $0.t > 0.32 }
            let pinchNotClosing = !pinch.closed && pinch.progress < 0.45 && pendingEvent == .none
            if pinchNotClosing && !twoFingerScrolling && !isScrollPose && !openPalm && t - lastAirTapAt >= 0.42 {
                let goodConf = obs.engine == .mediapipe || (confs[Joint.indexBase] >= 0.40 && confs[Joint.indexTip] >= 0.40)
                if goodConf,
                   let openPt = curlTrail.filter({ $0.idx < 0.34 && t - $0.t <= 0.28 }).min(by: { $0.idx < $1.idx }),
                   ic >= 0.56, ic - openPt.idx >= 0.26,
                   abs(mc - openPt.mid) < 0.18, abs(rc - openPt.ring) < 0.18 {
                    pendingAirTap = true
                    lastAirTapAt = t
                    airTapAim = trail.last(where: { $0.0 <= openPt.t })?.1 ?? pointer(t)
                    curlTrail.removeAll()
                }
            }
        }
    }

    mutating func tick(_ t: Double) {
        if pendingEvent == .none { pendingEvent = pinch.expire(at: t) }
        if twoFingerScrolling && (!alive(t) || t - twoFingerLostAt > 0.16) {
            twoFingerScrolling = false; twoFingerSince = nil; scrollProgress = 0
        }
        if !pinch.isLockingAim { lockedAim = nil }
    }

    func scrollRay(_ t: Double) -> V3 {
        if scrollFilter.time >= 0, t - scrollFilter.time < 0.30 { return unit(scrollFilter.at(t)) }
        return pointer(t)
    }

    /// Stabilized pointing direction from the index fingertip alone so opening the thumb
    /// to release a pinch never pulls the cursor sideways into an accidental scroll.
    func rawPointer(_ t: Double) -> V3 {
        unit(joints[Joint.indexTip].at(t))
    }

    /// Public pointer used for cursor hover & drag. Returns the pre-pinch locked ray while closing!
    func pointer(_ t: Double) -> V3 {
        if !pinch.closed, let locked = lockedAim, pinch.progress >= 0.30 {
            return locked
        }
        if rayFilter.time >= 0, t - rayFilter.time < 0.25 {
            return unit(rayFilter.at(t))
        }
        return rawPointer(t)
    }

    /// Click origin captured before closing-finger pull shifted the tip.
    func clickAim(at t: Double) -> V3 {
        if let locked = lockedAim { return locked }
        return trail.last(where: { $0.0 <= t - 0.08 })?.1 ?? trail.first?.1 ?? pointer(t)
    }

    /// World-space direction halfway between thumb tip and index tip (for the live pinch ring).
    func pinchRingCenter(_ t: Double) -> V3? {
        guard canPoint(t), t - ok[Joint.thumbTip] < 0.24 else { return nil }
        return unit(mix(unit(joints[Joint.indexTip].at(t)), unit(joints[Joint.thumbTip].at(t)), 0.5))
    }
}

/// Manages both hands persistently using chirality first, palm-center proximity second,
/// so crossing left and right hands never swap identity.
struct HandGestureEngine {
    var slots: [TrackedHand]
    var closeThreshold: Float
    var releaseGap: Float

    init(closeThreshold: Float = 0.38, releaseGap: Float = 0.14) {
        self.closeThreshold = closeThreshold
        self.releaseGap = releaseGap
        slots = [
            TrackedHand(close: closeThreshold, releaseGap: releaseGap),
            TrackedHand(close: closeThreshold, releaseGap: releaseGap)
        ]
    }

    mutating func applySettings(close: Float, releaseGap: Float) {
        closeThreshold = close
        self.releaseGap = releaseGap
        for i in slots.indices {
            slots[i].setThresholds(close: close, releaseGap: releaseGap)
        }
    }

    mutating func ingest(_ observations: [HandObservation], head: Pose, at t: Double) {
        var freeSlots = [0, 1]
        var remaining: [(HandObservation, V3)] = []

        // Pass 1: Match by explicit Vision chirality when known and slot is alive with the same side.
        for obs in observations.prefix(2) {
            guard let center = obs.palmCenter(head: head) else { continue }
            if obs.side != .unknown,
               let idx = freeSlots.first(where: { slots[$0].alive(t) && slots[$0].side == obs.side }) {
                slots[idx].ingest(obs, head: head, at: t)
                freeSlots.removeAll { $0 == idx }
            } else {
                remaining.append((obs, center))
            }
        }

        // Pass 2: Match remaining observations to nearest alive slot without conflicting chirality.
        var unmatched: [HandObservation] = []
        for (obs, center) in remaining {
            let candidates = freeSlots.filter {
                slots[$0].alive(t) && (obs.side == .unknown || slots[$0].side == .unknown || slots[$0].side == obs.side)
            }
            if let idx = candidates.min(by: { len(slots[$0].center - center) < len(slots[$1].center - center) }),
               len(slots[idx].center - center) < 0.42 {
                slots[idx].ingest(obs, head: head, at: t)
                freeSlots.removeAll { $0 == idx }
            } else {
                unmatched.append(obs)
            }
        }

        // Pass 3: Assign brand-new hands to dead/empty slots.
        for obs in unmatched {
            guard let idx = freeSlots.first(where: { !slots[$0].alive(t) }) else { continue }
            slots[idx] = TrackedHand(close: closeThreshold, releaseGap: releaseGap)
            slots[idx].ingest(obs, head: head, at: t)
            freeSlots.removeAll { $0 == idx }
        }
    }
}

/// Magnetic button assist: gently pulls near-button hover noise toward the button center
/// so small targets feel effortless to pinch.
func snapToSpot(_ point: V2, spots: [Spot], margin: Float = 0.010) -> (spot: Int, point: V2)? {
    guard let idx = spots.indices.filter({ i in
        let s = spots[i]
        return abs(point.x - s.c.x) < s.h.x + margin && abs(point.y - s.c.y) < s.h.y + margin
    }).min(by: { len(spots[$0].c - point) < len(spots[$1].c - point) }) else { return nil }
    let s = spots[idx]
    let d = point - s.c
    let normDist = max(abs(d.x) / max(0.001, s.h.x), abs(d.y) / max(0.001, s.h.y))
    // Pull subtly inward near center without snapping outside edges abruptly.
    let pull: Float = 0.28 * (1 - ramp(0.25, 1.0, normDist))
    return (idx, mix(point, s.c, pull))
}
