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
    /// Read only. The new app never rewrites the saved eye settings.
    static func load() -> Lens {
        if let data = UserDefaults.standard.data(forKey:"optics.v2"),
           let saved = try? JSONDecoder().decode(Lens.self,from:data) { return saved }
        return Lens()
    }
}
