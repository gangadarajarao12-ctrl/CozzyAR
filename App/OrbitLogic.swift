import Foundation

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

struct Lens: Codable {
    var twoHands = false
    var ipd: Float = 63
    var offset: Float = 0
    var shift: Float = 0
    var bend: Float = 0.16
    var fov: Float = 78
    var scale: Float = 1
    var stereo = true
    var hands = true
    var dwell = false
    var mesh = false
    var darken: Float = 0.22
    var distance: Float = 1.85
    static func load() -> Lens {
        guard let data = UserDefaults.standard.data(forKey: "optics"),
              let saved = try? JSONDecoder().decode(Lens.self, from: data) else { return Lens() }
        return saved
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "optics") }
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
