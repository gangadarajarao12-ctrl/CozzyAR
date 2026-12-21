import Foundation
import simd

typealias Point2 = SIMD2<Float>
enum PoseSign { case neutral, palm, fist }
struct HandSample {
    // Wrist followed by thumb, index, middle, ring, little finger (four joints each).
    var joints: [Point2?]
    var gap: Float?
    var side = 0
    var palmRoot: Point2? {
        guard joints.count == 21 else { return nil }
        if let middle = joints[9] { return middle }
        if let index = joints[5], let ring = joints[13] { return (index+ring)*0.5 }
        return joints[5] ?? joints[13]
    }
    var sign: PoseSign {
        guard let root = palmRoot, let wrist = joints[0] else { return .neutral }
        let span = simd_distance(wrist,root)
        guard span > 0.035 else { return .neutral }
        var extended = 0, bent = 0
        for i in [8,12,16,20] {
            guard let tip = joints[i], let joint = joints[i-2] else { continue }
            let diff = (simd_distance(tip,wrist)-simd_distance(joint,wrist))/span
            if diff > 0.15 { extended += 1 }
            if diff < -0.04 { bent += 1 }
        }
        if extended >= 3 && bent == 0 && (gap ?? 0) > 0.70 { return .palm }
        if bent >= 3 && extended == 0 { return .fist }
        return .neutral
    }
    var tips: SIMD4<Float>? {
        guard let a = joints[4], let b = joints[8] else { return nil }
        return SIMD4(a.x,a.y,b.x,b.y)
    }
}

struct PoseHold {
    private var sign = PoseSign.neutral
    private var from = 0.0, last = -10.0
    private var sent = false
    private var origin = Point2.zero
    mutating func update(_ next: PoseSign, point: Point2, now: Double) -> PoseSign? {
        if next == .neutral && now-last < 0.105 { return nil }
        // A static pose tolerates a 150 ms interval. Break the hold beyond
        // the detector's 160 ms freshness window, including after occlusion.
        if sign != next || now-last > 0.16 || (!sent && simd_distance(point,origin) > 0.115) {
            sign = next
            origin = point
            sent = false
            from = now
        }
        last = now
        guard sign != .neutral, !sent, now-from >= (sign == .palm ? 0.55 : 0.4) else { return nil }
        sent = true
        return sign
    }
}

enum Panel: String, Codable, CaseIterable { case movie, time, note, photo }
struct Placement: Codable {
    var centers: [Panel:Point2] = [:]
    var sizes: [Panel:Float] = [:]
    var immersive: Float = 0
    var dim = true
    var rememberClock: Bool?
    var scene: String?
    var mix: Float?
    static let scenes = ["Orbit","Void","Sunset","Lake","Moon","Forest","Theater"]
    func restored(camera:Bool) -> (world:Int,cover:Float) {
        let world = Self.scenes.firstIndex(of:scene ?? (immersive == 1 ? "Sunset":"Orbit")) ?? 0
        return (world,camera ? min(1,max(0,mix ?? 1)) : 1)
    }
    static var key: String { "cozzy.workspace.4" }
    static func load(movie: Bool) -> Placement {
        let data = UserDefaults.standard.data(forKey:key + String(movie))
        return data.flatMap { try? JSONDecoder().decode(Placement.self,from:$0) } ?? Placement()
    }
    func save(movie: Bool) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self),forKey:Self.key + String(movie))
    }
    mutating func resize(_ item: Panel, by factor: Float) {
        guard factor.isFinite && factor > 0 else { return }
        sizes[item] = min(1.85,max(0.45,(sizes[item] ?? 1)*factor))
    }
}

enum Surface: String { case none, ring, more, keyboard, ink, solid, game, gallery, theater }
struct PadItem {
    var label: String
    var center: Point2
    var half: Point2
    var icon = ""
    var round = false
    func contains(_ p:Point2) -> Bool {
        let d = (p-center)/half
        return round ? simd_length_squared(d) <= 1 : (abs(d.x)<1 && abs(d.y)<1)
    }
}

enum Pads {
    static let primary = [
        ("Cinema","film"),("Photos","photo.on.rectangle"),("Keys","keyboard"),
        ("Draw","pencil.tip"),("Objects","cube"),("Play","gamecontroller.fill"),
        ("YouTube","play.rectangle.fill"),("Anime","sparkles.tv"),("PC","display"),("More","ellipsis")
    ]
    static let secondary = [
        ("Library","folder"),("Web","safari"),("Hands","hand.raised"),("Clock","clock"),("Note","note.text"),
        ("Space","globe"),("Center","scope"),("Reset","rectangle.3.group"),("Exit","rectangle.portrait.and.arrow.right"),("Back","arrow.uturn.backward")
    ]
    static func items(_ surface:Surface, numbers:Bool = false) -> [PadItem] {
        var result = [PadItem]()
        func row(_ labels:[String], _ y:Float, _ width:Float, _ height:Float = 0.094) {
            let cell = width/Float(labels.count)
            for (i,label) in labels.enumerated() {
                let x = cell*(Float(i) - Float(labels.count-1)*0.5)
                result.append(PadItem(label:label,center:Point2(x,y),half:Point2(cell*0.48,height*0.48)))
            }
        }
        switch surface {
        case .ring,.more:
            let entries = surface == .ring ? primary : secondary
            for (i,entry) in entries.enumerated() {
                let a = Float(i)*Float.pi*2/Float(entries.count)
                result.append(PadItem(label:entry.0,center:Point2(sin(a),cos(a))*0.326,
                                      half:Point2(repeating:0.091),icon:entry.1,round:true))
            }
            result.append(PadItem(label:"Close",center:.zero,half:Point2(repeating:0.088),icon:"xmark",round:true))
        case .keyboard:
            let keys = numbers ? ["1234567890","-/:;()&@","?!.,+_#"] : ["QWERTYUIOP","ASDFGHJKL","ZXCVBNM"]
            for (i,line) in keys.enumerated() {
                row(line.map { String($0) },0.075-Float(i)*0.105,Float(line.count)*0.097)
            }
            row([numbers ? "ABC" : "123","Space","Erase","Done"],-0.255,0.78)
        case .ink: row(["Color","Undo","Clear","Done"],-0.35,0.78)
        case .solid: row(["Shape","Spin","−","+","Done"],-0.35,0.82)
        case .game: row(["Restart","Switch","Night","Done"],-0.35,0.82)
        case .gallery: row(["Previous","Expand","Next","Hide","Done"],-0.37,0.9)
        case .theater:
            row(["Room","Orbit","Void","Sunset"],0.17,0.87)
            row(["Lake","Moon","Forest","Theater"],0.065,0.87)
            row(["Less","More","Dim","Focus"],-0.105,0.87)
            row(["Apps","Done"],-0.225,0.46)
        case .none: break
        }
        return result
    }
}

// A short round. Target trajectories are time based, independent of render rate.
struct StarRound {
    var beat = false, night = false
    var points = 0
    var misses = 0
    var began = 0.0
    var spawn = 0.0
    var sequence = 0
    var target = Point2.zero
    var remaining = 30
    var burst = -10.0
    var burstAt = Point2.zero
    mutating func restart(_ now:Double, change:Bool = false,night desired:Bool? = nil) {
        let dark = desired ?? (change ? false : night)
        let kind = dark || (desired == nil && (change ? !beat : beat))
        self = StarRound()
        night = dark
        beat = kind
        began = now
        next(now)
    }
    mutating func next(_ now:Double) {
        sequence += 1
        spawn = now
        target = Point2(Float.random(in:-0.32...0.32),beat ? Float.random(in:-0.18...0.21) : -0.205)
    }
    mutating func update(_ now:Double) {
        remaining = max(0,30-Int(max(0,now-began)))
        guard remaining > 0 else { return }
        let age = Float(now-spawn)
        if !beat { target.y = -0.205 + age*(0.19 + Float(min(points,20))*0.007) }
        if night {
            let phaseX:Float = Float(sequence)*2.4 + age*0.62
            let phaseY:Float = Float(sequence)*1.7 + age*1.15
            target.x = cosf(phaseX)*0.29
            target.y = sinf(phaseY)*0.15
        }
        if target.y > 0.27 || (beat && age > (night ? 2.4 : 1.65)) {
            misses += 1
            next(now)
        }
    }
    mutating func score(_ p:Point2, at now:Double) {
        guard remaining > 0, now-spawn > 0.12, simd_distance(target,p) <= 0.074 else { return }
        points += 1
        burst = now
        burstAt = target
        next(now)
    }
}

struct Stroke {
    var color: Int
    var path: [Point2]
}

struct AudioPacket {
    static let tag = Data("CA04".utf8)
    static let cd = Data("CA44".utf8)
    static func frames(_ packet:Data) -> Int? {
        guard packet.starts(with:tag) || packet.starts(with:cd), packet.count > 4, packet.count <= 19204, packet.count % 4 == 0 else { return nil }
        return (packet.count-4)/4
    }
}


// A single standard YouTube player is displayed twice using the system compositor.
// Its whole rectangular viewport must fit in the existing circular aperture.
struct PreviewGeometry {
    let primary: CGRect
    let offset: CGPoint
    init?(_ size: CGSize, viewer: Viewer) {
        guard size.width > size.height, size.height > 0 else { return nil }
        let mm = viewer.parameters(aspect:Float(size.width/size.height))
        let centers = viewer.centers()
        let scale = size.width / CGFloat(mm.x)
        let radius = CGFloat(mm.z)*scale
        let height: CGFloat = 202
        guard radius > height/2 else { return nil }
        let width = min(360, floor(2*sqrt(radius*radius-height*height/4))-4)
        guard width >= 200 else { return nil }
        let x = size.width*0.5 + CGFloat(centers.x)*scale
        let y = size.height*0.5 - CGFloat(centers.y)*scale
        primary = CGRect(x:x-width/2,y:y-height/2,width:width,height:height)
        offset = CGPoint(x:CGFloat(centers.z-centers.x)*scale,y:CGFloat(centers.y-centers.w)*scale)
    }
}

func youTubeVideoID(_ value:String) -> String? {
    guard let u = URLComponents(string:value.trimmingCharacters(in:.whitespacesAndNewlines)),
          u.scheme?.lowercased() == "https", let host = u.host?.lowercased(), u.user == nil, u.password == nil,
          u.port == nil else { return nil }
    let parts = u.path.split(separator:"/").map(String.init)
    var candidate: String?
    if host == "youtu.be" && parts.count == 1 {
        candidate = parts[0]
    } else if ["youtube.com","www.youtube.com","m.youtube.com","music.youtube.com"].contains(host) {
        if parts == ["watch"] { candidate = u.queryItems?.first { $0.name == "v" }?.value }
        else if parts.count == 2 && ["shorts","embed","live"].contains(parts[0]) { candidate = parts[1] }
    }
    guard let id = candidate, id.utf8.count == 11,
          id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
    return id
}
