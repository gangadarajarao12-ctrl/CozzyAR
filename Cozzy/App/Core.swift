import Foundation

// Everything here is plain maths with no Apple frameworks, so it can be tested anywhere.

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

func dot(_ a:V3,_ b:V3) -> Float { (a*b).sum() }
func len(_ a:V3) -> Float { dot(a,a).squareRoot() }
func len(_ a:V2) -> Float { (a*a).sum().squareRoot() }
func unit(_ a:V3) -> V3 { let l = len(a); return l > 1e-6 ? a/l : V3(0,0,-1) }
func cross(_ a:V3,_ b:V3) -> V3 {
    V3(a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x)
}
func mix<T:SIMD>(_ a:T,_ b:T,_ t:Float) -> T where T.Scalar == Float { a+(b-a)*t }
func ramp(_ a:Float,_ b:Float,_ x:Float) -> Float {
    let t = min(1,max(0,(x-a)/(b-a))); return t*t*(3-2*t)
}
func ease(_ rate:Float,_ dt:Float) -> Float { 1-exp(-rate*max(0,dt)) }

/// Position and axes. Matches ARKit: x right, y up, looking along -z.
struct Pose {
    var x = V3(1,0,0), y = V3(0,1,0), z = V3(0,0,1), p = V3(0,0,0)
    var forward: V3 { -z }
    func world(_ v:V3) -> V3 { x*v.x+y*v.y+z*v.z }
    func local(_ v:V3) -> V3 { V3(dot(v,x),dot(v,y),dot(v,z)) }
    /// Flat picture position of a world direction, or nil when it is behind the head.
    func project(_ direction:V3) -> V2? {
        let v = local(direction)
        return v.z < -0.05 ? V2(v.x,v.y)/(-v.z) : nil
    }
}

/// One euro filter: steady when still, quick when moving.
struct Steady {
    private(set) var value = V3(0,0,0), velocity = V3(0,0,0)
    private(set) var time = -1.0
    var slow:Float = 1.6, quick:Float = 9
    mutating func add(_ v:V3,_ t:Double) {
        let dt = Float(t-time)
        guard time >= 0, dt < 0.3, len(v-value) < 0.4 else { value = v; velocity = V3(0,0,0); time = t; return }
        guard dt > 0.0005 else { return }
        func blend(_ cut:Float) -> Float { let r = 2*Float.pi*cut*dt; return r/(r+1) }
        velocity = mix(velocity,(v-value)/dt,blend(3))
        value = mix(value,v,blend(slow+quick*len(velocity)))
        time = t
    }
    func at(_ t:Double) -> V3 { value+velocity*Float(min(0.05,max(0,t-time)))*0.6 }
}

// Joint order used everywhere: wrist, then four per finger from thumb to little, base to tip.
enum Joint { static let wrist = 0, thumbTip = 4, indexBase = 5, indexTip = 8, middleBase = 9, middleTip = 12, ringBase = 13, littleBase = 17 }

/// One hand as recognised in one camera picture.
struct HandReading {
    var joints:[V2?]          // flat picture positions, x right, y up
    var depth:Float?          // metres from the camera to the palm
    var tipDepth:Float?       // metres from the camera to the index fingertip
    /// Size of the palm in the picture. Uses two spans so a tilted hand still measures sensibly.
    var size:Float {
        func gap(_ a:Int,_ b:Int) -> Float { guard let p = joints[a], let q = joints[b] else { return 0 }; return len(p-q) }
        return max(gap(0,Joint.indexBase),gap(0,Joint.middleBase),gap(Joint.indexBase,Joint.littleBase)*1.35)
    }
    /// Thumb to index distance measured in palms.
    var pinch:Float? {
        guard size > 0.02, let a = joints[Joint.thumbTip], let b = joints[Joint.indexTip] else { return nil }
        return len(a-b)/size
    }
    /// All four fingers straight, thumb away.
    var open:Bool {
        guard let w = joints[0], (pinch ?? 0) > 0.6 else { return false }
        for base in [5,9,13,17] {
            guard let knuckle = joints[base], let middle = joints[base+1], let tip = joints[base+3] else { return false }
            if len(tip-w) < len(middle-w)*1.18 || len(tip-knuckle) < size*0.55 { return false }
        }
        return true
    }
}

struct Pinch {
    enum Change { case none, began, ended, lost }
    var shut:Float = 0.34
    private(set) var closed = false
    private var count = 0, seen = -10.0
    mutating func read(_ gap:Float?,_ t:Double) -> Change {
        guard let gap, gap.isFinite else { return expire(t) }
        seen = t
        if closed {
            count = gap > max(0.5,shut+0.13) ? count+1 : 0
            if count >= 2 || gap > 0.75 { closed = false; count = 0; return .ended }
        } else {
            count = gap < shut ? count+1 : 0
            if count >= 2 || gap < shut*0.6 { closed = true; count = 0; return .began }
        }
        return .none
    }
    /// A short gap in recognition keeps the pinch. A long one lets go without clicking.
    mutating func expire(_ t:Double) -> Change {
        guard closed, t-seen > 0.30 else { return .none }
        closed = false; count = 0
        return .lost
    }
}

/// A hand followed over time, kept as directions in the room so turning the head does not smear it.
struct HandTrack {
    private(set) var joints = Array(repeating:Steady(),count:21)
    private(set) var ok = Array(repeating:-10.0,count:21)
    private(set) var seen = -10.0
    private(set) var gap:Float = 1
    private(set) var size:Float = 0.2
    private(set) var depth:Float?
    private(set) var tip:Float?
    private(set) var tipTime = -10.0
    private(set) var open = false
    private(set) var pinch = Pinch()
    private var trail:[(Double,V3)] = []
    var change = Pinch.Change.none

    init(shut:Float = 0.34) { pinch.shut = shut }
    func alive(_ t:Double) -> Bool { t-seen < 0.35 }
    func fade(_ t:Double) -> Float { 1-ramp(0.15,0.35,Float(t-seen)) }

    static func middle(_ r:HandReading,_ head:Pose) -> V3? {
        let pts = r.joints.compactMap { $0 }
        guard !pts.isEmpty else { return nil }
        let m = pts.reduce(V2(0,0),+)/Float(pts.count)
        return unit(head.world(V3(m.x,m.y,-1)))
    }
    var center:V3 {
        var sum = V3(0,0,0)
        for i in 0..<21 where seen-ok[i] < 0.3 { sum += joints[i].value }
        return unit(sum)
    }

    mutating func add(_ r:HandReading,head:Pose,at t:Double) {
        guard t > seen else { return }
        var moved = V3(0,0,0), n:Float = 0
        for i in 0..<21 {
            guard let j = r.joints[i] else { continue }
            let d = unit(head.world(V3(j.x,j.y,-1)))
            if t-ok[i] < 0.2 { moved += d-joints[i].value; n += 1 }
            joints[i].add(d,t)
            ok[i] = t
        }
        // Fingers hidden for a moment travel along with the rest of the hand.
        if n > 0 {
            for i in 0..<21 where r.joints[i] == nil && t-ok[i] < 0.3 { joints[i].add(unit(joints[i].value+moved/n),t) }
        }
        seen = t
        size = r.size > 0.02 ? size+(r.size-size)*0.35 : size
        gap = r.pinch ?? gap
        if let d = r.depth { depth = depth.map { $0+(d-$0)*0.35 } ?? d }
        if let d = r.tipDepth { tip = d; tipTime = t }
        open = r.open
        trail.append((t,pointer(t)))
        if trail.count > 12 { trail.removeFirst() }
        change = pinch.read(r.pinch,t)
    }
    mutating func tick(_ t:Double) { if change == .none { change = pinch.expire(t) } }

    /// Between the fingertips while pinching, the index fingertip while pointing.
    func pointer(_ t:Double) -> V3 {
        let index = joints[Joint.indexTip].at(t), thumb = joints[Joint.thumbTip].at(t)
        guard t-ok[Joint.thumbTip] < 0.3 else { return unit(index) }
        return unit(mix(index,thumb,0.5*(1-ramp(0.45,0.95,gap))))
    }
    /// Where the hand was aiming just before the fingers started closing.
    func aim(before t:Double) -> V3 { trail.last(where:{ $0.0 <= t-0.10 })?.1 ?? trail.first?.1 ?? pointer(t) }
}

struct Panel {
    var pose = Pose()                          // z points at the viewer
    var half = V2(0.28,0.18)
    static let button = (center:V2(0,-0.088), half:V2(0.17,0.044))
    static let bar = (center:V2(0,-0.215), half:V2(0.075,0.009))
    func hit(_ from:V3,_ direction:V3) -> V2? {
        let slope = dot(direction,pose.z)
        guard slope < -0.05 else { return nil }
        let t = dot(pose.p-from,pose.z)/slope
        guard t > 0.05 else { return nil }
        let v = from+direction*t-pose.p
        return V2(dot(v,pose.x),dot(v,pose.y))
    }
    enum Part { case nothing, glass, bar, button }
    func part(_ p:V2) -> Part {
        func inside(_ c:V2,_ h:V2,_ extra:Float) -> Bool { abs(p.x-c.x) < h.x+extra && abs(p.y-c.y) < h.y+extra }
        if inside(Panel.button.center,Panel.button.half,0.016) { return .button }
        if inside(Panel.bar.center,Panel.bar.half,0.022) { return .bar }
        return inside(V2(0,0),half,0.012) ? .glass : .nothing
    }
    /// A window at `p` that faces the viewer. Upright normally, aligned with the head when lying down.
    static func facing(_ head:Pose,at p:V3) -> Pose {
        let z = unit(head.p-p)
        let gravity = V3(0,1,0)
        let flat = gravity-z*dot(gravity,z), own = head.y-z*dot(head.y,z)
        let up = unit(mix(own,flat,1-ramp(0.62,0.82,abs(z.y))))
        let x = unit(cross(up,z))
        return Pose(x:x,y:cross(z,x),z:z,p:p)
    }
}

/// The window and everything hands can do to it.
struct Stage {
    enum Event { case tap, placed, grabbed }
    var panel = Panel()
    private(set) var goal = Pose()
    var destination:Pose { goal }
    private(set) var following = true
    private(set) var hover:Float = 0, press:Float = 0, barGlow:Float = 0, held:Float = 0
    private(set) var cursor = V2(0,0), cursorOn:Float = 0
    private(set) var palm:Float = 0, palmHand = 0
    var dimmed = false
    private(set) var dim:Float = 0

    private var started = -1.0, last = -1.0, calm = 0.0, look = V3(0,0,-1)
    private var owner:Int?, target = Panel.Part.nothing, dragging = false
    private var shift = V3(0,0,0), origin = V3(0,0,0), grip = V2(0,0)
    private var reach:Float = 1, handReach:Float?
    private var palmSince:Double?, palmAt = V3(0,0,0), palmSpent = false
    private var armed = -10.0, touching = false, touchedAt = -10.0

    var busy:Bool { dragging || following }


    /// Small corrections from the room tracker.
    mutating func settle(_ p:V3) { if !busy { goal.p = p } }

    mutating func step(_ t:Double,head:Pose,steady:Bool,hands:inout [HandTrack]) -> [Event] {
        var events:[Event] = []
        let dt = Float(min(0.1,max(0,last < 0 ? 0 : t-last)))
        last = t
        if started == -1 { started = t; look = head.forward; panel.pose = Panel.facing(head,at:head.p+head.forward); goal = panel.pose }

        // The window stays in view until the head is still, then it belongs to the room.
        let turn = len(head.forward-look)/max(0.001,dt)
        look = head.forward
        if following {
            goal = Panel.facing(head,at:head.p+head.forward)
            calm = steady && turn < 0.30 ? calm+Double(dt) : 0
            if t-started > 4, calm > 0.7 { following = false; events.append(.placed) }
        }

        for i in hands.indices { hands[i].tick(t) }

        // Pinch.
        for i in hands.indices {
            let h = hands[i]
            let change = h.change
            hands[i].change = .none
            if change == .began, owner == nil, !following {
                let ray = h.aim(before:t)
                guard let p = panel.hit(head.p,ray) else { continue }
                target = panel.part(p)
                guard target != .nothing else { continue }
                owner = i; origin = ray; grip = p
                shift = ray-h.pointer(t)
                reach = len(panel.pose.p+panel.pose.x*p.x+panel.pose.y*p.y-head.p)
                handReach = h.depth
                dragging = target != .button
                if dragging { events.append(.grabbed) }
            } else if owner == i, change == .ended || change == .lost {
                if change == .ended, target == .button, !dragging { events.append(.tap) }
                if dragging { events.append(.placed) }
                owner = nil; target = .nothing; dragging = false
            }
        }
        if let i = owner {
            if !hands[i].alive(t) {
                if dragging { events.append(.placed) }
                owner = nil; target = .nothing; dragging = false
            } else {
                let ray = unit(hands[i].pointer(t)+shift)
                if !dragging, len(ray-origin) > 0.06 { dragging = true; events.append(.grabbed) }
                if dragging {
                    var pull:Float = 1
                    if let a = handReach, let b = hands[i].depth, a > 0.1 { pull = pow(b/a,1.5) }
                    let far = min(3.5,max(0.40,reach*pull))
                    let spot = head.p+ray*far
                    let q = Panel.facing(head,at:spot-panel.pose.x*grip.x-panel.pose.y*grip.y)
                    goal = q
                }
            }
        }

        // Pointing and touching.
        var over = Panel.Part.nothing, seen = false
        for i in hands.indices where hands[i].alive(t) && (owner == nil || owner == i) {
            let h = hands[i]
            let ray = owner == i ? unit(h.pointer(t)+shift) : h.pointer(t)
            guard let p = panel.hit(head.p,ray) else { continue }
            let part = panel.part(p)
            guard part != .nothing else { continue }
            if !seen { seen = true; over = part; cursor = cursorOn < 0.05 ? p : mix(cursor,p,ease(30,dt)) }
            if owner == nil, !following, !h.pinch.closed, let d = h.tip, t-h.tipTime < 0.12 {
                let tip = h.joints[Joint.indexTip].at(t)
                let z = -head.local(tip).z
                guard z > 0.2 else { continue }
                let spot = head.p+tip*(d/z)
                let gap = dot(spot-panel.pose.p,panel.pose.z)       // positive in front of the glass
                let q = V2(dot(spot-panel.pose.p,panel.pose.x),dot(spot-panel.pose.p,panel.pose.y))
                if gap > 0.030 { armed = gap < 0.20 ? t : armed; touching = false }
                else if gap < 0.008, gap > -0.10, !touching, t-armed < 0.5, t-touchedAt > 0.45, panel.part(q) == .button {
                    touching = true; touchedAt = t
                    events.append(.tap)
                }
            }
        }

        // Hold an open palm still for a second to bring the window here.
        palm = 0
        let candidate = owner == nil && !following ? hands.indices.first(where:{ hands[$0].alive(t) && hands[$0].open }) : nil
        if let i = candidate {
            let c = hands[i].center
            if palmSince == nil || len(c-palmAt) > 0.10 || palmHand != i { palmSince = t; palmAt = c; palmHand = i }
            if !palmSpent {
                palm = max(0,Float((t-palmSince!-0.35)/0.9))
                if palm >= 1 {
                    palmSpent = true; palm = 0
                    goal = Panel.facing(head,at:head.p+head.forward)
                    events.append(.placed)
                }
            }
        } else { palmSince = nil; palmSpent = false }

        if events.contains(.tap) { dimmed.toggle() }

        // Animation.
        let k = ease(dragging ? 22 : (following ? 5 : 9),dt)
        panel.pose = Stage.blend(panel.pose,goal,k)
        func go(_ v:inout Float,_ to:Float,_ rate:Float) { v += (to-v)*ease(rate,dt) }
        go(&hover,over == .button ? 1 : 0,14)
        go(&press,(owner != nil && target == .button && !dragging) || t-touchedAt < 0.14 ? 1 : 0,26)
        go(&barGlow,over == .bar || dragging ? 1 : 0,14)
        go(&held,dragging ? 1 : 0,12)
        go(&cursorOn,seen ? 1 : 0,16)
        go(&dim,dimmed ? 1 : 0,4)
        return events
    }

    static func blend(_ a:Pose,_ b:Pose,_ k:Float) -> Pose {
        let z = unit(mix(a.z,b.z,k)), y = mix(a.y,b.y,k)
        let x = unit(cross(y,z))
        return Pose(x:x,y:cross(z,x),z:z,p:mix(a.p,b.p,k))
    }
}

/// Keeps each recognised hand in the same slot from picture to picture.
struct Hands {
    var slots:[HandTrack]
    init(shut:Float = 0.34) { slots = [HandTrack(shut:shut),HandTrack(shut:shut)] }
    mutating func add(_ readings:[HandReading],head:Pose,at t:Double) {
        var free = [0,1]
        let known = readings.prefix(2).compactMap { r in HandTrack.middle(r,head).map { (r,$0) } }
        var rest:[(HandReading,V3)] = []
        for (r,c) in known {
            if let i = free.filter({ slots[$0].alive(t) }).min(by:{ len(slots[$0].center-c) < len(slots[$1].center-c) }),
               len(slots[i].center-c) < 0.4 {
                slots[i].add(r,head:head,at:t)
                free.removeAll { $0 == i }
            } else { rest.append((r,c)) }
        }
        for (r,_) in rest {
            guard let i = free.first(where:{ !slots[$0].alive(t) }) else { continue }
            let shut = slots[i].pinch.shut
            slots[i] = HandTrack(shut:shut)
            slots[i].add(r,head:head,at:t)
            free.removeAll { $0 == i }
        }
    }
}
