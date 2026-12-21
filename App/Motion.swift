import Foundation
import simd
import CryptoKit

// Use one deadline for gesture continuity on the capture and display clocks.
let gestureTimeout = 0.145

// Sampling and drawing have independent clocks. A stale observation may fade
// visually, but cannot fire a command or keep an interaction alive indefinitely.
struct Grip {
    private(set) var closed = false
    private(set) var closing = false
    private var previous = -10.0, candidate = -10.0
    private var armed = false
    var threshold:Float = 0.36
    var lastGood:Double { previous }
    mutating func release(requireOpen:Bool = true) {
        candidate = -10
        armed = !requireOpen
        closed = false
        closing = false
    }
    mutating func sample(_ gap:Float?, at t:Double) -> Bool {
        if t-previous >= gestureTimeout { release(requireOpen:true) }
        guard let gap, gap.isFinite, gap >= 0, t > previous else { return false }
        previous = t
        if gap > threshold+0.17 { release(requireOpen:false); return false }
        guard armed && !closed else { return false }
        closing = gap < threshold+0.09
        guard gap < threshold else {
            if !closing { candidate = -10 }
            return false
        }
        // Two consecutive valid captures can be 125 ms apart under load.
        if t-candidate > 0.14 { candidate = t; return false }
        guard t-candidate >= 0.014 else { return false }
        closed = true
        closing = false
        armed = false
        return true
    }
}

// Closer fingers can occlude each other for one frame. Keep each landmark
// independently for a short interval, without using extrapolated joints for input.
struct HandMotion {
    var target = [Point2?](repeating:nil,count:21)
    var rendered = [Point2?](repeating:nil,count:21)
    var stamped = [Double](repeating:-10,count:21)
    var last = -10.0
    var alpha: Float = 0
    var resetID = 0
    private var wristOffset: Point2?
    mutating func ingest(_ observation:HandSample, at now:Double) {
        guard now > last, observation.joints.count == 21 else { return }
        let changed = now-last > 0.23 || (observation.joints[0].flatMap { p in
            target[0].map { simd_distance(p,$0) > 0.32 }
        } ?? false)
        if changed {
            let id = resetID+1
            self = HandMotion()
            resetID = id
        }
        for i in 0..<21 {
            guard let p = observation.joints[i], p.x.isFinite && p.y.isFinite else { continue }
            let old = target[i] ?? p
            let diff = simd_distance(old,p)
            let a = min(Float(1),0.29+diff*16)
            target[i] = old + (p-old)*a
            stamped[i] = now
        }
        if stamped[0] == now, stamped[5] == now, stamped[17] == now,
           let w = target[0], let index = target[5], let little = target[17] {
            wristOffset = w - (index+little)*0.5
        }
        last = now
    }
    mutating func tick(_ time:Double, _ dt:Float) {
        let age = time-last
        let fade = max(0,min(1,Float((0.275-age)/0.15)))
        alpha = min(fade,alpha + dt*20)
        guard alpha > 0 else { return }
        for i in 0..<21 {
            // Fade the last complete observation. Never revive a joint that
            // expired before the whole hand disappeared.
            guard let goal = target[i], stamped[i] == last || time-stamped[i] < gestureTimeout else {
                rendered[i] = nil
                continue
            }
            let old = rendered[i] ?? goal
            let follow = min(98,40+simd_distance(old,goal)*750)
            rendered[i] = old+(goal-old)*(1-exp(-follow*dt))
        }
        // Follow two observed knuckles briefly if the wrist leaves the frame.
        // This estimate is display-only. Pose and click decisions use measured data.
        if stamped[0] < last, last-stamped[0] < 0.45,
           stamped[5] == last, stamped[17] == last, let delta = wristOffset,
           let index = rendered[5], let little = rendered[17] {
            rendered[0] = (index+little)*0.5 + delta
        }
    }
    var tips:SIMD4<Float>? {
        guard alpha > 0, let a = rendered[4], let b = rendered[8] else { return nil }
        return SIMD4(a.x,a.y,b.x,b.y)
    }
}

struct GestureCoach {
    var step = 0, pinches = 0
    var message = "", until = -10.0
    var gaps = [Float]()
    var calibrated:Float?
    private var lastGap = -10.0
    mutating func observe(_ gap:Float?, at time:Double) {
        guard step == 1, time > lastGap else { return }
        if time-lastGap > 0.16 || (gap ?? 0) >= 0.50 { gaps.removeAll(keepingCapacity:true) }
        guard let gap, gap >= 0, gap < 0.43 else { return }
        lastGap = time
        gaps.append(gap)
        if gaps.count >= 8 {
            let median = gaps.sorted()[gaps.count/2]
            calibrated = min(0.45,max(0.29,median+0.14))
            step = 2
            message = "Calibrated  ·  Open fingers"
            until = time+0.9
        }
    }
    mutating func pose(_ sign:PoseSign, _ t:Double) {
        if sign == .palm && step == 0 { step = 1 }
        else if sign == .fist && step == 3 { step = 4 }
        else { return }
        message = sign == .palm ? "Palm OK" : "Fist OK"
        until = t+0.55
    }
    mutating func pinch(_ t:Double) {
        guard step == 2 || step == 4 else { return }
        pinches += 1
        if step == 2 { step = 3 }
        message = "Pinch OK  ·  \(pinches)"
        until = t+0.7
    }
    func instruction(_ now:Double) -> String {
        if now < until { return message }
        return ["1/4  ·  Hold open palm","2/4  ·  Hold pinch to calibrate","3/4  ·  Open, then pinch","4/4  ·  Hold a fist","Ready  ·  Tap to finish"][step]
    }
}

struct Performance {
    var frames = 0, last = 0.0, fps = 0, scans = 0, lastScans = 0
    var slow = 0, fast = 0, reduced = false
    mutating func tick(_ now:Double, _ count:Int) {
        if last == 0 { last = now }
        frames += 1
        let elapsed = now-last
        if elapsed >= 1 {
            fps = Int((Double(frames)/elapsed).rounded())
            scans = Int((Double(count-lastScans)/elapsed).rounded())
            slow = fps < 48 ? slow+1 : 0
            fast = fps > 56 ? fast+1 : 0
            if slow >= 2 { reduced = true }
            if fast >= 7 { reduced = false }
            lastScans = count
            frames = 0
            last = now
        }
    }
}

struct ScrollGesture {
    var anchor:Point2?
    var started = 0.0
    mutating func update(_ p:Point2?, _ now:Double) -> Int {
        guard let p else { anchor = nil; return 0 }
        guard let start = anchor, now-started < 0.46 else { anchor = p; started = now; return 0 }
        let delta = p-start
        if abs(delta.y)>0.12 && abs(delta.x)<0.085 && now-started > 0.06 {
            anchor = nil
            return delta.y > 0 ? 1 : -1
        }
        return 0
    }
}

func searchDestination(_ query:String,site:String) -> URL? {
    let value = query.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }
    if value.contains("://") || (!value.contains(" ") && value.contains(".")) {
        let raw = value.contains("://") ? value : "https://"+value
        guard let u = URLComponents(string:raw), u.scheme == "https", u.user == nil,
              u.password == nil, let host = u.host, !host.isEmpty else { return nil }
        if let id = youTubeVideoID(raw) { return URL(string:"https://m.youtube.com/watch?v="+id) }
        return u.url
    }
    let target:(String,String)
    switch site {
    case "youtube": target = ("https://m.youtube.com/results","search_query")
    case "anime": target = ("https://www.crunchyroll.com/search","q")
    default: target = ("https://duckduckgo.com/","q")
    }
    var u = URLComponents(string:target.0)
    u?.queryItems = [URLQueryItem(name:target.1,value:value)]
    return u?.url
}

// Finger dwell starts from scratch on reacquisition. A controller or
// intentional head aim does not depend on the hand detector.
func validAim(fingers:Bool, controller:Bool, age:Double, fist:Bool) -> Bool {
    !fingers || controller || (!fist && age >= 0 && age < gestureTimeout)
}

// Keep titles and paths out of playback preferences. Existing filename-only
// positions are ambiguous, so only read marks recorded for this exact URL.
func movieKey(_ url:URL) -> String {
    let key = SHA256.hash(data:Data(url.standardizedFileURL.absoluteString.utf8))
    return "resume6."+Data(key).base64EncodedString()
}

struct FrameGate {
    enum State { case waiting, live, expired }
    private var since: Double?
    private var consecutive = 0
    mutating func step(fresh:Bool, now:Double) -> State {
        if since == nil { since = now }
        consecutive = fresh ? min(2,consecutive+1) : 0
        if consecutive == 2 { since = nil; return .live }
        return now-(since ?? now) >= 4 ? .expired : .waiting
    }
}

struct HandOwner {
    private var anchor:Point2?
    private var side = 0
    private var last = -10.0
    private(set) var changed = false
    mutating func pick(_ hands:[HandSample], prefer:Int, locked:Bool, now:Double) -> Int? {
        changed = false
        guard !hands.isEmpty else { return nil }
        let keep = now-last < 0.30 && anchor != nil
        var best:Int?, cost = Float.infinity, runnerUp = Float.infinity
        for (i,h) in hands.enumerated() {
            guard h.joints.count == 21, let pos = h.palmRoot ?? h.joints[0] else { continue }
            let distance = simd_distance(pos,anchor ?? pos)
            let swap = side != 0 && h.side != 0 && h.side != side
            if locked && (!keep || swap || distance > 0.19) { continue }
            var rank:Float = keep ? distance : 0
            if keep && swap { rank += 0.26 }
            if !locked && prefer != 0 && h.side == prefer { rank -= 0.65 }
            if rank < cost { runnerUp = cost; cost = rank; best = i }
            else { runnerUp = min(runnerUp,rank) }
        }
        guard let i = best, !locked || runnerUp-cost > 0.035 else { return nil }
        let h = hands[i]
        let next = h.palmRoot ?? h.joints[0]
        changed = !keep || (h.side != 0 && side != 0 && side != h.side)
            || simd_distance(next ?? .zero,anchor ?? .zero) > 0.29
        if changed || h.side != 0 { side = h.side }
        anchor = next
        last = now
        return i
    }
}

// Bounded rolling samples, in milliseconds. Sorting only happens on exit.
struct Timings {
    private var values = [Int]()
    private var cursor = 0
    var count:Int { values.count }
    mutating func add(_ seconds:Double) {
        guard seconds.isFinite, (0...60).contains(seconds) else { return }
        let ms = Int((1000*seconds).rounded())
        if count < 240 { values.append(ms) }
        else { values[cursor] = ms }
        cursor = (cursor+1)%240
    }
    func percentile(_ p:Double) -> Int {
        guard count > 0 else { return 0 }
        return values.sorted()[max(0,Int(ceil(min(1,max(0,p))*Double(count)))-1)]
    }
    var summary:String {
        count == 0 ? "—" : "\(percentile(0.5)) / \(percentile(0.95)) / \(percentile(0.99)) ms  (\(count))"
    }
}
