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

// Joint order used everywhere: wrist, then four per finger from thumb to little, base to tip.
enum Joint { static let wrist = 0, thumbTip = 4, indexBase = 5, indexTip = 8, middleBase = 9, middleTip = 12, ringBase = 13, littleBase = 17 }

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
    var cursor = V2(0,0), cursorOn:Float = 0, cursorCharge:Float = 0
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
        // Generous hit padding (Vision Pro HIG) keeps small buttons effortless to click.
        let near = spots.indices.filter { inside(spots[$0].c,spots[$0].h,0.014) }.min { len(spots[$0].c-p) < len(spots[$1].c-p) }
        if let near { return .spot(near) }
        if let view, inside(view.c,view.h,0) { return .view }
        if inside(barAt,Win.barHalf,0.022) { return .bar }
        // Dock space between icons stays transparent to rays so background windows like YouTube remain clickable.
        if kind == .launcher { return .nothing }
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
    var aimMode:AimMode = .handRay
    var isScrolling:Bool { grab?.mode == .scrolling || twoFingerGrab != nil }

    private var next = 1, started = -1.0, last = -1.0, calm = 0.0, look = V3(0,0,-1)
    private var grab:Grab?, resize:(hand:Int,spread:Float,size:Float)?
    private var twoFingerGrab:(hand:Int,id:Int,lastRay:V3,lastUV:V2,reach:Float,sent:Double)?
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

    mutating func step(_ t:Double,head:Pose,steady:Bool,hands:inout [TrackedHand]) -> [Event] {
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
            let h = hands[i], change = h.pendingEvent, didAirTap = h.pendingAirTap
            hands[i].pendingEvent = .none
            hands[i].pendingAirTap = false
            if change == .began {
                let useGaze = aimMode == .gazePinch
                guard useGaze || h.canPoint(t) || h.lockedAim != nil else { continue }
                let ray = useGaze ? head.forward : h.clickAim(at:t)
                if let g = grab {
                    // A second hand on the same window resizes it.
                    let secondHit = useGaze ? (wins.indices.first(where:{ wins[$0].id == g.id && wins[$0].shown && wins[$0].kind != .launcher })) : best(head.p,ray).flatMap { wins[$0.0].id == g.id && wins[$0.0].kind != .launcher ? $0.0 : nil }
                    if g.hand != i, let k = secondHit {
                        resize = (i,max(0.05,len(h.pointer(t)-hands[g.hand].pointer(t))),wins[k].sizeGoal)
                        if g.mode == .scrolling { events.append(.dragEnded(g.id,wins[k].inView(g.last))) }
                        grab?.mode = .moving
                    }
                } else if let (k,p,part) = best(head.p,ray), !following || !wins[0].shown || wins[k].kind == .launcher {
                    let w = wins[k]
                    let spot = w.pose.p+(w.pose.x*p.x+w.pose.y*p.y)*w.size
                    let handRay = h.canPoint(t) ? h.pointer(t) : head.forward
                    var g = Grab(hand:i,id:w.id,part:part,origin:ray,shift:ray-handRay,grip:p,reach:len(spot-head.p),handReach:h.depth,last:p)
                    if (part == .bar || part == .glass), !following { g.mode = .moving; events.append(.grabbed(w.id)) }
                    grab = g
                } else if !following { events.append(.air(ray)) }
            } else if change == .ended || change == .lost {
                if resize?.hand == i { resize = nil }
                else if grab?.hand == i { release(change == .ended,&events) }
            } else if didAirTap && grab == nil {
                // Index Air-Tap fallback clicks cleanly without needing thumb closure.
                let useGaze = aimMode == .gazePinch
                let ray = useGaze ? head.forward : (h.airTapAim ?? h.clickAim(at:t))
                if let (k,p,part) = best(head.p,ray), !following || !wins[0].shown || wins[k].kind == .launcher {
                    let w = wins[k]
                    if case .spot(let s) = part, s < w.spots.count { events.append(.tap(w.id,w.spots[s].id)) }
                    else if part == .view { events.append(.click(w.id,w.inView(p))) }
                } else if !following { events.append(.air(ray)) }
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
                    // Pure separation: pinches on spots/views ALWAYS click (never hijacked into scrolling!).
                    // Only grab bars/frames move windows, or very deliberate huge sweep (> 0.14) if desired.
                    if g.mode == .waiting, g.part == .bar || g.part == .glass, moved > 0.055, wins[i].kind != .keyboard {
                        g.mode = .moving; events.append(.grabbed(g.id))
                    }
                    if g.mode == .moving {
                        var pull:Float = 1
                        if let a = g.handReach, let b = hands[g.hand].depth, a > 0.1 { pull = pow(b/a,1.5) }
                        let spot = head.p+ray*min(3.5,max(0.40,g.reach*pull)), w = wins[i]
                        wins[i].goal = Pose.facing(head,at:spot-(w.pose.x*g.grip.x+w.pose.y*g.grip.y)*w.size)
                    }
                }
                grab = g
            }
        }

        // Dedicated Two-Finger Glide (Index + Middle extended, Ring + Pinky curled) for buttery scrolling.
        if let tf = twoFingerGrab {
            if let i = index(tf.id), hands.indices.contains(tf.hand), hands[tf.hand].twoFingerScrolling, hands[tf.hand].alive(t), grab == nil {
                let rayNow = hands[tf.hand].scrollRay(t)
                if t - tf.sent >= 0.016, let viewArea = wins[i].view {
                    let w = wins[i]
                    let dr = rayNow - tf.lastRay
                    let scale = tf.reach / max(0.05, w.size) * 0.72
                    let delta = V2(dot(dr, w.pose.x) / max(0.04, viewArea.h.x), dot(dr, w.pose.y) / max(0.04, viewArea.h.y)) * scale
                    if len(delta) > 0.0025 {
                        events.append(.drag(w.id, tf.lastUV, delta))
                    }
                    twoFingerGrab = (tf.hand, tf.id, rayNow, tf.lastUV, tf.reach, t)
                }
            } else {
                if let w = self[tf.id] { events.append(.dragEnded(w.id, tf.lastUV)) }
                twoFingerGrab = nil
            }
        } else if grab == nil, let i = hands.indices.first(where: { hands[$0].alive(t) && hands[$0].twoFingerScrolling }) {
            let ray = aimMode == .gazePinch ? head.forward : hands[i].pointer(t)
            let targetWin = best(head.p, ray).flatMap { wins[$0.0].view != nil ? ($0.0, wins[$0.0].inView($0.1)) : nil }
                ?? (aimMode == .gazePinch ? wins.indices.last(where: { wins[$0].shown && wins[$0].view != nil }).map { ($0, V2(0.5, 0.5)) } : nil)
            if let (k, uv) = targetWin {
                let w = wins[k]
                let reach = max(0.5, len(w.pose.p - head.p))
                twoFingerGrab = (i, w.id, hands[i].scrollRay(t), uv, reach, t)
                events.append(.dragBegan(w.id, uv))
            }
        }

        // Pointing with Vision Pro Look + Pinch OR Meta Quest Hand Ray, magnetic snap, and direct touch.
        var over = -1, overBar = false, overSpot = -1, overCharge:Float = 0
        var overGazeOnly = false
        if aimMode == .gazePinch, grab == nil, let (k,p,part) = best(head.p,head.forward) {
            let activeHand = hands.first(where:{ $0.alive(t) })
            over = k; overBar = part == .bar; overCharge = activeHand?.pinch.progress ?? 0
            overGazeOnly = activeHand == nil
            var targetP = p
            if case .spot(let s) = part {
                overSpot = s
                if let snapped = snapToSpot(p,spots:wins[k].spots,margin:0.012), snapped.spot == s { targetP = snapped.point }
            }
            wins[k].cursor = wins[k].cursorOn < 0.05 ? targetP : mix(wins[k].cursor,targetP,ease(34,dt))
        }
        for i in hands.indices where hands[i].canPoint(t) && (grab == nil || grab?.hand == i) {
            let h = hands[i]
            let ray = grab?.hand == i ? unit(h.pointer(t)+(grab?.shift ?? V3(0,0,0))) : (aimMode == .gazePinch ? head.forward : h.pointer(t))
            guard let (k,p,part) = best(head.p,ray), grab == nil || wins[k].id == grab?.id else { continue }
            if over < 0 || grab?.hand == i {
                over = k; overBar = part == .bar; overCharge = h.pinch.progress; overGazeOnly = false
                var targetP = p
                if case .spot(let s) = part {
                    overSpot = s
                    if let snapped = snapToSpot(p,spots:wins[k].spots,margin:0.010), snapped.spot == s { targetP = snapped.point }
                }
                wins[k].cursor = wins[k].cursorOn < 0.05 ? targetP : mix(wins[k].cursor,targetP,ease(34,dt))
            }
            if grab == nil, !following, !h.pinch.closed, let d = h.tipDepth, t-h.tipTime < 0.22 {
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

        // Strict 4/4 Open Palm still for ~1.1 s to show/hide apps (blocked during pinch or 2-finger scroll).
        palm = 0
        let candidate = grab == nil && twoFingerGrab == nil && !following
            ? hands.indices.first(where:{ hands[$0].alive(t) && hands[$0].openPalm && !hands[$0].pinch.closed && !hands[$0].twoFingerScrolling })
            : nil
        if let i = candidate {
            let c = hands[i].center
            if palmSince == nil || len(c-palmAt) > 0.08 || palmHand != i { palmSince = t; palmAt = c; palmHand = i }
            if !palmSpent {
                palm = max(0,Float((t-palmSince!-0.36)/0.72))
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
            go(&wins[i].hover,i == over && overSpot >= 0 ? 1 : 0,18)
            go(&wins[i].press,(waiting && wins[i].hover > 0.2) || (touched == wins[i].id && t-touchedAt < 0.14) ? 1 : 0,28)
            go(&wins[i].bar,(i == over && overBar) || moving ? 1 : 0,14)
            go(&wins[i].held,moving ? 1 : 0,12)
            go(&wins[i].cursorOn,i == over ? (overGazeOnly ? 0.42 : 1) : 0,18)
            go(&wins[i].cursorCharge,i == over ? overCharge : 0,26)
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
