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

/// Gimbal-lock-free angular turn delta (x = yaw right rad, y = pitch up rad) between two poses for 360 video head panning.
func headLookDelta(from prev:Pose,to curr:Pose) -> V2 {
    let v = prev.local(curr.forward)
    return V2(atan2(v.x,-v.z),atan2(v.y,hypot(v.x,v.z)))
}

/// Immersive VR projection modes rendering true spherical / rectilinear environments around the viewer.
enum VRDimension: Int, Equatable {
    case off = 0
    case steamVR = 1
    case sphere360 = 2
    case sphere360TB = 3
    case dome180SBS = 4

    var label:String {
        switch self {
        case .off: return "Off"
        case .steamVR: return "SteamVR 360°"
        case .sphere360: return "360°"
        case .sphere360TB: return "360° 3D"
        case .dome180SBS: return "180° 3D"
        }
    }
    var nextVideoMode:VRDimension {
        switch self {
        case .off: return .sphere360
        case .sphere360: return .sphere360TB
        case .sphere360TB: return .dome180SBS
        default: return .off
        }
    }
}

/// Builds a gravity-upright horizontal reference pose facing the user's current gaze yaw.
func horizontalPose(_ head:Pose) -> Pose {
    let f = head.forward
    let flatFwd = unit(V3(f.x,0,f.z))
    let horiz = len(V3(f.x,0,f.z)) > 0.05 ? flatFwd : V3(0,0,-1)
    let z = -horiz, y = V3(0,1,0), x = unit(cross(y,z))
    return Pose(x:x,y:y,z:z,p:head.p)
}

/// Maps a 3D world-space ray (eye = -1 left / +1 right) into equirectangular or dome VR video texture coordinates.
func vrSampleUV(ray:V3,eye:Float,mode:VRDimension) -> V2? {
    guard mode != .off && mode != .steamVR else { return nil }
    let d = unit(ray), pi = Float.pi
    let yaw = atan2(d.x,-d.z)
    let pitch = asin(min(1,max(-1,d.y)))
    switch mode {
    case .sphere360:
        return V2(yaw / (2 * pi) + 0.5, 0.5 - pitch / pi)
    case .sphere360TB:
        let u = yaw / (2 * pi) + 0.5, v = 0.5 - pitch / pi
        return V2(u, (eye < 0 ? 0 : 0.5) + v * 0.5)
    case .dome180SBS:
        guard abs(yaw) <= pi * 0.5 else { return nil }
        let u = yaw / pi + 0.5, v = 0.5 - pitch / pi
        return V2((eye < 0 ? 0 : 0.5) + u * 0.5, v)
    default: return nil
    }
}

/// Validates that button hit boxes sit inside their window half-extents with zero overlap.
func spotsValid(_ spots:[Spot],half:V2) -> Bool {
    for (i,a) in spots.enumerated() {
        if abs(a.c.x) + a.h.x > half.x + 1e-4 || abs(a.c.y) + a.h.y > half.y + 1e-4 { return false }
        for j in (i+1)..<spots.count {
            let b = spots[j]
            if abs(a.c.x - b.c.x) < a.h.x + b.h.x - 1e-4 && abs(a.c.y - b.c.y) < a.h.y + b.h.y - 1e-4 {
                return false
            }
        }
    }
    return true
}
func nextMood(_ current:Float) -> Float {
    if current < 0.25 { return 0.55 }
    if current < 0.72 { return 0.88 }
    return 0
}

/// Persisted user preferences for controls, browser defaults, room ambience, and PC link.
struct CozzyPrefs: Codable, Equatable {
    var pointerSpeed: Float = 1.0
    var scrollSpeed: Float = 1.0
    var invertScroll = false
    var haptics = true
    var sounds = true
    var desktopBrowser = true
    var defaultMood: Float = 0
    var autoPCGamepad = false
    var adBlock = true

    init(
        pointerSpeed: Float = 1.0,
        scrollSpeed: Float = 1.0,
        invertScroll: Bool = false,
        haptics: Bool = true,
        sounds: Bool = true,
        desktopBrowser: Bool = true,
        defaultMood: Float = 0,
        autoPCGamepad: Bool = false,
        adBlock: Bool = true
    ) {
        self.pointerSpeed = pointerSpeed
        self.scrollSpeed = scrollSpeed
        self.invertScroll = invertScroll
        self.haptics = haptics
        self.sounds = sounds
        self.desktopBrowser = desktopBrowser
        self.defaultMood = defaultMood
        self.autoPCGamepad = autoPCGamepad
        self.adBlock = adBlock
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pointerSpeed = try c.decodeIfPresent(Float.self, forKey: .pointerSpeed) ?? 1.0
        scrollSpeed = try c.decodeIfPresent(Float.self, forKey: .scrollSpeed) ?? 1.0
        invertScroll = try c.decodeIfPresent(Bool.self, forKey: .invertScroll) ?? false
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? true
        sounds = try c.decodeIfPresent(Bool.self, forKey: .sounds) ?? true
        desktopBrowser = try c.decodeIfPresent(Bool.self, forKey: .desktopBrowser) ?? true
        defaultMood = try c.decodeIfPresent(Float.self, forKey: .defaultMood) ?? 0
        autoPCGamepad = try c.decodeIfPresent(Bool.self, forKey: .autoPCGamepad) ?? false
        adBlock = try c.decodeIfPresent(Bool.self, forKey: .adBlock) ?? true
    }

    func clamped() -> CozzyPrefs {
        var p = self
        p.pointerSpeed = min(2.0,max(0.5,pointerSpeed))
        p.scrollSpeed = min(2.0,max(0.5,scrollSpeed))
        p.defaultMood = min(1.0,max(0,defaultMood))
        return p
    }
    static func load() -> CozzyPrefs {
        if let data = UserDefaults.standard.data(forKey:"cozzy.prefs.v1"),
           let saved = try? JSONDecoder().decode(CozzyPrefs.self,from:data) {
            return saved.clamped()
        }
        return CozzyPrefs()
    }
    static func save(_ prefs:CozzyPrefs) {
        if let data = try? JSONEncoder().encode(prefs.clamped()) {
            UserDefaults.standard.set(data,forKey:"cozzy.prefs.v1")
        }
    }
}

/// A browser tab inside a spatial web window.
struct TabItem: Equatable {
    let id:Int
    var title:String
    var desktop:Bool = true
    var muted:Bool = false
    var canGoBack:Bool = false
}

/// Manages an unlimited strip of tabs per window with a clean sliding visible slice for XR chrome.
struct TabDeck: Equatable {
    private(set) var items:[TabItem]
    private(set) var activeID:Int
    private(set) var windowStart:Int = 0
    private var nextID:Int

    init(firstTitle:String = "Home",desktop:Bool = true) {
        items = [TabItem(id:1,title:firstTitle,desktop:desktop)]
        activeID = 1
        nextID = 2
    }
    var count:Int { items.count }
    var activeIndex:Int { items.firstIndex { $0.id == activeID } ?? 0 }
    var current:TabItem? { items.indices.contains(activeIndex) ? items[activeIndex] : nil }
    var hasPrevScroll:Bool { windowStart > 0 }
    var hasNextScroll:Bool { windowStart + 3 < items.count }

    private mutating func clampWindow(maxVisible:Int = 3) {
        let maxStart = max(0,items.count - maxVisible)
        windowStart = min(maxStart,max(0,windowStart))
    }
    private mutating func ensureActiveVisible(maxVisible:Int = 3) {
        let idx = activeIndex
        if idx < windowStart { windowStart = idx }
        else if idx >= windowStart + maxVisible { windowStart = idx - maxVisible + 1 }
        clampWindow(maxVisible:maxVisible)
    }

    mutating func add(title:String = "New Tab",desktop:Bool = true,maxVisible:Int = 3) -> Int {
        let id = nextID
        nextID += 1
        items.append(TabItem(id:id,title:title,desktop:desktop))
        activeID = id
        ensureActiveVisible(maxVisible:maxVisible)
        return id
    }
    @discardableResult
    mutating func select(id:Int,maxVisible:Int = 3) -> Bool {
        guard items.contains(where:{ $0.id == id }) else { return false }
        activeID = id
        ensureActiveVisible(maxVisible:maxVisible)
        return true
    }
    mutating func select(slot:Int,maxVisible:Int = 3) -> Int? {
        let idx = windowStart + slot
        guard items.indices.contains(idx) else { return nil }
        activeID = items[idx].id
        return activeID
    }
    mutating func stepVisible(_ delta:Int,maxVisible:Int = 3) {
        if items.count > maxVisible {
            let nextStart = windowStart + delta
            if nextStart >= 0 && nextStart <= items.count - maxVisible {
                windowStart = nextStart
                return
            }
        }
        guard items.count > 1 else { return }
        let idx = (activeIndex + delta + items.count) % items.count
        activeID = items[idx].id
        ensureActiveVisible(maxVisible:maxVisible)
    }
    mutating func update(_ id:Int,_ edit:(inout TabItem)->Void) {
        if let i = items.firstIndex(where:{ $0.id == id }) { edit(&items[i]) }
    }
    mutating func closeActive(maxVisible:Int = 3) -> (closed:Int,next:Int?)? {
        guard let cur = current else { return nil }
        let oldIdx = activeIndex
        items.remove(at:oldIdx)
        if items.isEmpty { return (cur.id,nil) }
        let nextIdx = min(oldIdx,items.count - 1)
        activeID = items[nextIdx].id
        ensureActiveVisible(maxVisible:maxVisible)
        return (cur.id,activeID)
    }
    func visible(maxVisible:Int = 3) -> [(slot:Int,tab:TabItem,active:Bool)] {
        let end = min(items.count,windowStart + maxVisible)
        guard windowStart < end else { return [] }
        return (windowStart..<end).enumerated().map { slot, idx in
            let t = items[idx]
            return (slot,t,t.id == activeID)
        }
    }
}

/// Keeps multiple side-by-side live web views up to `maxLive` so opening many tabs never causes iOS RAM termination.
func liveWebPool(recent:[Int],openWebIDs:[Int],maxLive:Int = 6) -> Set<Int> {
    var out:[Int] = []
    let openSet = Set(openWebIDs)
    for id in recent where openSet.contains(id) && !out.contains(id) {
        out.append(id)
        if out.count >= maxLive { return Set(out) }
    }
    for id in openWebIDs.reversed() where !out.contains(id) {
        out.append(id)
        if out.count >= maxLive { break }
    }
    return Set(out)
}

/// A button, in metres from the middle of its window.
struct Spot { var id:String, c:V2, h:V2 }
struct Area { var c:V2, h:V2 }
enum Kind { case launcher, web, keyboard, memory, bubbles, pc, hud }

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
    var vr360 = false
    var tabs:TabDeck?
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
        if inside(barAt,Win.barHalf,0.028) { return .bar }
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

/// Softly pulls the reticle toward the nearest button center inside padding so small controls feel effortless.
func snapToSpot(_ point:V2,spots:[Spot],margin:Float) -> (spot:Int,point:V2)? {
    guard let i = spots.indices.filter({
        abs(point.x-spots[$0].c.x) < spots[$0].h.x+margin && abs(point.y-spots[$0].c.y) < spots[$0].h.y+margin
    }).min(by:{ len(spots[$0].c-point) < len(spots[$1].c-point) }) else { return nil }
    return (i,mix(point,spots[i].c,0.40))
}

/// Every spatial window in the room, plus Vision Pro layout, cinema, and smooth animation state.
struct Desk {
    static let limit = 10, dockID = 0
    private(set) var wins:[Win]
    private(set) var following = true
    private(set) var dim:Float = 0
    var dimGoal:Float = 0

    private var next = 1, started = -1.0, last = -1.0, calm = 0.0, look = V3(0,0,-1)

    init(dock:Win) { wins = [dock] }
    func index(_ id:Int) -> Int? { wins.firstIndex { $0.id == id } }
    subscript(id:Int) -> Win? { index(id).map { wins[$0] } }
    mutating func change(_ id:Int,_ f:(inout Win)->Void) { if let i = index(id) { f(&wins[i]) } }
    var apps:[Win] { wins.filter { $0.shown && $0.kind != .launcher && $0.kind != .keyboard && $0.kind != .hud } }

    static let places:[(Float,Float)] = [
        (0,0),(-0.64,0),(0.64,0),(0,0.48),(-0.64,0.48),(0.64,0.48),
        (-1.26,0),(1.26,0),(-1.26,0.48),(1.26,0.48)
    ]
    /// Opens in the first free place around the viewer.
    mutating func open(_ kind:Kind,half:V2,spots:[Spot],view:Area? = nil,head:Pose) -> Int? {
        guard apps.count < Desk.limit else { return nil }
        var w = Win(id:next,kind:kind,half:half,spots:spots,view:view)
        if kind == .web { w.tabs = TabDeck(firstTitle:"Loading",desktop:true) }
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
    }
    mutating func showDock(_ on:Bool,head:Pose) {
        change(Desk.dockID) {
            $0.shown = on
            if on { $0.goal = Pose.facing(head,at:head.p+head.forward*0.78); if $0.alpha < 0.1 { $0.pose = $0.goal } }
        }
    }
    /// Summons the App Chooser directly in front of all active windows and stops initial follow lock immediately.
    mutating func summonDock(head:Pose) {
        following = false
        showDock(true,head:head)
    }
    /// Lines everything up in front of the viewer, for lying down or changing seats.
    mutating func bringAll(head:Pose) -> [Int] {
        var ids:[Int] = [], n = 0
        let leavingCinema = wins.contains { $0.shown && ($0.cinema != nil || $0.vr360) }
        for i in wins.indices where wins[i].shown && wins[i].kind != .launcher {
            if wins[i].kind == .keyboard { wins[i].shown = false; continue }
            let p = Desk.places[min(n,Desk.places.count-1)]; n += 1
            wins[i].vr360 = false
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
            w.vr360 = false
            if let c = w.cinema { w.goal = c.pose; w.sizeGoal = c.size; w.cinema = nil }
            else {
                w.cinema = (w.goal,w.sizeGoal)
                w.goal = Pose.facing(head,at:head.p+unit(w.goal.p-head.p)*2.4)
                w.sizeGoal = 3.0
            }
        }
        dimGoal = wins.contains { $0.shown && ($0.cinema != nil || $0.vr360) } ? 1 : 0
    }
    /// Locks maximized screen smoothly in front of head with dark cinema dimming for 360-degree YouTube/web videos.
    mutating func set360(_ id:Int,on:Bool,head:Pose) {
        change(id) { w in
            if on {
                if w.cinema == nil { w.cinema = (w.goal,w.sizeGoal) }
                w.vr360 = true
                w.goal = Pose.facing(head,at:head.p+head.forward*1.45)
                w.sizeGoal = 2.6
            } else {
                w.vr360 = false
                if let c = w.cinema { w.goal = c.pose; w.sizeGoal = c.size; w.cinema = nil }
            }
        }
        dimGoal = wins.contains { $0.shown && ($0.cinema != nil || $0.vr360) } ? 1 : 0
    }
    /// Small corrections from the room tracker.
    mutating func settle(_ id:Int,_ p:V3,skipID:Int? = nil) {
        guard skipID != id, !(id == Desk.dockID && following) else { return }
        change(id) { $0.goal.p = p }
    }
    func best(_ from:V3,_ ray:V3) -> (index:Int,point:V2,part:Win.Part)? {
        var found:(Int,V2,Win.Part)?, near = Float.infinity
        for (i,w) in wins.enumerated() where w.shown && w.alpha > 0.4 {
            guard let h = w.hit(from,ray), h.t < near else { continue }
            let part = w.part(h.p)
            if part != .nothing { found = (i,h.p,part); near = h.t }
        }
        return found
    }

    /// Advances room anchoring and smooth Vision Pro panel animations. Returns true the moment the dock settles in the room.
    mutating func step(_ t:Double,head:Pose,steady:Bool,hoverWin:Int = -1,hoverPoint:V2 = V2(0,0),hoverPart:Win.Part = .nothing,
                       pressedWin:Int = -1,movingWin:Int = -1,resizing:Bool = false,cursorOn:Float = 0,cursorCharge:Float = 0) -> Bool {
        let dt = Float(min(0.1,max(0,last < 0 ? 0 : t-last)))
        last = t
        if started < 0 { started = t; look = head.forward; showDock(true,head:head) }

        var dockPlaced = false
        let turn = len(head.forward-look)/max(0.001,dt)
        look = head.forward
        if following {
            wins[0].goal = Pose.facing(head,at:head.p+head.forward*0.95)
            calm = steady && turn < 0.30 ? calm+Double(dt) : 0
            if t-started > 4, calm > 0.7 { following = false; dockPlaced = true }
        }

        func go(_ v:inout Float,_ to:Float,_ rate:Float) { v += (to-v)*ease(rate,dt) }
        var overSpot = -1
        if wins.indices.contains(hoverWin) {
            var targetP = hoverPoint
            if case .spot(let s) = hoverPart {
                overSpot = s
                if let snapped = snapToSpot(hoverPoint,spots:wins[hoverWin].spots,margin:0.012), snapped.spot == s { targetP = snapped.point }
            }
            wins[hoverWin].cursor = wins[hoverWin].cursorOn < 0.05 ? targetP : mix(wins[hoverWin].cursor,targetP,ease(34,dt))
        }

        for i in wins.indices {
            let isMoving = wins[i].id == movingWin
            let isHover = i == hoverWin
            if wins[i].vr360 && !isMoving && wins[i].shown {
                wins[i].goal = Pose.facing(head,at:head.p+head.forward*1.45)
                wins[i].sizeGoal = 2.6
            }
            wins[i].pose = Pose.blend(wins[i].pose,wins[i].goal,ease(isMoving ? 26 : (wins[i].vr360 ? 18 : (following ? 6 : 10)),dt))
            go(&wins[i].size,wins[i].sizeGoal,resizing ? 24 : 8)
            go(&wins[i].alpha,wins[i].shown ? 1 : 0,wins[i].shown ? 10 : 16)
            if isHover, overSpot >= 0 { wins[i].lit = overSpot }
            go(&wins[i].hover,isHover && overSpot >= 0 ? 1 : 0,18)
            go(&wins[i].press,wins[i].id == pressedWin && isHover && overSpot >= 0 ? 1 : 0,30)
            go(&wins[i].bar,(isHover && hoverPart == .bar) || isMoving ? 1 : 0,14)
            go(&wins[i].held,isMoving ? 1 : 0,12)
            go(&wins[i].cursorOn,isHover ? cursorOn : 0,18)
            go(&wins[i].cursorCharge,isHover ? cursorCharge : 0,26)
        }
        go(&dim,dimGoal,4)
        wins.removeAll { !$0.shown && $0.alpha < 0.02 && $0.kind != .launcher }
        return dockPlaced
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

/// Converts external-app links (youtube://, intent://, mobile m.youtube in desktop mode) into safe in-app web URLs.
func inAppURL(_ url:URL,desktop:Bool) -> URL? {
    let scheme = url.scheme?.lowercased() ?? ""
    if ["about","blob","data"].contains(scheme) { return url }
    if scheme == "youtube" || scheme == "vnd.youtube" {
        var comps = URLComponents(url:url,resolvingAgainstBaseURL:false) ?? URLComponents()
        comps.scheme = "https"
        comps.host = desktop ? "www.youtube.com" : "m.youtube.com"
        return comps.url ?? URL(string:desktop ? "https://www.youtube.com/" : "https://m.youtube.com/")
    }
    if scheme == "intent" {
        let s = url.absoluteString
        let body = s.dropFirst("intent://".count)
        let beforeFragment = String(body.split(separator:"#",maxSplits:1).first ?? "")
        if !beforeFragment.isEmpty, let u = URL(string:"https://"+beforeFragment), u.host != nil {
            return inAppURL(u,desktop:desktop)
        }
        return nil
    }
    guard scheme == "https" || scheme == "http" else { return nil }
    if desktop, let host = url.host?.lowercased(), host == "m.youtube.com" {
        var comps = URLComponents(url:url,resolvingAgainstBaseURL:false)
        comps?.host = "www.youtube.com"
        if let u = comps?.url { return u }
    } else if !desktop, let host = url.host?.lowercased(), host == "www.youtube.com" {
        var comps = URLComponents(url:url,resolvingAgainstBaseURL:false)
        comps?.host = "m.youtube.com"
        if let u = comps?.url { return u }
    }
    return url
}

/// Turns typed words into a safe web address or a search.
func destination(_ typed:String,youtube:Bool,desktop:Bool = true) -> URL? {
    let t = typed.trimmingCharacters(in:.whitespaces)
    guard !t.isEmpty else { return nil }
    if !t.contains(" "), t.contains("."), !t.hasPrefix("."), !t.hasSuffix(".") {
        let bare = t.replacingOccurrences(of:"https://",with:"").replacingOccurrences(of:"http://",with:"")
        if let u = URL(string:"https://"+bare), u.host != nil { return inAppURL(u,desktop:desktop) }
    }
    let ytHost = desktop ? "www.youtube.com" : "m.youtube.com"
    var c = URLComponents(string:youtube ? "https://\(ytHost)/results" : "https://duckduckgo.com/")!
    c.queryItems = [URLQueryItem(name:youtube ? "search_query" : "q",value:t)]
    return c.url
}

/// Opens the room compute encoder only when both camera/still planes exist so an un-ended encoder cannot crash the render pass.
func encodeRoomPlanes<Luma, Chroma, Encoder>(
    _ luma:Luma?,
    _ chroma:Chroma?,
    open:() -> Encoder?,
    encode:(Encoder, Luma, Chroma) -> Void,
    finish:(Encoder) -> Void
) {
    guard let luma, let chroma, let encoder = open() else { return }
    encode(encoder, luma, chroma)
    finish(encoder)
}
