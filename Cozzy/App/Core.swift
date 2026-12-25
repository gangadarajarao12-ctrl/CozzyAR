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
        guard let gap, gap.isFinite else { count = 0; return expire(t) }
        if t-seen > 0.15 { count = 0 }
        seen = t
        if closed {
            count = gap > max(0.5,shut+0.13) ? count+1 : 0
            if count >= 2 { closed = false; count = 0; return .ended }
        } else {
            count = gap < shut ? count+1 : 0
            if count >= 2 { closed = true; count = 0; return .began }
        }
        return .none
    }
    /// A short gap in recognition keeps the pinch. A long one lets go without clicking.
    mutating func expire(_ t:Double) -> Change {
        if t-seen > 0.15 { count = 0 }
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
    func canPoint(_ t:Double) -> Bool { alive(t) && t-ok[Joint.indexTip] < 0.20 }
    func fade(_ t:Double) -> Float { 1-ramp(0.15,0.35,Float(t-seen)) }

    static func middle(_ r:HandReading,_ head:Pose) -> V3? {
        // Finger poses and occlusion must not move the identity anchor.
        let pts = [0,5,9,13,17].compactMap { r.joints[$0] }
        guard !pts.isEmpty else { return nil }
        let m = pts.reduce(V2(0,0),+)/Float(pts.count)
        return unit(head.world(V3(m.x,m.y,-1)))
    }
    var center:V3 {
        var sum = V3(0,0,0)
        for i in [0,5,9,13,17] where seen-ok[i] < 0.3 { sum += joints[i].value }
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
        if t-ok[Joint.indexTip] < 0.20 {
            trail.append((t,pointer(t)))
            if trail.count > 12 { trail.removeFirst() }
        }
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

extension Pose {
    /// A window at `p` that faces the viewer. Upright normally, aligned with the head when lying down.
    static func facing(_ head:Pose,at p:V3) -> Pose {
        let z = unit(head.p-p)
        let gravity = V3(0,1,0)
        let flat = gravity-z*dot(gravity,z), own = head.y-z*dot(head.y,z)
        let up = unit(mix(own,flat,1-ramp(0.62,0.82,abs(z.y))))
        let x = unit(cross(up,z))
        return Pose(x:x,y:cross(z,x),z:z,p:p)
    }
    static func blend(_ a:Pose,_ b:Pose,_ k:Float) -> Pose {
        let z = unit(mix(a.z,b.z,k)), y = mix(a.y,b.y,k)
        let x = unit(cross(y,z))
        return Pose(x:x,y:cross(z,x),z:z,p:mix(a.p,b.p,k))
    }
    func toward(_ yaw:Float,_ pitch:Float) -> V3 { world(V3(sin(yaw)*cos(pitch),sin(pitch),-cos(yaw)*cos(pitch))) }
    /// Unit quaternion (w, x, y, z) for the camera rotation, matching PC/stereo.py.
    var quaternion:(w:Float,x:Float,y:Float,z:Float) {
        let m00 = x.x, m01 = y.x, m02 = z.x
        let m10 = x.y, m11 = y.y, m12 = z.y
        let m20 = x.z, m21 = y.z, m22 = z.z
        let trace = m00+m11+m22
        let qw:Float, qx:Float, qy:Float, qz:Float
        if trace > 0 {
            let s = sqrt(trace+1)*2
            qw = 0.25*s; qx = (m21-m12)/s; qy = (m02-m20)/s; qz = (m10-m01)/s
        } else if m00 > m11 && m00 > m22 {
            let s = sqrt(max(0,1+m00-m11-m22))*2
            qw = (m21-m12)/s; qx = 0.25*s; qy = (m01+m10)/s; qz = (m02+m20)/s
        } else if m11 > m22 {
            let s = sqrt(max(0,1+m11-m00-m22))*2
            qw = (m02-m20)/s; qx = (m01+m10)/s; qy = 0.25*s; qz = (m12+m21)/s
        } else {
            let s = sqrt(max(0,1+m22-m00-m11))*2
            qw = (m10-m01)/s; qx = (m02+m20)/s; qy = (m12+m21)/s; qz = 0.25*s
        }
        let n = sqrt(qw*qw+qx*qx+qy*qy+qz*qz)
        guard n.isFinite, n > 1e-5 else { return (1,0,0,0) }
        return (qw/n,qx/n,qy/n,qz/n)
    }
    /// Packet accepted by PC/stereo.py (unit quaternion + position clamped to safe bounds).
    func vrPacket(origin:V3 = V3(0,0,0)) -> String {
        let q = quaternion
        func clamp(_ v:Float) -> Float { v.isFinite ? min(2.5,max(-2.5,v)) : 0 }
        let d = p-origin
        return String(format:"pose:%.5f,%.5f,%.5f,%.5f,%.4f,%.4f,%.4f",q.w,q.x,q.y,q.z,clamp(d.x),clamp(d.y),clamp(d.z))
    }
}

/// Cycles room ambiance between clear passthrough, cozy twilight and dark cinema.
func nextMood(_ current:Float) -> Float {
    if current < 0.25 { return 0.55 }
    if current < 0.72 { return 0.88 }
    return 0
}

/// A button, in metres from the middle of its window.
struct Spot { var id:String, c:V2, h:V2 }
struct Area { var c:V2, h:V2 }
enum Kind { case launcher, web, keyboard, memory, bubbles, pc }

struct Win {
    enum Part: Equatable { case nothing, glass, bar, view, spot(Int) }
    let id:Int, kind:Kind
    var half:V2, spots:[Spot], view:Area?
    var pose = Pose(), goal = Pose()
    var size:Float = 1, sizeGoal:Float = 1
    var shown = true, alpha:Float = 0
    var hover:Float = 0, press:Float = 0, bar:Float = 0, held:Float = 0, lit = 0
    var cursor = V2(0,0), cursorOn:Float = 0
    var cinema:(pose:Pose,size:Float)?
    var barAt:V2 { V2(0,-half.y-0.032) }
    static let barHalf = V2(0.075,0.008)

    func hit(_ from:V3,_ direction:V3) -> (p:V2,t:Float)? {
        let slope = dot(direction,pose.z)
        guard slope < -0.05 else { return nil }
        let t = dot(pose.p-from,pose.z)/slope
        guard t > 0.05 else { return nil }
        let v = from+direction*t-pose.p
        return (V2(dot(v,pose.x),dot(v,pose.y))/size,t)
    }
    func part(_ p:V2) -> Part {
        func inside(_ c:V2,_ h:V2,_ extra:Float) -> Bool { abs(p.x-c.x) < h.x+extra && abs(p.y-c.y) < h.y+extra }
        let near = spots.indices.filter { inside(spots[$0].c,spots[$0].h,0.008) }.min { len(spots[$0].c-p) < len(spots[$1].c-p) }
        if let near { return .spot(near) }
        if let view, inside(view.c,view.h,0) { return .view }
        if inside(barAt,Win.barHalf,0.022) { return .bar }
        return inside(V2(0,0),half,0.010) ? .glass : .nothing
    }
    /// 0...1 across the content, from its top left corner.
    func inView(_ p:V2) -> V2 {
        guard let view else { return V2(0,0) }
        let q = (p-view.c)/view.h*0.5
        return V2(min(1,max(0,q.x+0.5)),min(1,max(0,0.5-q.y)))
    }
}

/// Every window and everything hands can do to them.
struct Desk {
    enum Event: Equatable {
        case tap(Int,String), click(Int,V2), dragBegan(Int,V2), drag(Int,V2,V2), dragEnded(Int,V2)
        case placed(Int), grabbed(Int), air(V3), palm
    }
    private struct Grab {
        enum Mode { case waiting, moving, scrolling }
        let hand:Int, id:Int, part:Win.Part
        var origin:V3, shift:V3, grip:V2, reach:Float, handReach:Float?
        var mode = Mode.waiting, last:V2, sent = -10.0
    }
    static let limit = 8, dockID = 0
    private(set) var wins:[Win]
    private(set) var following = true
    private(set) var palm:Float = 0, palmHand = 0
    private(set) var dim:Float = 0
    var dimGoal:Float = 0

    private var next = 1, started = -1.0, last = -1.0, calm = 0.0, look = V3(0,0,-1)
    private var grab:Grab?, resize:(hand:Int,spread:Float,size:Float)?
    private var palmSince:Double?, palmAt = V3(0,0,0), palmSpent = false
    private var armed = -10.0, touching = false, touchedAt = -10.0, touched = -1

    init(dock:Win) { wins = [dock] }
    func index(_ id:Int) -> Int? { wins.firstIndex { $0.id == id } }
    subscript(id:Int) -> Win? { index(id).map { wins[$0] } }
    mutating func change(_ id:Int,_ f:(inout Win)->Void) { if let i = index(id) { f(&wins[i]) } }
    var apps:[Win] { wins.filter { $0.shown && $0.kind != .launcher && $0.kind != .keyboard } }

    static let places:[(Float,Float)] = [(0,0),(-0.62,0),(0.62,0),(0,0.52),(-0.62,0.52),(0.62,0.52),(-1.24,0),(1.24,0)]
    /// Opens in the first free place around the viewer.
    mutating func open(_ kind:Kind,half:V2,spots:[Spot],view:Area? = nil,head:Pose) -> Int? {
        guard apps.count < Desk.limit else { return nil }
        var w = Win(id:next,kind:kind,half:half,spots:spots,view:view)
        let used = apps.map { unit($0.goal.p-head.p) }
        let d = Desk.places.map { head.toward($0.0,$0.1) }.first { d in used.allSatisfy { len($0-d) > 0.5 } } ?? head.forward
        w.goal = Pose.facing(head,at:head.p+d*1.1)
        w.pose = w.goal; w.pose.p += w.pose.z*(-0.12)
        next += 1
        wins.append(w)
        return w.id
    }
    /// The keyboard sits cleanly below the window it types into, a little closer.
    mutating func openKeyboard(under id:Int,half:V2,spots:[Spot],head:Pose) -> Int {
        for i in wins.indices where wins[i].kind == .keyboard { wins[i].shown = false }
        var w = Win(id:next,kind:.keyboard,half:half,spots:spots,view:nil)
        let target = self[id]
        let t = target?.goal ?? Pose.facing(head,at:head.p+head.forward)
        let pos:V3
        if target?.cinema != nil {
            // Keep the keyboard within readable reach in front of a giant cinema screen.
            pos = head.p+unit(unit(t.p-head.p)-t.y*0.42)*0.86
        } else {
            let drop = (target.map { $0.half.y*$0.size } ?? 0.25) + half.y + 0.045
            pos = t.p-t.y*drop+t.z*0.14
        }
        w.goal = Pose.facing(head,at:pos)
        w.pose = w.goal
        next += 1
        wins.append(w)
        return w.id
    }
    mutating func close(_ id:Int) {
        guard id != Desk.dockID else { return }
        change(id) { $0.shown = false }
        if grab?.id == id { grab = nil; resize = nil }
    }
    mutating func showDock(_ on:Bool,head:Pose) {
        change(Desk.dockID) {
            $0.shown = on
            if on { $0.goal = Pose.facing(head,at:head.p+head.forward*0.85); if $0.alpha < 0.1 { $0.pose = $0.goal } }
        }
    }
    /// Lines everything up in front of the viewer, for lying down or changing seats.
    mutating func bringAll(head:Pose) -> [Int] {
        var ids:[Int] = [], n = 0
        let leavingCinema = wins.contains { $0.shown && $0.cinema != nil }
        for i in wins.indices where wins[i].shown && wins[i].kind != .launcher {
            if wins[i].kind == .keyboard { wins[i].shown = false; continue }
            let p = Desk.places[min(n,Desk.places.count-1)]; n += 1
            if let c = wins[i].cinema { wins[i].sizeGoal = c.size; wins[i].cinema = nil }
            wins[i].goal = Pose.facing(head,at:head.p+head.toward(p.0,p.1)*1.1)
            ids.append(wins[i].id)
        }
        if leavingCinema { dimGoal = 0 }
        return ids
    }
    /// A big screen further away, with the room darkened. Again returns it to where it was.
    mutating func cinema(_ id:Int,head:Pose) {
        change(id) { w in
            if let c = w.cinema { w.goal = c.pose; w.sizeGoal = c.size; w.cinema = nil }
            else {
                w.cinema = (w.goal,w.sizeGoal)
                w.goal = Pose.facing(head,at:head.p+unit(w.goal.p-head.p)*2.4)
                w.sizeGoal = 3.0
            }
        }
        dimGoal = wins.contains { $0.shown && $0.cinema != nil } ? 1 : 0
    }
    /// Small corrections from the room tracker.
    mutating func settle(_ id:Int,_ p:V3) {
        guard grab?.id != id, !(id == Desk.dockID && following) else { return }
        change(id) { $0.goal.p = p }
    }
    private func best(_ from:V3,_ ray:V3) -> (Int,V2,Win.Part)? {
        var found:(Int,V2,Win.Part)?, near = Float.infinity
        for (i,w) in wins.enumerated() where w.shown && w.alpha > 0.4 {
            guard let h = w.hit(from,ray), h.t < near else { continue }
            let part = w.part(h.p)
            if part != .nothing { found = (i,h.p,part); near = h.t }
        }
        return found
    }
    private mutating func release(_ click:Bool,_ events:inout [Event]) {
        guard let g = grab else { return }
        grab = nil; resize = nil
        guard let w = self[g.id] else { return }
        switch g.mode {
        case .moving: events.append(.placed(g.id))
        case .scrolling: events.append(.dragEnded(g.id,w.inView(g.last)))
        case .waiting:
            guard click else { return }
            if case .spot(let i) = g.part, i < w.spots.count { events.append(.tap(g.id,w.spots[i].id)) }
            if g.part == .view { events.append(.click(g.id,w.inView(g.grip))) }
        }
    }

    mutating func step(_ t:Double,head:Pose,steady:Bool,hands:inout [HandTrack]) -> [Event] {
        var events:[Event] = []
        let dt = Float(min(0.1,max(0,last < 0 ? 0 : t-last)))
        last = t
        if started < 0 { started = t; look = head.forward; showDock(true,head:head) }

        // The first screen stays in view until the head is still, then it belongs to the room.
        let turn = len(head.forward-look)/max(0.001,dt)
        look = head.forward
        if following {
            wins[0].goal = Pose.facing(head,at:head.p+head.forward*0.95)
            calm = steady && turn < 0.30 ? calm+Double(dt) : 0
            if t-started > 4, calm > 0.7 { following = false; events.append(.placed(Desk.dockID)) }
        }

        for i in hands.indices { hands[i].tick(t) }
        for i in hands.indices {
            let h = hands[i], change = h.change
            hands[i].change = .none
            if change == .began {
                guard h.canPoint(t) else { continue }
                let ray = h.aim(before:t)
                if let g = grab {
                    // A second hand on the same window resizes it.
                    if g.hand != i, let (k,_,_) = best(head.p,ray), wins[k].id == g.id, wins[k].kind != .launcher {
                        resize = (i,max(0.05,len(h.pointer(t)-hands[g.hand].pointer(t))),wins[k].sizeGoal)
                        if g.mode == .scrolling { events.append(.dragEnded(g.id,wins[k].inView(g.last))) }
                        grab?.mode = .moving
                    }
                } else if let (k,p,part) = best(head.p,ray), !following || !wins[0].shown || wins[k].kind == .launcher {
                    let w = wins[k]
                    let spot = w.pose.p+(w.pose.x*p.x+w.pose.y*p.y)*w.size
                    var g = Grab(hand:i,id:w.id,part:part,origin:ray,shift:ray-h.pointer(t),grip:p,reach:len(spot-head.p),handReach:h.depth,last:p)
                    if (part == .bar || part == .glass), !following { g.mode = .moving; events.append(.grabbed(w.id)) }
                    grab = g
                } else if !following { events.append(.air(ray)) }
            } else if change == .ended || change == .lost {
                if resize?.hand == i { resize = nil }
                else if grab?.hand == i { release(change == .ended,&events) }
            }
        }
        if var g = grab {
            if !hands[g.hand].alive(t) || index(g.id) == nil { release(false,&events) }
            else if let i = index(g.id) {
                let ray = unit(hands[g.hand].pointer(t)+g.shift)
                if let r = resize {
                    if hands[r.hand].alive(t) {
                        wins[i].sizeGoal = min(3.2,max(0.55,r.size*len(hands[r.hand].pointer(t)-hands[g.hand].pointer(t))/r.spread))
                        wins[i].cinema = nil
                    } else { resize = nil }
                } else {
                    let moved = len(ray-g.origin)
                    if g.mode == .waiting, moved > (g.part == .view ? 0.040 : 0.055) {
                        if g.part == .view { g.mode = .scrolling; events.append(.dragBegan(g.id,wins[i].inView(g.grip))) }
                        else if wins[i].kind != .keyboard { g.mode = .moving; events.append(.grabbed(g.id)) }
                    }
                    if g.mode == .moving {
                        var pull:Float = 1
                        if let a = g.handReach, let b = hands[g.hand].depth, a > 0.1 { pull = pow(b/a,1.5) }
                        let spot = head.p+ray*min(3.5,max(0.40,g.reach*pull)), w = wins[i]
                        wins[i].goal = Pose.facing(head,at:spot-(w.pose.x*g.grip.x+w.pose.y*g.grip.y)*w.size)
                    } else if g.mode == .scrolling, t-g.sent > 0.032, let h = wins[i].hit(head.p,ray) {
                        events.append(.drag(g.id,wins[i].inView(h.p),wins[i].view.map { (h.p-g.last)/$0.h*0.5 } ?? V2(0,0)))
                        g.last = h.p; g.sent = t
                    }
                }
                grab = g
            }
        }

        // Pointing and touching.
        var over = -1, overBar = false, overSpot = -1
        for i in hands.indices where hands[i].canPoint(t) && (grab == nil || grab?.hand == i) {
            let h = hands[i]
            let ray = grab?.hand == i ? unit(h.pointer(t)+(grab?.shift ?? V3(0,0,0))) : h.pointer(t)
            guard let (k,p,part) = best(head.p,ray), grab == nil || wins[k].id == grab?.id else { continue }
            if over < 0 {
                over = k; overBar = part == .bar
                if case .spot(let s) = part { overSpot = s }
                wins[k].cursor = wins[k].cursorOn < 0.05 ? p : mix(wins[k].cursor,p,ease(34,dt))
            }
            if grab == nil, !following, !h.pinch.closed, let d = h.tip, t-h.tipTime < 0.22 {
                let tip = h.joints[Joint.indexTip].at(t), z = -head.local(tip).z
                guard z > 0.2 else { continue }
                let v = head.p+tip*(d/z)-wins[k].pose.p
                let gap = dot(v,wins[k].pose.z)        // positive in front of the glass
                let q = V2(dot(v,wins[k].pose.x),dot(v,wins[k].pose.y))/wins[k].size
                if gap > 0.030 { armed = gap < 0.20 ? t : armed; touching = false }
                else if gap < 0.008, gap > -0.10, !touching, t-armed < 0.5, t-touchedAt > 0.30 {
                    touching = true
                    switch wins[k].part(q) {
                    case .spot(let s): events.append(.tap(wins[k].id,wins[k].spots[s].id)); touchedAt = t; touched = wins[k].id
                    case .view: events.append(.click(wins[k].id,wins[k].inView(q))); touchedAt = t
                    default: break
                    }
                }
            }
        }

        // Hold an open palm still for a second to show or hide the apps.
        palm = 0
        let candidate = grab == nil && !following ? hands.indices.first(where:{ hands[$0].alive(t) && hands[$0].open }) : nil
        if let i = candidate {
            let c = hands[i].center
            if palmSince == nil || len(c-palmAt) > 0.10 || palmHand != i { palmSince = t; palmAt = c; palmHand = i }
            if !palmSpent {
                palm = max(0,Float((t-palmSince!-0.35)/0.8))
                if palm >= 1 {
                    palmSpent = true; palm = 0
                    let seen = wins[0].shown && dot(unit(wins[0].pose.p-head.p),head.forward) > 0.85
                    showDock(!seen,head:head)
                    events.append(.palm)
                    if !seen { events.append(.placed(Desk.dockID)) }
                }
            }
        } else { palmSince = nil; palmSpent = false }

        // Animation.
        func go(_ v:inout Float,_ to:Float,_ rate:Float) { v += (to-v)*ease(rate,dt) }
        for i in wins.indices {
            let moving = grab?.id == wins[i].id && grab?.mode == .moving
            let waiting = grab?.id == wins[i].id && grab?.mode == .waiting
            wins[i].pose = Pose.blend(wins[i].pose,wins[i].goal,ease(moving ? 26 : (following ? 6 : 10),dt))
            go(&wins[i].size,wins[i].sizeGoal,resize != nil ? 24 : 8)
            go(&wins[i].alpha,wins[i].shown ? 1 : 0,wins[i].shown ? 10 : 16)
            if i == over, overSpot >= 0 { wins[i].lit = overSpot }
            go(&wins[i].hover,i == over && overSpot >= 0 ? 1 : 0,16)
            go(&wins[i].press,(waiting && wins[i].hover > 0.2) || (touched == wins[i].id && t-touchedAt < 0.14) ? 1 : 0,28)
            go(&wins[i].bar,(i == over && overBar) || moving ? 1 : 0,14)
            go(&wins[i].held,moving ? 1 : 0,12)
            go(&wins[i].cursorOn,i == over ? 1 : 0,16)
        }
        go(&dim,dimGoal,4)
        wins.removeAll { !$0.shown && $0.alpha < 0.02 && $0.kind != .launcher }
        return events
    }
}

/// Glass bubbles floating in the real room. Pop as many as possible in a minute.
struct Bubbles {
    struct Ball { var p:V3, v:V3, r:Float, tint:Int, born:Double }
    private(set) var balls:[Ball] = []
    private(set) var score = 0, best = 0, streak = 0, bestStreak = 0, ends = -1.0
    private var seed:UInt64 = 88172645463325252, next = 0.0, last = -1.0, lastPop = -10.0
    var playing:Bool { ends > 0 }
    func left(_ t:Double) -> Int { playing ? max(0,Int((ends-t).rounded(.up))) : 0 }
    private mutating func random(_ a:Float,_ b:Float) -> Float {
        seed ^= seed<<13; seed ^= seed>>7; seed ^= seed<<17
        return a+(b-a)*Float(seed%10007)/10006
    }
    mutating func start(_ t:Double) { score = 0; streak = 0; lastPop = -10; balls = []; ends = t+60; next = t; last = t }
    mutating func stop() { best = max(best,score); bestStreak = max(bestStreak,streak); streak = 0; balls = []; ends = -1 }
    private mutating func recordPop(_ t:Double) {
        streak = t-lastPop <= 2.0 ? streak+1 : 1
        lastPop = t
        bestStreak = max(bestStreak,streak)
        score += 1
    }
    mutating func step(_ t:Double,head:Pose,tips:[V3]) -> Int {
        guard playing else { return 0 }
        if t >= ends { stop(); return 0 }
        if streak > 0, t-lastPop > 2.2 { streak = 0 }
        let dt = Float(min(0.1,max(0,t-last))); last = t
        if t >= next, balls.count < 8 {
            let d = head.toward(random(-0.62,0.62),random(-0.34,0.34)), r = random(0.045,0.075)
            balls.append(Ball(p:head.p+d*random(0.45,1.25),v:V3(random(-0.05,0.05),random(0.01,0.07),random(-0.05,0.05)),r:r,tint:Int(random(0,3.99)),born:t))
            next = t+Double(random(0.45,0.85))
        }
        for i in balls.indices { balls[i].p += balls[i].v*dt }
        balls.removeAll { t-$0.born > 9 }
        let before = balls.count
        balls.removeAll { b in t-b.born > 0.25 && tips.contains { len($0-b.p) < b.r+0.025 } }
        let popped = before-balls.count
        for _ in 0..<popped { recordPop(t) }
        return popped
    }
    mutating func shoot(_ from:V3,_ ray:V3,at t:Double = 0) -> Bool {
        let hits = balls.indices.filter { let v = balls[$0].p-from, l = len(v); return len(unit(v)-ray) < balls[$0].r/l+0.022 }
        guard let i = hits.min(by:{ len(balls[$0].p-from) < len(balls[$1].p-from) }) else { return false }
        balls.remove(at:i); recordPop(t)
        return true
    }
}

/// Find the matching pairs.
struct Memory {
    private(set) var cards:[Int] = [], open:[Int] = [], done = Set<Int>(), moves = 0
    private var hideAt = -1.0
    var won:Bool { done.count == cards.count }
    init() { cards = (Array(0..<6)+Array(0..<6)).shuffled() }
    mutating func flip(_ i:Int,_ t:Double) {
        guard cards.indices.contains(i), !done.contains(i), !open.contains(i) else { return }
        if open.count == 2 { open = [] }
        open.append(i)
        guard open.count == 2 else { return }
        moves += 1
        if cards[open[0]] == cards[open[1]] { done.formUnion(open); open = [] } else { hideAt = t+1.1 }
    }
    mutating func step(_ t:Double) { if open.count == 2, t > hideAt { open = [] } }
}

/// The accepted lens maths run backwards: where on the glass a direction appears.
func throughLens(_ v:V2,_ warp:V2) -> V2 {
    let r = len(v)
    guard r > 1e-5 else { return v }
    var t = r
    for _ in 0..<8 {
        let a = t*t, f = t*(1+a*(warp.x+a*warp.y))-r
        t -= f/(1+a*(3*warp.x+5*a*warp.y))
    }
    return v*(t/r)
}
/// Flat-to-flat picture transform through matching points (least squares). a b c / d e f / g h 1.
func homography(_ from:[V2],_ to:[V2]) -> [Double]? {
    guard from.count == to.count, from.count >= 4 else { return nil }
    var m = Array(repeating:Array(repeating:0.0,count:9),count:8)
    for (p,q) in zip(from,to) {
        let x = Double(p.x), y = Double(p.y), u = Double(q.x), v = Double(q.y)
        for row in [[x,y,1,0,0,0,-u*x,-u*y,u],[0,0,0,x,y,1,-v*x,-v*y,v]] {
            for i in 0..<8 { for j in 0..<9 { m[i][j] += row[i]*row[j] } }
        }
    }
    for c in 0..<8 {
        let best = (c..<8).max { abs(m[$0][c]) < abs(m[$1][c]) }!
        guard abs(m[best][c]) > 1e-12 else { return nil }
        m.swapAt(c,best)
        for r in 0..<8 where r != c { let k = m[r][c]/m[c][c]; for j in c..<9 { m[r][j] -= k*m[c][j] } }
    }
    return (0..<8).map { m[$0][8]/m[$0][$0] }+[1]
}

/// Turns typed words into a safe web address or a search.
func destination(_ typed:String,youtube:Bool) -> URL? {
    let t = typed.trimmingCharacters(in:.whitespaces)
    guard !t.isEmpty else { return nil }
    if !t.contains(" "), t.contains("."), !t.hasPrefix("."), !t.hasSuffix(".") {
        let bare = t.replacingOccurrences(of:"https://",with:"").replacingOccurrences(of:"http://",with:"")
        if let u = URL(string:"https://"+bare), u.host != nil { return u }
    }
    var c = URLComponents(string:youtube ? "https://m.youtube.com/results" : "https://duckduckgo.com/")!
    c.queryItems = [URLQueryItem(name:youtube ? "search_query" : "q",value:t)]
    return c.url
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
