import SwiftUI
import MetalKit
import ARKit
import GameController
import AVFoundation

enum Action: String {
    case play = "Play", pause = "Pause", back = "−10 s", forward = "+10 s", larger = "Bigger", smaller = "Smaller"
    case space = "Space", clock = "Clock", pin = "Move", release = "Place", center = "Center", exit = "Exit", hide = "Hide"
    case tools = "Layout", film = "Cinema", grid = "Grid", speed = "Speed", show = "Show", caption = "Subs"
    var icon:String {
        switch self {
        case .play:return "play.fill"
        case .pause:return "pause.fill"
        case .back:return "gobackward.10"
        case .forward:return "goforward.10"
        case .larger:return "plus.magnifyingglass"
        case .smaller:return "minus.magnifyingglass"
        case .space:return "globe.americas.fill"
        case .clock:return "clock"
        case .pin:return "arrow.up.and.down.and.arrow.left.and.right"
        case .release:return "pin.fill"
        case .center:return "scope"
        case .exit:return "rectangle.portrait.and.arrow.right"
        case .hide:return "eye.slash"
        case .tools:return "slider.horizontal.3"
        case .film:return "film"
        case .grid:return "grid"
        case .speed:return "speedometer"
        case .show:return "eye"
        case .caption:return "captions.bubble"
        }
    }
}

final class Studio: NSObject, ObservableObject, MTKViewDelegate {
    @Published var lens = Lens.load()
    @Published var space: Space = .orbit
    @Published var format: Format = .flat
    @Published var active = false
    @Published var info = ""
    @Published var alert = ""
    @Published var resume = false
    @Published var pairing = ""
    let tracking = Tracking()
    let cinema = Cinema()
    let pc = DesktopLink()
    var renderer: Renderer?
    var dock = true, layout = false, clock = false, grid = false, moving = false
    var showCaptions = true, hasTexture = false, streaming = false
    var handOn = false
    var actions: [Action] = []
    var focused: Int?
    var lastBar = "", lastSubtitle = "", lastTile = ""
    var lastInput = 0.0, gazeStart = 0.0, lastFrame = 0.0, began = 0.0, lastSave = 0.0
    var stationary = false
    var pointer = SIMD2<Float>.zero
    var held = Set<String>()
    var screen = SIMD2<Float>(0,0.055)
    var widget = SIMD2<Float>(0,0.06)
    var movingClock = false
    var hasNote = false
    var slotY: Float { (cinema.loaded || streaming) && !grid ? -0.402 : -0.22 }
    var barShown:Bool { dock && !moving }
    var requested = false

    override init() {
        super.init()
        tracking.select = { [weak self] in self?.press() }
        tracking.zoom = { [weak self] ratio in
            guard let self, self.active else { return }
            self.lens.scale = min(1.65,max(0.42,self.lens.scale*ratio))
        }
        tracking.interruption = { [weak self] in self?.leave("Camera tracking stopped. Check permissions and try again.") }
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:UIApplication.willResignActiveNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:AVAudioSession.interruptionNotification,object:nil)
    }
    @objc func interrupted() {
        DispatchQueue.main.async { [weak self] in
            self?.requested = false
            self?.leave("")
        }
    }
    func load(_ url:URL) {
        do {
            try cinema.load(url)
            info = cinema.label
            if url.pathExtension.lowercased() != "srt" { format = .flat }
            if !cinema.subtitle.isEmpty { info += "  •  \(cinema.subtitle)" }
        } catch { alert = error.localizedDescription }
    }
    func start(test:Bool = false, live:Bool = false) {
        guard !active else { return }
        let need = !test && (lens.hands || space == .real || lens.mesh)
        if need && AVCaptureDevice.authorizationStatus(for:.video) == .notDetermined {
            AVCaptureDevice.requestAccess(for:.video) { [weak self] _ in
                DispatchQueue.main.async { self?.start(test:test,live:live) }
            }
            return
        }
        let can = AVCaptureDevice.authorizationStatus(for:.video) == .authorized && ARWorldTrackingConfiguration.isSupported
        if need && !can {
            alert = "Allow Camera in Settings, or switch off hand tracking and room mapping and choose Orbit or Void."
            return
        }
        do {
            if renderer == nil { renderer = try Renderer() }
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { alert = error.localizedDescription; return }
        requested = true
        lens.save()
        if live {
            do {
                try pc.connect(pairing) { [weak self] message in self?.leave(message) }
                format = .flat
            } catch { alert = error.localizedDescription; return }
        }
        streaming = live
        grid = test
        clock = !live && !cinema.loaded && !grid
        widget = SIMD2(clock ? 0 : 0.67,0.19)
        screen = SIMD2(0,0.055)
        moving = false
        dock = true
        layout = false
        lastBar = ""
        lastTile = ""
        lastSubtitle = ""
        focused = nil
        hasTexture = false
        let note = UserDefaults.standard.string(forKey:"memo") ?? ""
        hasNote = !test && !live && !note.isEmpty
        if hasNote { renderer?.setImage(Glass.memo(note),7) }
        handOn = !test && lens.hands
        if !live && !test {
            if let img = cinema.still { renderer?.setImage(img,1); hasTexture = true }
            if cinema.video != nil { cinema.play() }
        }
        tracking.twoHands = lens.twoHands
        tracking.stationary = lens.viewer.still
        tracking.lightweight = lens.viewer.economy
        if test { tracking.stop() } else {
            tracking.start(hands:handOn,room:space == .real,mesh:lens.mesh)
        }
        began = CACurrentMediaTime()
        lastFrame = began
        held.removeAll()
        pointer = .zero
        UIApplication.shared.isIdleTimerDisabled = true
        active = true
    }
    func leave(_ message:String = "") {
        guard active else { return }
        active = false
        tracking.stop()
        pc.stop()
        streaming = false
        cinema.player.pause()
        cinema.persist()
        renderer?.reset()
        lens.save()
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        if !message.isEmpty { alert = message }
    }
    func recenter() {
        tracking.center()
        pointer = .zero
        screen = SIMD2(0,0.055)
        widget = SIMD2(cinema.loaded || streaming ? 0.67 : 0,0.19)
        moving = false
        dock = true
        focused = nil
        gazeStart = 0
    }
    func press() {
        let now = CACurrentMediaTime()
        guard active && now-lastInput > 0.26 else { return }
        lastInput = now
        if grid { leave(); return }
        if moving { moving = false; dock = true; return }
        if let i = focused, barShown, actions.indices.contains(i) { run(actions[i]) }
        else { dock.toggle() }
    }
    func run(_ action:Action) {
        switch action {
        case .exit: leave()
        case .play: cinema.play()
        case .pause: cinema.player.pause()
        case .back: cinema.skip(-10)
        case .forward: cinema.skip(10)
        case .larger: lens.scale = min(1.65,lens.scale+0.1)
        case .smaller: lens.scale = max(0.42,lens.scale-0.1)
        case .clock: clock.toggle()
        case .space:
            if tracking.useAR {
                space = space == .orbit ? .dark : (space == .dark ? .real : .orbit)
                tracking.room = space == .real
            } else { space = space == .orbit ? .dark : .orbit }
        case .tools: layout = true
        case .film: layout = false
        case .pin: movingClock = clock; moving = true
        case .release: moving = false
        case .center: recenter()
        case .hide: dock = false
        case .show: dock = true
        case .grid: grid.toggle()
        case .speed:
            cinema.rate = cinema.rate >= 1.5 ? 0.75 : cinema.rate + 0.25
            if cinema.player.rate != 0 { cinema.play() }
            clock = true
        case .caption: showCaptions.toggle()
        }
    }
    func controls(_ delta:Float) {
        guard let pad = GCController.controllers().first?.extendedGamepad else { held.removeAll(); return }
        let joy = SIMD2(pad.leftThumbstick.xAxis.value,pad.leftThumbstick.yAxis.value)
        if simd_length(joy) > 0.16 { pointer = simd_clamp(pointer+joy*delta*0.92,SIMD2(repeating:-0.59),SIMD2(repeating:0.59)) }
        func edge(_ button:GCControllerButtonInput?,_ name:String,_ f:()->Void) {
            if button?.isPressed == true {
                if held.insert(name).inserted { f() }
            } else { held.remove(name) }
        }
        edge(pad.buttonA,"a"){ press() }
        edge(pad.buttonB,"b"){ moving = false; dock.toggle() }
        edge(pad.buttonY,"y"){ recenter() }
        edge(pad.buttonX,"x"){ if cinema.video != nil && !streaming { run(cinema.player.rate > 0 ? .pause : .play) } }
        edge(pad.buttonMenu,"m"){ leave() }
        edge(pad.leftShoulder,"l"){ run(.smaller) }
        edge(pad.rightShoulder,"r"){ run(.larger) }
    }
    func updateDock(_ hit:SIMD2<Float>,now:Double) -> Float {
        if moving {
            let next = simd_clamp(hit,SIMD2(-1.4,-0.8),SIMD2(1.4,0.8))
            if movingClock { widget = next } else { screen = next }
        }
        if grid { actions = [.center,.exit] }
        else if layout { actions = [.smaller,.larger,.pin,.clock,.space,.center,.film] }
        else if cinema.video != nil && !streaming {
            actions = [.back,cinema.player.rate > 0 ? .pause : .play,.forward,.speed,.caption,.tools,.exit]
        } else { actions = [.space,.clock,.tools,.center,.hide,.exit] }
        let index = barShown ? aimSlot(x:hit.x,y:hit.y-slotY,count:actions.count) : nil
        var progress:Float = 0
        if focused != index { focused = index; gazeStart = now; stationary = false }
        if let i = index, lens.dwell && !stationary && gazeStart > 0 && actions[i] != .pin {
            progress = min(1,Float((now-gazeStart)/1.5))
            if progress >= 1 { stationary = true; press() }
        }
        let key = actions.map(\.rawValue).joined() + String(index ?? -1)
        if key != lastBar { lastBar = key; renderer?.setImage(Glass.dock(actions,index),2) }
        return progress
    }
    func updateGlass(now:Double) {
        if clock {
            let time = Date().formatted(date:.omitted,time:.shortened)
            let playback = cinema.video != nil && !streaming
            let line = playback ? clockTime(cinema.elapsed) : time
            let msg = playback ? "\(clockTime(cinema.duration))   ·   \(cinema.rate)×" : (tracking.hasDepth ? "Depth active" : Date().formatted(date:.complete,time:.omitted))
            let title = playback ? "Cinema" : "Cozzy   /   \(space.rawValue)"
            let stamp = title+msg+line
            if stamp != lastTile { renderer?.setImage(Glass.tile(title,line,msg),3); lastTile = stamp }
        }
        let word = !streaming && !grid && showCaptions ? cinema.words() : ""
        if word != lastSubtitle {
            lastSubtitle = word
            if !word.isEmpty { renderer?.setImage(Glass.captions(word),6) }
        }
        if now-lastSave > 10 { lastSave = now; cinema.persist() }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard active, let renderer, view.drawableSize.height > 0 else { return }
        let now = CACurrentMediaTime()
        let heat = ProcessInfo.processInfo.thermalState
        if heat == .serious || heat == .critical { leave("Session paused. Let the phone cool before continuing."); return }
        if now-began > 1200 { leave("Time for a break. Remove the headset and rest."); return }
        if cinema.player.currentItem?.status == .failed && !streaming && !grid {
            let msg = cinema.player.currentItem?.error?.localizedDescription ?? "Unsupported video."
            leave(msg); return
        }
        let scale: CGFloat = grid ? 0.9 : (heat == .fair ? 0.64 : (lens.viewer.economy ? 0.78 : 0.9))
        let size = viewport((view.window?.screen ?? UIScreen.main).nativeBounds.size,scale:scale)
        if view.drawableSize != size { view.drawableSize = size }
        controls(Float(min(0.05,now-lastFrame)))
        lastFrame = now
        guard active else { return }
        if !grid { tracking.update() }
        if tracking.useAR && !tracking.ready && now-began > 4 && (tracking.room || lens.mesh) {
            leave("The camera stopped updating. Remove the headset and check the camera."); return
        }
        let m = tracking.transform
        func axis(_ a: SIMD4<Float>,_ w:Float) -> SIMD4<Float> { SIMD4(a.x,a.y,a.z,w) }
        let ray = m.columns.0*pointer.x + m.columns.1*pointer.y - m.columns.2
        let o = m.columns.3
        let dist = lens.distance
        let h = (dist+o.z)/max(0.001,-ray.z)
        let hit = ray.z < 0 && h > 0 ? SIMD2(o.x+ray.x*h,o.y+ray.y*h)/dist : SIMD2(repeating:Float(2))
        let progress:Float = grid ? 0 : updateDock(hit,now:now)
        guard active else { return }
        if !grid { updateGlass(now:now) }
        if streaming {
            if let frame = pc.consume() { renderer.setImage(frame,1); hasTexture = true }
            if now-pc.last > 6 { leave("No desktop frames received. Check the PC stream and Wi-Fi."); return }
        } else if !grid && cinema.tick(renderer:renderer) { hasTexture = true }
        var environment: Float = space == .orbit ? 0 : 1
        var intrinsics = SIMD4<Float>.zero
        if tracking.room, tracking.ready, let frame = tracking.camera {
            let img = frame.capturedImage
            if CVPixelBufferGetPlaneCount(img) == 2 && renderer.use(img,4,.r8Unorm) && renderer.use(img,5,.rg8Unorm,1) {
                let k = frame.camera.intrinsics
                let w = Float(CVPixelBufferGetWidth(img)), h = Float(CVPixelBufferGetHeight(img))
                intrinsics = SIMD4(k[0].x/w,k[1].y/h,k[2].x/w,k[2].y/h)
                environment = 2
            }
        }
        let f = streaming ? Format.flat : format
        let index = Float(Format.allCases.firstIndex(of:f) ?? 0)
        let aspect = streaming ? pc.aspect : cinema.aspect * (f == .side ? 0.5 : (f == .top ? 2 : 1))
        let width = min(0.52,0.29*aspect)*lens.scale
        let split = grid || lens.stereo
        let ratio = Float(size.width) / Float(size.height)
        guard ratio.isFinite && ratio > 0 else { return }
        let nativeSize = (view.window?.screen ?? UIScreen.main).nativeBounds.size
        let wide = Float(max(nativeSize.width,nativeSize.height))
        let short = Float(min(nativeSize.width,nativeSize.height))
        let physical = lens.viewer.parameters(aspect:wide / max(Float(1),short))
        // No added stereo offset for paired movie frames or camera passthrough.
        let baseline:Float = (lens.viewer.matched || grid || tracking.room || f == .side || f == .top) ? 0 : lens.ipd/2000
        let warp = lens.viewer.warp
        let p: [SIMD4<Float>] = [
            axis(m.columns.0,ratio),axis(m.columns.1,0.81),axis(-m.columns.2,baseline),
            axis(o,split ? 1:0),SIMD4(warp.x,warp.y,0,lens.darken),
            SIMD4(screen.x,screen.y,dist,width),SIMD4(environment,hasTexture ? 1:0,index,max(aspect,0.05)),
            SIMD4(clock ? 1:0,lastSubtitle.isEmpty ? 0:1,barShown ? Float(actions.count)*0.0745:0,slotY),
            SIMD4(widget.x,widget.y,dock || moving ? 1:0,now-tracking.lastHand < 0.25 ? 1:0),
            intrinsics,SIMD4(pointer.x,pointer.y,progress,grid ? 1:0),
            SIMD4(hasNote ? 1:0,cinema.loaded ? -0.86 : -0.61,0.06,0),lens.viewer.centers(),physical]
        renderer.draw(view,p)
    }
}

