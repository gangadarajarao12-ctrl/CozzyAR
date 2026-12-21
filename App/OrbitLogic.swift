import Foundation
import simd

func viewport(_ native:CGSize,scale:CGFloat) -> CGSize {
    guard native.width.isFinite, native.height.isFinite, min(native.width,native.height) >= 100,
          scale.isFinite, scale >= 0.25 else { return CGSize(width:1200,height:600) }
    let longSide: CGFloat = max(native.width,native.height) * scale
    let shortSide: CGFloat = min(native.width,native.height) * scale
    let evenWidth: CGFloat = (longSide * CGFloat(0.5)).rounded(.down) * CGFloat(2)
    return CGSize(width:evenWidth,height:shortSide.rounded(.down))
}

enum Space: String, CaseIterable { case orbit = "Orbit", dark = "Void", real = "Room" }
enum Format: String, CaseIterable { case flat = "Flat", side = "Side by side", top = "Over / under", dome = "180°", sphere = "360°" }

struct PinchFilter {
    private(set) var closed = false
    private var count = 0
    // Normalize fingertip gap by wrist-to-index-knuckle span.
    mutating func sample(_ gap: Float?) -> Bool {
        guard let gap = gap, gap.isFinite else { count = 0; return false }
        if gap > 0.54 { closed = false; count = 0 }
        if gap >= 0.32 { count = 0; return false }
        guard !closed else { return false }
        count += 1
        if count < 2 { return false }
        closed = true
        return true
    }
}

struct Cue {
    let start: Double, end: Double, text: String
    static func parse(_ source: String) -> [Cue] {
        func seconds(_ field: String) -> Double? {
            let nums = field.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                .split(separator: ":").compactMap { Double($0) }
            guard nums.count == 3 else { return nil }
            return nums[0] * 3600 + nums[1] * 60 + nums[2]
        }
        return source.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n").compactMap { block -> Cue? in
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let pair = lines[i].components(separatedBy: "-->")
            guard pair.count == 2, let a = seconds(pair[0]), let b = seconds(pair[1]), b > a else { return nil }
            return Cue(start: a, end: b, text: lines.dropFirst(i+1).joined(separator: "\n"))
        }.sorted { $0.start < $1.start }
    }
}

// IRUSU's Monster-PlayVR Ultra QR. Distances are mm. Only the 17 Pro Max
// has been targeted. The manual display width also handles other panel densities.
struct Viewer: Codable {
    var displayWidth: Float = 2868 * 25.4 / 460
    var separation: Float = 68
    var trayAligned = true
    var leftX: Float = 0
    var leftY: Float = 0
    var rightX: Float = 0
    var rightY: Float = 0
    var inset: Float = 1.5
    var focal: Float = 45
    var strength: Float = 1
    var matched = true
    var economy = true
    var still = false
    // Center locations in mm, measured from the optical center of the display.
    func centers() -> SIMD4<Float> {
        let y: Float = trayAligned ? 45 - 78 * 0.5 : 0
        return SIMD4(-separation*0.5 + leftX,y+leftY,separation*0.5 + rightX,y+rightY)
    }
    func parameters(aspect:Float) -> SIMD4<Float> {
        let width = min(175,max(120,displayWidth))
        let height = width / max(1.5,aspect)
        let c = centers()
        // Give both eyes the same aperture even when fine offsets differ.
        let vertical = height*0.5 - max(abs(c.y),abs(c.w))
        let inner = min(abs(c.x),abs(c.z))
        let outer = width*0.5 - max(abs(c.x),abs(c.z))
        let radius = max(1,min(inner,outer,vertical)-inset)
        return SIMD4(width,height,radius,focal)
    }
    var warp: SIMD2<Float> { SIMD2(0.34 * strength,0.55 * strength) }
}

struct Lens: Codable {
    var viewer = Viewer()
    var twoHands = false
    var ipd: Float = 63
    var scale: Float = 1
    var stereo = true
    var hands = true
    var dwell = false
    var mesh = false
    var darken: Float = 0.22
    var distance: Float = 1.85
    static func load() -> Lens {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey:"optics.v2"),
           let saved = try? JSONDecoder().decode(Lens.self, from:data) { return saved }
        // The old projection used percentages. Keep non-optical preferences only.
        var fresh = Lens()
        if let old = defaults.data(forKey:"optics"),
           let settings = try? JSONSerialization.jsonObject(with:old) as? [String:Any] {
            fresh.hands = settings["hands"] as? Bool ?? true
            fresh.dwell = settings["dwell"] as? Bool ?? false
            fresh.twoHands = settings["twoHands"] as? Bool ?? false
            fresh.stereo = settings["stereo"] as? Bool ?? true
            fresh.darken = settings["darken"] as? Float ?? 0.22
        }
        return fresh
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "optics.v2") }
}

struct Spread {
    private var previous: Float?
    mutating func ratio(_ distance:Float?) -> Float {
        guard let d = distance, d.isFinite, d > 0.055 else { previous = nil; return 1 }
        guard let old = previous else { previous = d; return 1 }
        guard abs(d-old) > 0.004 else { return 1 }
        let filtered = old + (d-old)*0.42
        previous = filtered
        return max(0.91,min(1.09,filtered/old))
    }
}

func clockTime(_ time: Double) -> String {
    guard time.isFinite, time >= 0, time < 1e9 else { return "--:--" }
    let t = Int(time)
    return String(format:"%02d:%02d", t / 60, t % 60)
}
func aimSlot(x: Float, y: Float, count: Int) -> Int? {
    guard count > 0, abs(y) < 0.072 else { return nil }
    let p = x / 0.149 + Float(count) * 0.5
    guard p >= 0 && p < Float(count) else { return nil }
    return Int(p)
}


// Build the recenter transform from a horizontal heading, never from initial tilt.
// Both ARKit and our converted device-motion basis have world up along +Y.
func levelReference(_ pose: simd_float4x4) -> simd_float4x4? {
    let rear = SIMD3<Float>(pose.columns.2.x,0,pose.columns.2.z)
    guard simd_length(rear) > 0.15 else { return nil }
    let z = simd_normalize(rear)
    let y = SIMD3<Float>(0,1,0)
    let x = simd_cross(y,z)
    return simd_float4x4(columns:(SIMD4(x,0),SIMD4(y,0),SIMD4(z,0),pose.columns.3)).inverse
}

struct RoomPosition {
    private var previous: SIMD3<Float>?
    private var correction = SIMD3<Float>.zero
    private(set) var offset = SIMD3<Float>.zero

    mutating func update(_ position: SIMD3<Float>, reliable: Bool) {
        guard reliable, simd_length_squared(position).isFinite else {
            // The first reliable frame after tracking loss defines a new
            // origin, even if the correction is smaller than the jump limit.
            previous = nil
            return
        }
        // Absorb a discontinuity in the tracking origin, preserving heading and
        // the last displayed location. Ordinary movement remains absolute.
        if previous.map({ simd_distance(position,$0) > 0.18 }) ?? true {
            correction = position - offset
        }
        previous = position
        offset = position - correction
    }
}

// Grab at the aim point without teleporting the window's center to the Move button.
struct WindowDrag {
    private var grab: SIMD2<Float>?
    mutating func place(_ start: SIMD2<Float>, at hit: SIMD2<Float>?) -> SIMD2<Float> {
        guard let hit, abs(hit.x) < 1.8, abs(hit.y) < 1.2 else { return start }
        if grab == nil { grab = start - hit }
        return simd_clamp(hit + (grab ?? .zero), SIMD2(-1.4,-0.8), SIMD2(1.4,0.8))
    }
}

func fingertipRay(_ location: SIMD2<Float>, _ camera: SIMD4<Float>) -> SIMD2<Float> {
    SIMD2((location.x-camera.z)/camera.x, (location.y+camera.w-1)/camera.y)
}
