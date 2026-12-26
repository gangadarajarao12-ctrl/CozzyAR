import Foundation

// The accepted v0.4 eye model. Copied unchanged from App/OrbitLogic.swift.
// The saved settings live under "optics.v2" and must keep decoding exactly.

func viewport(_ native:CGSize,scale:CGFloat) -> CGSize {
    guard native.width.isFinite, native.height.isFinite, min(native.width,native.height) >= 100,
          scale.isFinite, scale >= 0.25 else { return CGSize(width:1200,height:600) }
    let longSide: CGFloat = max(native.width,native.height) * scale
    let shortSide: CGFloat = min(native.width,native.height) * scale
    let evenWidth: CGFloat = (longSide * CGFloat(0.5)).rounded(.down) * CGFloat(2)
    return CGSize(width:evenWidth,height:shortSide.rounded(.down))
}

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

    mutating func clamp() {
        separation = min(76,max(54,separation))
        focal = min(60,max(35,focal))
        strength = min(1.4,max(0,strength))
        inset = min(6,max(0,inset))
        leftX = min(8,max(-8,leftX))
        leftY = min(8,max(-8,leftY))
        rightX = min(8,max(-8,rightX))
        rightY = min(8,max(-8,rightY))
    }
}

struct Lens: Codable, Equatable {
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

    mutating func clamp() {
        viewer.clamp()
        ipd = min(75,max(55,ipd))
        scale = min(1.5,max(0.6,scale))
        darken = min(1,max(0,darken))
        distance = min(3.5,max(0.8,distance))
    }

    mutating func nudge(sepDelta:Float = 0,focalDelta:Float = 0,warpDelta:Float = 0) {
        clamp()
        viewer.separation += sepDelta
        viewer.focal += focalDelta
        viewer.strength += warpDelta
        clamp()
    }

    static func load() -> Lens {
        if let data = UserDefaults.standard.data(forKey:"optics.v2"),
           var saved = try? JSONDecoder().decode(Lens.self,from:data) {
            saved.clamp()
            return saved
        }
        return Lens()
    }

    static func save(_ lens:Lens) {
        var clean = lens
        clean.clamp()
        if let data = try? JSONEncoder().encode(clean) {
            UserDefaults.standard.set(data,forKey:"optics.v2")
        }
    }
}

extension Viewer: Equatable {}
