import UIKit
import MetalKit
import GameController

final class Workspace {
    var layout = Placement()
    var surface = Surface.none
    var keys: [PadItem] = []
    var highlight: Int?
    var dirty = true, numbers = false
    var note = "", sceneName = ""
    var round = StarRound()
    var pen = 0, strokes: [Stroke] = []
    var redraw = false, drawing = false
    var spin = true, shape = 0
    var angles = Point2(0.48,0.32), radius: Float = 0.135
    var photos: [UIImage] = []
    var photoIndex = 0
    var photo = false, wrapPhoto = false
    var photoAspect:Float {
        guard photos.indices.contains(photoIndex) else { return 1 }
        let size = photos[photoIndex].size
        return Float(size.width / max(size.height,1))
    }
    var movingPanel: Panel?
    var drag = WindowDrag()
    var returned: [Panel:Point2] = [:]
    var lastTap: (Panel,Double)?
    var grabAt = Point2.zero, spinAt = Point2.zero
    var lastPose = 0.0, controllerUntil = 0.0, heldSince = 0.0
    var handPoint: Point2?
    var pointerDown = false
    var poseCommand: PoseSign?
    var pendingPinch = false
    let fingers = UserDefaults.standard.object(forKey:"useFinger") as? Bool ?? true
    let bones = UserDefaults.standard.object(forKey:"showBones") as? Bool ?? true
    var ringBasis = matrix_identity_float4x4
    var lastHit = Point2.zero
    var lastKey: (Int,Double)?
    var lastSlot: (Int,Double)?
    var hoverSince = 0.0, fired = false
    var lastDraw = 0.0
    var handVisible = false
    var panelSize = Point2.zero
    var photoSize:Point2 {
        let w = min(0.41,0.21*photoAspect)*(layout.sizes[.photo] ?? 1)
        return Point2(w,w/max(photoAspect,0.01))
    }
    var isRing:Bool { surface == .ring || surface == .more }
    var dim:Float = 0
    var blend:Float = 0
    var inkActive = false
    var hint = "", hintUntil = 0.0
    func tell(_ text:String) {
        hint = text
        hintUntil = CACurrentMediaTime()+2.2
    }
    func set(_ next:Surface) {
        surface = next
        keys = Pads.items(next,numbers:numbers)
        dirty = true
        highlight = nil
        lastKey = nil
        lastSlot = nil
        movingPanel = nil
        pointerDown = false
        inkActive = false
        drawing = false
        fired = false
    }
    func updatePhoto(_ renderer:Renderer?) {
        if photos.indices.contains(photoIndex) {
            renderer?.setImage(photos[photoIndex],12)
            photo = true
            dirty = true
        }
    }
}

extension Studio {
    var hasMain:Bool { cinema.loaded || streaming }
    func location(_ id:Panel) -> Point2 {
        if let p = ui.layout.centers[id] { return p }
        switch id {
        case .time: return Point2(hasMain || ui.photo ? 0.67 : 0,0.19)
        case .movie: return Point2(0,0.055)
        case .note: return Point2(hasMain ? -0.86 : -0.61,0.06)
        case .photo: return Point2(0,0.065)
        }
    }
    func placePanel(_ id:Panel,_ p:Point2) {
        ui.layout.centers[id] = p
        if id == .movie { screen = p }
        if id == .time { widget = p }
    }
    func focusPanel(_ id:Panel) {
        if let restore = ui.returned.removeValue(forKey:id) { placePanel(id,restore) }
        else {
            ui.returned[id] = location(id)
            placePanel(id,Point2(0,0.055))
        }
    }
    func panelAt(_ hit:Point2) -> Panel? {
        func inside(_ id:Panel,_ half:Point2) -> Bool {
            let diff = hit-location(id)
            return abs(diff.x) < half.x && abs(diff.y) < half.y
        }
        if ui.photo && !ui.wrapPhoto && inside(.photo,ui.photoSize) { return .photo }
        if clock && inside(.time,Point2(0.245,0.152)*(ui.layout.sizes[.time] ?? 1)) { return .time }
        if hasNote && inside(.note,Point2(0.26,0.20)*(ui.layout.sizes[.note] ?? 1)) { return .note }
        if hasTexture && inside(.movie,ui.panelSize) { return .movie }
        return nil
    }
    func show(_ next:Surface) {
        if next == .ring || next == .more {
            ui.ringBasis = tracking.transform
            ui.ringBasis.columns.3 = SIMD4(0,0,0,1)
        }
        if next == .game { ui.round.restart(CACurrentMediaTime()) }
        if next == .gallery {
            guard !ui.photos.isEmpty else { openHandheld(.media); return }
            ui.updatePhoto(renderer)
        }
        ui.set(next)
        moving = false
        focused = nil
        stationary = true
        dock = true
    }
    func loadPhotos(_ urls:[URL]) throws {
        guard (1...8).contains(urls.count) else { throw RenderError(message:"Choose 1 to 8 photos.") }
        let images:[UIImage] = try urls.map { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:2048] as CFDictionary) else {
                throw RenderError(message:"Could not read \(url.lastPathComponent).")
            }
            return UIImage(cgImage:cg)
        }
        ui.photos = images
        ui.photoIndex = 0
        ui.wrapPhoto = false
        photoCount = images.count
        showAlbum = true
    }
    func beginWorkspace() {
        let photos = ui.photos, index = ui.photoIndex
        ui = Workspace()
        ui.photos = photos
        ui.photoIndex = index
        ui.layout = Placement.load(movie:hasMain)
        ui.note = UserDefaults.standard.string(forKey:"memo") ?? ""
        ui.sceneName = space.rawValue
        if !practice && !grid {
            ui.blend = ui.layout.immersive
            if showAlbum && !streaming && !photos.isEmpty {
                show(.gallery)
                showAlbum = false
            }
            clock = ui.layout.rememberClock ?? (!hasMain && !ui.photo)
            screen = location(.movie)
            widget = location(.time)
        }
    }
    func resizeActive(_ amount:Float) {
        if ui.surface == .solid { ui.radius = max(0.06,min(0.225,ui.radius*amount)); return }
        let item: Panel = ui.movingPanel ?? (ui.surface == .gallery ? .photo : (panelAt(ui.lastHit) ?? (hasMain ? .movie : .time)))
        if item == .movie { lens.scale = max(0.42,min(1.65,lens.scale*amount)) }
        else { ui.layout.resize(item,by:amount) }
    }
    func command(_ key:String) {
        let now = CACurrentMediaTime()
        ui.dirty = true
        if ui.surface == .keyboard {
            switch key {
            case "123","ABC": ui.numbers.toggle(); ui.set(.keyboard); return
            case "Erase": if !ui.note.isEmpty { ui.note.removeLast() }
            case "Done":
                if hasNote { placePanel(.note,Point2(-0.31,0.04)) }
                show(.none)
                return
            default: if ui.note.count < 180 { ui.note += key == "Space" ? " " : key }
            }
            hasNote = !ui.note.isEmpty
            UserDefaults.standard.set(ui.note,forKey:"memo")
            if hasNote { renderer?.setImage(Glass.memo(ui.note),7) }
            return
        }
        switch key {
        case "Close","Done": show(.none)
        case "More" where ui.surface == .ring: show(.more)
        case "Back","Apps": show(.ring)
        case "Cinema": show(.theater)
        case "Photos": show(.gallery)
        case "Keys": show(.keyboard)
        case "Draw": show(.ink)
        case "Objects": show(.solid)
        case "Play": show(.game)
        case "YouTube": openHandheld(.youtube)
        case "Anime": openHandheld(.anime)
        case "Library": openHandheld(.media)
        case "Web": openHandheld(.browser)
        case "Hands": openHandheld(.hands)
        case "PC": openHandheld(.desktop)
        case "Note":
            if ui.note.isEmpty { show(.keyboard) }
            else {
                hasNote.toggle()
                if hasNote { renderer?.setImage(Glass.memo(ui.note),7) }
                show(.none)
            }
        case "Clock": run(.clock); show(.none)
        case "Space": run(.space); show(.none)
        case "Center": recenter(); show(.none)
        case "Reset":
            ui.layout = Placement()
            ui.returned = [:]
            screen = location(.movie)
            widget = location(.time)
            clock = !hasMain
            lens.scale = 1
            recenter()
            show(.none)
        case "Exit": leave()
        case "Color": ui.pen = (ui.pen+1)%5
        case "Undo": if !ui.strokes.isEmpty { ui.strokes.removeLast(); ui.redraw = true }
        case "Clear": ui.strokes.removeAll(); ui.redraw = true
        case "Spin": ui.spin.toggle()
        case "Shape": ui.shape = (ui.shape+1)%2
        case "−": resizeActive(0.86)
        case "+": resizeActive(1.16)
        case "Switch","Restart": ui.round.restart(now,change:key == "Switch")
        case "Previous","Next":
            let n = ui.photos.count
            if n > 0 {
                ui.photoIndex = (ui.photoIndex+n+(key == "Next" ? 1 : -1))%n
                ui.updatePhoto(renderer)
            }
        case "Expand": ui.wrapPhoto.toggle()
        case "Hide": ui.photo = false; ui.wrapPhoto = false; show(.none)
        case "Room","Void","Orbit":
            if key == "Room" && !tracking.useAR { ui.tell("Enable camera in Hands"); return }
            space = key == "Room" ? .real : (key == "Orbit" ? .orbit : .dark)
            tracking.room = space == .real
            ui.layout.immersive = 0
            ui.sceneName = space.rawValue
        case "Sunset": ui.layout.immersive = 1
        case "Less": ui.layout.immersive = max(0,ui.layout.immersive-0.2)
        case "More": ui.layout.immersive = min(1,ui.layout.immersive+0.2)
        case "Dim": ui.layout.dim.toggle()
        case "Focus":
            if hasMain { focusPanel(.movie); clock = false; hasNote = false; ui.photo = false }
            else if ui.photo { focusPanel(.photo) }
            else { focusPanel(.time); clock = true }
            show(.none)
            dock = false
        default: break
        }
    }

    func preparePointer(_ now:Double) {
        let seen = handOn && tracking.ready && !tracking.samples.isEmpty && now-tracking.lastHand < 0.26
        if seen && ui.bones && (dock || moving || practice) && tracking.lastHand != ui.lastPose {
            ui.lastPose = tracking.lastHand
            renderer?.setImage(Glass.skeleton(tracking.samples),11)
        }
        ui.handVisible = seen && ui.bones && (dock || moving || practice)
        if !practice && !grid && ui.fingers && now > ui.controllerUntil {
            if seen, let pt = tracking.samples.first?.joints[8], tracking.samples.first?.sign != .fist {
                let clipped = simd_clamp(pt,Point2(repeating:-0.66),Point2(repeating:0.66))
                let old = ui.handPoint ?? clipped
                // Retain the highlighted button through the brief closing motion.
                let freeze = tracking.closing && (ui.highlight != nil || focused != nil)
                let next = freeze ? old : old + (clipped-old)*0.54
                ui.handPoint = next
                pointer = next
            } else if ui.handPoint != nil { ui.handPoint = nil; pointer = .zero }
        }
        if !practice, let sign = ui.poseCommand {
            ui.poseCommand = nil
            ui.pendingPinch = false
            if sign == .palm { show(.ring) }
            if sign == .fist { show(.none); dock = false }
        }
    }
    func toolPoint(_ point:Point2,ray:SIMD4<Float>) -> Point2 {
        guard ui.isRing else { return point }
        let relative = ui.ringBasis.transpose * ray
        return relative.z < -0.05 ? Point2(relative.x,relative.y) / -relative.z : Point2(repeating:2)
    }
    func pickTool(_ now:Double, pinch:Bool) {
        if let i = ui.highlight ?? (ui.lastKey.flatMap { now-$0.1 < 0.13 ? $0.0 : nil }), ui.keys.indices.contains(i) {
            command(ui.keys[i].label)
            return
        }
        let hit = ui.lastHit
        switch ui.surface {
        case .solid:
            if pinch {
                ui.spin = false
                ui.pointerDown = true
                ui.grabAt = hit
                ui.spinAt = ui.angles
            } else { ui.angles += Point2(0.4,0.25) }
        case .ink:
            if pinch { ui.pointerDown = true; ui.drawing = true }
            else { ui.inkActive.toggle(); ui.drawing = ui.inkActive }
            if ui.drawing {
                if ui.strokes.count >= 64 { ui.strokes.removeFirst() }
                ui.strokes.append(Stroke(color:ui.pen,path:[]))
            }
        case .game: ui.round.score(hit,at:now); ui.dirty = true
        case .none,.gallery:
            if pinch, let panel = panelAt(hit) {
                if let last = ui.lastTap, last.0 == panel, now-last.1 < 0.55 {
                    focusPanel(panel)
                    ui.lastTap = nil
                    ui.movingPanel = nil
                    return
                }
                ui.lastTap = (panel,now)
                ui.movingPanel = panel
                ui.drag = WindowDrag()
                ui.grabAt = hit
                ui.pointerDown = true
                ui.heldSince = now
                _ = ui.drag.place(location(panel),at:hit)
            } else if ui.surface == .none { dock.toggle() }
        default: break
        }
    }
    func handleWorkspace(_ hit:Point2,ray:SIMD4<Float>,now:Double,dt:Float) {
        ui.lastHit = hit
        ui.blend += (ui.layout.immersive-ui.blend)*min(1,dt*4)
        let dimming = ui.layout.dim && (streaming || (cinema.video != nil && cinema.player.rate > 0))
        ui.dim += ((dimming ? Float(0.57) : 0)-ui.dim)*min(1,dt*4)
        if ui.surface != .none {
            let point = toolPoint(hit,ray:ray)
            let i = ui.keys.firstIndex { $0.contains(point) }
            if ui.highlight != i {
                ui.highlight = i
                ui.dirty = true
                ui.hoverSince = now
                ui.fired = false
            }
            if let i {
                ui.lastKey = (i,now)
                if lens.dwell && !ui.fired && now-ui.hoverSince > 1.35 && !ui.pointerDown && !ui.pendingPinch {
                    ui.fired = true
                    pickTool(now,pinch:false)
                }
            }
        }
        guard active else { return }
        if ui.pendingPinch {
            ui.pendingPinch = false
            if now-lastInput > 0.20 {
                if moving { moving = false; dock = true }
                else if ui.surface == .none, dock,
                        let i = focused ?? (ui.lastSlot.flatMap { now-$0.1 < 0.13 ? $0.0 : nil }),actions.indices.contains(i) {
                    run(actions[i])
                } else { pickTool(now,pinch:true) }
                lastInput = now
            }
        }
        guard active else { return }
        let heldPinch = tracking.usablePinch && now-tracking.lastHand < 0.22 && tracking.tips != nil
        if ui.pointerDown && !heldPinch {
            ui.pointerDown = false
            ui.movingPanel = nil
            ui.drawing = false
        }
        if ui.pointerDown && heldPinch && abs(hit.x)<1.7 && abs(hit.y)<1.1 {
            if let panel = ui.movingPanel, now-ui.heldSince > 0.16, simd_distance(ui.grabAt,hit) > 0.018 {
                placePanel(panel,ui.drag.place(location(panel),at:hit))
                ui.returned[panel] = nil
                ui.lastTap = nil
            }
            if ui.surface == .solid { ui.angles = ui.spinAt + (hit-ui.grabAt)*5 }
        }
        if ui.surface == .solid && ui.spin { ui.angles.x += 0.62*dt }
        if ui.surface == .game {
            let before = ui.round.remaining, points = ui.round.points
            ui.round.update(now)
            if !ui.round.beat && ui.handPoint != nil && !tracking.pinched { ui.round.score(hit,at:now) }
            if before != ui.round.remaining || points != ui.round.points || now-ui.round.burst < Double(dt)+0.001 { ui.dirty = true }
        }
        if ui.surface == .ink && ui.drawing && abs(hit.x)<0.87 && abs(hit.y)<0.86 && ui.highlight == nil {
            let i = ui.strokes.count-1
            if i >= 0 && ui.strokes[i].path.count < 480 && simd_distance(ui.strokes[i].path.last ?? Point2(repeating:2),hit) > 0.004 {
                ui.strokes[i].path.append(hit)
                ui.redraw = true
            }
        }
        if ui.redraw && now-ui.lastDraw > 0.045 {
            ui.redraw = false
            ui.lastDraw = now
            if !ui.strokes.isEmpty { renderer?.setImage(Glass.sketch(ui.strokes),10) }
        }
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--skeleton") {
            ui.handVisible = true
        }
        #endif
        if ui.dirty && ui.surface != .none {
            ui.dirty = false
            renderer?.setImage(Glass.panel(ui),9)
        }
    }
}

#if targetEnvironment(simulator)
extension Studio {
    // Exercise the same selection dispatch used by the controller and pinch callbacks.
    func checkWorkspace() {
        let memo = ui.note
        let start = widget
        let eyeCenters = lens.viewer.centers()
        let warp = lens.viewer.warp
        func tap(_ label:String) {
            guard let i = ui.keys.firstIndex(where: { $0.label == label }) else { fatalError(label) }
            ui.highlight = i
            pickTool(CACurrentMediaTime(),pinch:true)
        }
        show(.ring)
        tap("Keys")
        tap("A")
        tap("123")
        tap("7")
        precondition(ui.note == memo+"A7")
        tap("Erase")
        tap("Erase")
        tap("Done")
        precondition(ui.note == memo && !hasNote)
        show(.ring)
        tap("Play")
        tap("Switch")
        precondition(ui.round.beat)
        tap("Done")
        show(.ring)
        tap("Objects")
        tap("Shape")
        tap("+")
        precondition(ui.radius > 0.135 && ui.shape == 1)
        tap("Done")
        show(.ring)
        tap("Cinema")
        tap("Sunset")
        precondition(ui.layout.immersive == 1)
        tap("Orbit")
        tap("Done")
        ui.lastHit = start
        pickTool(10,pinch:true)
        pickTool(10.35,pinch:true)
        precondition(widget == Point2(0,0.055))
        focusPanel(.time)
        precondition(widget == start)
        show(.ring)
        tap("More")
        tap("Reset")
        precondition(lens.viewer.centers() == eyeCenters && lens.viewer.warp == warp)
        show(.ring)
        let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        try? "PASS controls, notes, game modes, objects, cinema, double pinch, alignment".write(to:dir.appendingPathComponent("workspace-result"),atomically:true,encoding:.utf8)
    }
}
#endif
