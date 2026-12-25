import Foundation

// Brand-new hand gesture engine built from scratch.
// Pure maths (Foundation only) so every state transition can be tested directly.

/// Hand side as reported by Vision (`chirality`), keeping left and right hands locked to their own slots.
enum HandSide: Int, Equatable { case unknown = 0, left = 1, right = 2 }

/// Sensitivity preset chosen in the live Hand Setup screen.
enum PinchPreset: String, CaseIterable {
    case easy, balanced, strict
    var defaultClose: Float {
        switch self {
        case .easy: return 0.36
        case .balanced: return 0.28
        case .strict: return 0.22
        }
    }
    var releaseGap: Float {
        switch self {
        case .easy: return 0.14
        case .balanced: return 0.15
        case .strict: return 0.16
        }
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
    case absent, hover, closing, pinched, openPalm
}

/// Joint observation carrying both flat camera-normalized direction and Vision confidence (0...1).
struct JointSample: Equatable {
    var pos: V2
    var conf: Float
}

/// One recognized hand in one camera picture, with per-joint confidence and chirality.
struct HandObservation {
    var samples: [JointSample?]   // 21 joints in Joint order
    var side: HandSide
    var depth: Float?             // metres from camera to palm (LiDAR filtered)
    var tipDepth: Float?          // metres from camera to index fingertip (LiDAR filtered)
    var thumbDepth: Float?        // metres from camera to thumb fingertip (LiDAR filtered)

    /// Compatibility helper for code/tests passing bare positions (default confidence 1.0).
    init(samples: [JointSample?], side: HandSide = .unknown, depth: Float? = nil, tipDepth: Float? = nil, thumbDepth: Float? = nil) {
        self.samples = samples
        self.side = side
        self.depth = depth
        self.tipDepth = tipDepth
        self.thumbDepth = thumbDepth
    }

    init(joints: [V2?], side: HandSide = .unknown, depth: Float? = nil, tipDepth: Float? = nil, thumbDepth: Float? = nil, conf: Float = 1.0) {
        self.samples = joints.map { $0.map { JointSample(pos: $0, conf: conf) } }
        self.side = side
        self.depth = depth
        self.tipDepth = tipDepth
        self.thumbDepth = thumbDepth
    }

    func pos(_ i: Int, minConf: Float = 0.25) -> V2? {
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

    /// Weighted thumb-to-index proximity normalized by palm scale (smaller = tighter pinch).
    /// Blends tip-to-tip and tip-to-DIP distance to reject accidental 2D overlaps during hand roll.
    var pinchMetric: (value: Float, quality: Float)? {
        let s = palmScale
        guard s > 0.025,
              let tTip = pos(Joint.thumbTip, minConf: 0.30),
              let iTip = pos(Joint.indexTip, minConf: 0.30) else { return nil }
        let dTip = len(tTip - iTip) / s
        var metric = dTip
        var q = min(conf(Joint.thumbTip), conf(Joint.indexTip))
        if let iDip = pos(7, minConf: 0.30) {
            let dDip = len(tTip - iDip) / s
            // A real pinch approaches both the index tip and the distal joint behind it.
            metric = dTip * 0.72 + dDip * 0.28
            q = (q * 0.7 + conf(7) * 0.3)
        }
        // LiDAR 3D separation guard: if thumb & index sit at clearly different depths,
        // a 2D crossing is NOT a physical pinch.
        if let td = thumbDepth, let id = tipDepth, td.isFinite, id.isFinite {
            let dz = abs(td - id)
            if dz > 0.09 {
                metric += min(0.60, (dz - 0.09) * 3.5)
            }
        }
        guard metric.isFinite else { return nil }
        return (metric, q)
    }

    /// Tolerant open-palm detector: requires at least 3 of 4 fingers straight (missing/bent pinky won't break it)
    /// and thumb clearly separated from the index finger.
    var isOpenPalm: Bool {
        guard let w = pos(Joint.wrist, minConf: 0.28) else { return false }
        let s = palmScale
        guard s > 0.025 else { return false }
        if let pm = pinchMetric, pm.value < 0.56 { return false }
        // Require thumb clearly spread from the palm so relaxed hanging hands never trigger Dock.
        if let tTip = pos(Joint.thumbTip, minConf: 0.28),
           let mBase = pos(Joint.middleBase, minConf: 0.28),
           len(tTip - mBase) < s * 0.52 { return false }
        var extended = 0
        for base in [5, 9, 13, 17] {
            guard let knuckle = pos(base, minConf: 0.25),
                  let mid = pos(base + 1, minConf: 0.25),
                  let tip = pos(base + 3, minConf: 0.25) else { continue }
            if len(tip - w) > len(mid - w) * 1.14 && len(tip - knuckle) > s * 0.48 {
                extended += 1
            }
        }
        return extended >= 3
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

/// Auto-calibrating pinch state machine with continuous progress (0...1), hysteresis,
/// confidence weighting, and stale-sample expiry.
struct PinchMachine {
    enum Event: Equatable { case none, began, ended, lost }
    var closeThreshold: Float
    var releaseGap: Float
    private(set) var closed = false
    private(set) var progress: Float = 0     // 0 = open, 0.25..0.99 = closing, 1 = pinched
    private(set) var smoothed: Float = 1.0
    private(set) var state: GestureState = .absent
    private var hits = 0
    private var lastValid = -10.0
    private var lastSeen = -10.0
    // Adaptive calibration bounds learned lightly from confident samples.
    private(set) var openBaseline: Float = 0.85

    init(close: Float = 0.28, releaseGap: Float = 0.15) {
        self.closeThreshold = close
        self.releaseGap = releaseGap
    }

    var openThreshold: Float { max(closeThreshold + releaseGap, openBaseline * 0.52) }
    /// Closing zone starts slightly above the trigger point to lock aim before thumb-index pull happens.
    var lockZone: Float { closeThreshold + 0.14 }
    var isLockingAim: Bool { closed || (progress >= 0.30 && smoothed <= lockZone) }

    mutating func step(_ metric: (value: Float, quality: Float)?, at t: Double) -> Event {
        guard let m = metric, m.value.isFinite else {
            hits = 0
            return expire(at: t)
        }
        // Ignore very weak landmark guesses so jitter never starts or drops a pinch.
        guard m.quality >= 0.35 else {
            hits = 0
            return expire(at: t)
        }
        if t - lastValid > 0.18 {
            hits = 0
            smoothed = m.value
        } else {
            let w: Float = 0.32 + 0.42 * min(1, m.quality)
            smoothed = smoothed + (m.value - smoothed) * w
        }
        lastValid = t
        lastSeen = t

        // Gently adapt open baseline upward when hand is wide open and confident.
        if !closed && m.quality > 0.6 && m.value > 0.55 && m.value < 1.35 {
            openBaseline = openBaseline + (min(1.15, m.value) - openBaseline) * 0.04
        }

        let startSpan = max(0.18, openBaseline - closeThreshold)
        progress = closed ? 1 : max(0, min(1, (openBaseline - smoothed) / startSpan))

        if closed {
            if smoothed > openThreshold {
                hits += 1
                if hits >= 2 {
                    closed = false; hits = 0; state = .hover; progress = 0
                    return .ended
                }
            } else {
                hits = 0
            }
            state = .pinched
            return .none
        } else {
            if smoothed < closeThreshold {
                hits += 1
                // Require 2 consistent samples so one bad frame can never click.
                if hits >= 2 {
                    closed = true; hits = 0; state = .pinched; progress = 1
                    return .began
                }
            } else {
                hits = 0
            }
            state = progress >= 0.30 ? .closing : .hover
            return .none
        }
    }

    mutating func expire(at t: Double) -> Event {
        if t - lastValid > 0.18 { hits = 0 }
        guard t - lastSeen > 0.32 else { return .none }
        let wasClosed = closed
        closed = false; hits = 0; progress = 0; state = .absent
        return wasClosed ? .lost : .none
    }

    /// Instant two-step calibration helper used by the live Hand Setup screen.
    static func calibratedThreshold(openSample: Float, closedSample: Float) -> Float {
        guard openSample.isFinite, closedSample.isFinite, openSample > closedSample + 0.10 else { return 0.28 }
        return min(0.46, max(0.18, closedSample + (openSample - closedSample) * 0.34))
    }
}

/// One continuously tracked hand with confidence-weighted smoothing, pre-pinch aim locking,
/// and separate presence (`alive`) vs pointing (`canPoint`) checks.
struct TrackedHand {
    private(set) var joints = Array(repeating: AdaptiveFilter(), count: 21)
    private(set) var ok = Array(repeating: -10.0, count: 21)
    private(set) var confs = Array(repeating: Float(0), count: 21)
    private(set) var side: HandSide = .unknown
    private(set) var seen = -10.0
    private(set) var palmScale: Float = 0.20
    private(set) var depth: Float?
    private(set) var tipDepth: Float?
    private(set) var tipTime = -10.0
    private(set) var openPalm = false
    private(set) var pinch: PinchMachine
    private(set) var lockedAim: V3?
    private var rayFilter = AdaptiveFilter(minCutoff: 0.90, beta: 10.0)
    private var trail: [(Double, V3)] = []
    var pendingEvent: PinchMachine.Event = .none

    init(close: Float = 0.28, releaseGap: Float = 0.15) {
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
            guard let p = obs.pos(i, minConf: 0.25) else { continue }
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
            for i in 0..<21 where obs.pos(i, minConf: 0.25) == nil && t - ok[i] < 0.32 {
                joints[i].add(unit(joints[i].value + delta), at: t, confidence: 0.45)
            }
        }
        seen = t
        let s = obs.palmScale
        if s > 0.025 { palmScale += (s - palmScale) * 0.30 }
        if let d = obs.depth { depth = depth.map { $0 + (d - $0) * 0.32 } ?? d }
        if let td = obs.tipDepth { tipDepth = td; tipTime = t }
        openPalm = obs.isOpenPalm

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
    }

    mutating func tick(_ t: Double) {
        if pendingEvent == .none { pendingEvent = pinch.expire(at: t) }
        if !pinch.isLockingAim { lockedAim = nil }
    }

    /// Stabilized pointing direction: blends index tip with the knuckle base so wrist micro-jitter
    /// is damped out, without sacrificing fine aiming on small targets.
    func rawPointer(_ t: Double) -> V3 {
        let idx = unit(joints[Joint.indexTip].at(t))
        guard t - ok[Joint.indexBase] < 0.28, t - ok[Joint.thumbTip] < 0.28 else { return idx }
        if pinch.closed {
            return unit(mix(idx, unit(joints[Joint.thumbTip].at(t)), 0.45))
        }
        return idx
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

    init(closeThreshold: Float = 0.28, releaseGap: Float = 0.15) {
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
