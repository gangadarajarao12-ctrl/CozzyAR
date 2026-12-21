import SwiftUI
import MetalKit
import ARKit
import GameController
import AVFoundation

enum Action: String {
    case drive = "Control", arrange = "Arrange", pcKeys = "Type", pageUp = "Up", pageDown = "Down", rightClick = "Right", pcDrag = "Drag"
    case play = "Play", pause = "Pause", back = "−10 s", forward = "+10 s", larger = "Bigger", smaller = "Smaller"
    case space = "Space", clock = "Clock", pin = "Move", release = "Place", center = "Center", exit = "Exit", hide = "Hide"
    case tools = "Layout", film = "Cinema", grid = "Grid", speed = "Speed", show = "Show", caption = "Subs"
    case apps = "Apps", youtube = "YouTube", anime = "Anime", library = "Library", web = "Web"
    case pc = "PC", hands = "Hands", closeApps = "Back"
    var icon:String {
        switch self {
        case .drive:return "cursorarrow"
        case .arrange:return "rectangle.dashed"
        case .pcKeys:return "keyboard"
        case .pageUp:return "arrow.up"
        case .pageDown:return "arrow.down"
        case .rightClick:return "computermouse"
        case .pcDrag:return "hand.draw"
        case .apps:return "square.grid.2x2.fill"
        case .youtube:return "play.rectangle.fill"
        case .anime:return "sparkles.tv"
        case .library:return "folder.fill"
        case .web:return "safari.fill"
        case .pc:return "display"
        case .hands:return "hand.raised.fill"
        case .closeApps:return "chevron.backward"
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
    @Published var photoCount = 0
    var perf = Performance()
    var webLaunch:Menu?
    var browser:WebDesk?
    weak var stage:MTKView?
    var remote = RemoteControl()
    var showAlbum = false
    var ui = Workspace()
    @Published var pairing = ""
    let tracking = Tracking()
    let cinema = Cinema()
    let pc = DesktopLink()
    var renderer: Renderer?
    var dock = true, layout = false, clock = false, grid = false, moving = false
    var showCaptions = true, hasTexture = false, streaming = false
    var handOn = false, practice = false, apps = false
    var nextMenu: Menu?
    var drag = WindowDrag()
    var statusKey = ""
    var lastPinch = -10.0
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
    var barShown:Bool { dock && !moving && ui.surface == .none }
    var requested = false

    var overrideScene = false
    private var gate = FrameGate()
    private var exposure = -1.0
    private var cover:UILabel?
    private var intervals = Timings(), frameAge = Timings(), commandAge = Timings()
    private var lastShown = 0.0
    private var stalls = 0
    private var report = false

    func cancelGesture() {
        releaseRemote()
        browser?.cancelGesture()
        ui.latched = nil
        ui.pendingPinch = false
        ui.poseCommand = nil
        ui.movingPanel = nil
        ui.lastTap = nil
        ui.pointerDown = false
        ui.drawing = false
        ui.highlight = nil
        ui.handPoint = nil
        ui.lastKey = nil
        ui.lastSlot = nil
        focused = nil
        gazeStart = 0
    }
    private func cameraLive(_ view:MTKView, _ now:Double, _ stamp:Double?) -> Bool {
        guard tracking.useAR else { return true }
        if tracking.ready, stamp == exposure { return cover == nil }
        if let stamp { exposure = stamp }
        switch gate.step(fresh:tracking.ready,now:now) {
        case .expired:
            leave("Camera stopped updating. Check the rear camera and light before restarting.")
            return false
        case .waiting:
            if cover == nil {
                tracking.setPaused(true)
                if now-began > 0.5 { stalls += 1 }
                let label = UILabel(frame:view.bounds)
                label.backgroundColor = .black
                label.textColor = .white
                label.textAlignment = .center
                label.text = "Camera paused     •     Hold to exit"
                label.isUserInteractionEnabled = true
                view.addSubview(label)
                cover = label
            }
            if GCController.controllers().first?.extendedGamepad?.buttonMenu.isPressed == true { leave() }
            return false
        case .live:
            tracking.setPaused(false)
            cover?.removeFromSuperview()
            cover = nil
            return true
        }
    }
    private func recordExit(_ message:String) {
        let d = UserDefaults.standard
        let reason:String
        if message.isEmpty { reason = "Closed normally" }
        else if message.hasPrefix("Camera") { reason = "Camera unavailable" }
        else if message.hasPrefix("Audio") { reason = "Audio interruption" }
        else if message.hasPrefix("App") { reason = "App inactive" }
        else if message.contains("cool") { reason = "Temperature" }
        else if message.contains("break") { reason = "Break reminder" }
        else { reason = streaming ? "PC connection" : "Playback or display error" }
        d.set(reason,forKey:"lastExit6")
        guard report else { return }
        let text = """
        Median / 95th / 99th percentile (samples)
        Metal frame interval   \(intervals.summary)
        Exposure to display   \(frameAge.summary)
        Vision work   \(tracking.visionDuration.summary)
        Exposure to hand result   \(tracking.scanDelay.summary)
        Exposure to pinch   \(commandAge.summary)
        PC decode   \(pc.decodeTimes.summary)
        Scans \(tracking.scans) · no match \(tracking.lost) · stale \(tracking.stale) · busy \(tracking.busySkips)
        Hand changes \(tracking.swaps) · camera stalls \(stalls) · limited \(tracking.limitedCount)
        GPU skips \(renderer?.skipped ?? 0) · PC skips \(pc.skips)
        Turn peak \(Int(tracking.peakTurn))° · ending yaw \(Int(tracking.heading))°
        """
        d.set(text,forKey:"timing6")
    }
    override init() {
        super.init()
        tracking.cancelInput = { [weak self] in self?.cancelGesture() }
        tracking.select = { [weak self] in
            guard let self, self.active else { return }
            self.lastPinch = CACurrentMediaTime()
            if self.report { self.commandAge.add(self.lastPinch-self.tracking.lastHand) }
            if !self.practice { self.ui.pendingPinch = true }
        }
        tracking.signalPose = { [weak self] sign in self?.ui.poseCommand = sign }
        tracking.zoom = { [weak self] ratio in
            guard let self, self.active, !self.practice, self.browser == nil else { return }
            if ratio != 1 { self.resizeActive(ratio) }
        }
        tracking.interruption = { [weak self] in self?.leave("Camera tracking stopped. Check permissions and try again.") }
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:UIApplication.willResignActiveNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:AVAudioSession.interruptionNotification,object:nil)
    }
    @objc func interrupted(_ notification:Notification) {
        let audio = notification.name == AVAudioSession.interruptionNotification
        if audio && notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue { return }
        DispatchQueue.main.async { [weak self] in
            self?.requested = false
            self?.leave(audio ? "Audio interrupted. Reopen when ready." : "App became inactive. Reopen when seated.")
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
    func start(test:Bool = false, live:Bool = false, check:Bool = false, launcher:Bool = false) {
        guard !active else { return }
        if check || test || live || launcher { webLaunch = nil }
        let need = !test && (check || lens.hands || space == .real || lens.mesh)
        if need && AVCaptureDevice.authorizationStatus(for:.video) == .notDetermined {
            AVCaptureDevice.requestAccess(for:.video) { [weak self] _ in
                DispatchQueue.main.async { self?.start(test:test,live:live,check:check,launcher:launcher) }
            }
            return
        }
        let can = AVCaptureDevice.authorizationStatus(for:.video) == .authorized && ARWorldTrackingConfiguration.isSupported
        if need && !can {
            webLaunch = nil
            alert = "Allow Camera in Settings, or switch off hand tracking and room mapping and choose Orbit or Void."
            return
        }
        do {
            if renderer == nil { renderer = try Renderer() }
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { alert = error.localizedDescription; return }
        perf = Performance()
        remote = RemoteControl()
        requested = true
        lens.save()
        if live {
            do {
                try pc.connect(pairing) { [weak self] message in self?.leave(message) }
                format = .flat
            } catch { alert = error.localizedDescription; return }
        }
        apps = false
        practice = check
        lastPinch = -10
        statusKey = ""
        stationary = false
        gazeStart = 0
        streaming = live
        grid = test
        clock = !check && !live && !cinema.loaded && !grid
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
        hasNote = !check && !test && !live && !note.isEmpty
        if hasNote { renderer?.setImage(Glass.memo(note),7) }
        handOn = !test && (check || lens.hands)
        if !live && !test && !check {
            if let img = cinema.still { renderer?.setImage(img,1); hasTexture = true }
            if cinema.video != nil { cinema.play() }
        }
        beginWorkspace()
        if launcher { show(.ring) }
        tracking.coaching = check
        tracking.twoHands = !check && lens.twoHands
        tracking.stationary = lens.viewer.still

        if test { tracking.stop() } else {
            tracking.start(hands:handOn,room:check || ui.cover < 1,mesh:!check && lens.mesh)
        }
        began = CACurrentMediaTime()
        gate = FrameGate()
        stalls = 0
        exposure = -1
        lastShown = 0
        intervals = Timings()
        commandAge = Timings()
        frameAge = Timings()
        report = UserDefaults.standard.bool(forKey:"diagnostics6")
        lastFrame = began
        held.removeAll()
        pointer = .zero
        UIApplication.shared.isIdleTimerDisabled = true
        active = true
    }
    func leave(_ message:String = "") {
        guard active else { return }
        active = false
        cover?.removeFromSuperview()
        cover = nil
        cancelGesture()
        recordExit(message)
        if !grid && !practice {
            ui.layout.rememberClock = clock
            ui.layout.save(movie:hasMain)
        }
        closeWeb()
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
        if ui.isRing { show(.none) }
        ui.movingPanel = nil
        ui.pointerDown = false
        moving = false
        dock = true
        focused = nil
        gazeStart = 0
    }
    func press() {
        let now = CACurrentMediaTime()
        guard active && cover == nil && now-lastInput > 0.26 else { return }
        lastInput = now
        if grid || practice { leave(); return }
        if let browser { browser.select(); return }
        if remoteEnabled, ui.surface == .none, (!barShown || focused == nil), let target = pcTarget(ui.lastHit) {
            pc.command(remote.right ? "right":"click",at:target)
            remote.right = false
            return
        }
        if ui.surface != .none { pickTool(now,pinch:false); return }
        if moving { moving = false; dock = true; return }
        if let i = focused, barShown, actions.indices.contains(i) { run(actions[i]) }
        else { dock.toggle() }
    }
    func run(_ action:Action) {
        switch action {
        case .drive:
            remote.enabled = pc.control
            if !pc.control { ui.tell("Type CONTROL on the PC first") }
        case .arrange: endRemote()
        case .pcKeys: ui.pcTyping = true; show(.keyboard)
        case .pageUp: pc.command("up",at:Point2(0.5,0.5))
        case .pageDown: pc.command("down",at:Point2(0.5,0.5))
        case .rightClick: remote.right.toggle(); ui.tell(remote.right ? "Next click · Right" : "Left click")
        case .pcDrag: remote.drag.toggle(); ui.tell(remote.drag ? "Pinch and hold to drag" : "Swipe to scroll")
        case .apps: show(.ring)
        case .closeApps: apps = false; stationary = true
        case .youtube: openHandheld(.youtube)
        case .anime: openHandheld(.anime)
        case .library: openHandheld(.media)
        case .web: openHandheld(.browser)
        case .pc: openHandheld(.desktop)
        case .hands: openHandheld(.hands)
        case .exit: leave()
        case .play: cinema.play()
        case .pause: cinema.player.pause()
        case .back: cinema.skip(-10)
        case .forward: cinema.skip(10)
        case .larger: lens.scale = min(1.65,lens.scale+0.1)
        case .smaller: lens.scale = max(0.42,lens.scale-0.1)
        case .clock: clock.toggle(); widget = location(.time)
        case .space:
            chooseScene(space == .orbit ? "Void" : (space == .dark && tracking.useAR ? "Room":"Orbit"))
        case .tools: layout = true
        case .film: layout = false
        case .pin: movingClock = clock; drag = WindowDrag(); moving = true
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
    func openHandheld(_ item: Menu) {
        nextMenu = item
        leave()
    }
    func controls(_ delta:Float) {
        guard let pad = GCController.controllers().first?.extendedGamepad else { held.removeAll(); return }
        let joy = SIMD2(pad.leftThumbstick.xAxis.value,pad.leftThumbstick.yAxis.value)
        if simd_length(joy) > 0.16 { ui.controllerUntil = CACurrentMediaTime()+2; ui.handPoint = nil; pointer = simd_clamp(pointer+joy*delta*0.92,SIMD2(repeating:-0.59),SIMD2(repeating:0.59)) }
        func edge(_ button:GCControllerButtonInput?,_ name:String,_ f:()->Void) {
            if button?.isPressed == true {
                if held.insert(name).inserted { f() }
            } else { held.remove(name) }
        }
        edge(pad.buttonA,"a"){ press() }
        edge(pad.buttonB,"b"){ if self.browser != nil { self.closeWeb(); self.show(.ring) } else if ui.surface == .none { moving = false; dock.toggle() } else { show(.none) } }
        if browser != nil {
            edge(pad.dpad.up,"up"){ browser?.scroll(-1) }
            edge(pad.dpad.down,"down"){ browser?.scroll(1) }
            edge(pad.buttonMenu,"m"){ leave() }
            return
        }
        edge(pad.dpad.up,"up"){ show(.ring) }
        edge(pad.dpad.left,"left"){ command("Less") }
        edge(pad.dpad.right,"right"){ command("More") }
        edge(pad.buttonY,"y"){ recenter() }
        edge(pad.buttonX,"x"){ if cinema.video != nil && !streaming { run(cinema.player.rate > 0 ? .pause : .play) } }
        edge(pad.buttonMenu,"m"){ leave() }
        edge(pad.leftShoulder,"l"){ resizeActive(0.91) }
        edge(pad.rightShoulder,"r"){ resizeActive(1.1) }
    }
    func updateDock(_ hit:SIMD2<Float>,now:Double) -> Float {
        if moving && ui.aimIsLive {
            if movingClock { placePanel(.time,drag.place(widget,at:hit)) }
            else { placePanel(.movie,drag.place(screen,at:hit)) }
        }
        if grid { actions = [.center,.exit] }
        else if apps { actions = [.youtube,.anime,.web,.library,.pc,.hands,.closeApps] }
        else if remoteEnabled { actions = [.arrange,.pcKeys,.pageUp,.pageDown,.rightClick,.pcDrag,.exit] }
        else if streaming && pc.control && !layout { actions = [.apps,.drive,.smaller,.larger,.tools,.center,.exit] }
        else if layout { actions = [.smaller,.larger,.pin,.clock,.space,.apps,.film] }
        else if cinema.video != nil && !streaming {
            actions = [.back,cinema.player.rate > 0 ? .pause : .play,.forward,.speed,.caption,.tools,.exit]
        } else { actions = [.apps,.space,.clock,.tools,.center,.hide,.exit] }
        let index = barShown && ui.aimIsLive ? aimSlot(x:hit.x,y:hit.y-slotY,count:actions.count) : nil
        if let index { ui.lastSlot = (index,now) }
        var progress:Float = 0
        if focused != index { focused = index; gazeStart = now; stationary = false }
        if let i = index, ui.aimIsLive, !ui.pendingPinch, lens.dwell && !stationary && gazeStart > 0 && actions[i] != .pin {
            progress = min(1,Float((now-gazeStart)/1.5))
            if progress >= 1 { stationary = true; press() }
        }
        let key = actions.map(\.rawValue).joined()
        if key != lastBar { lastBar = key; renderer?.setImage(Glass.dock(actions,nil),2) }
        return progress
    }
    func updateGlass(now:Double) {
        if clock && now-ui.clockRefresh >= 0.23 {
            ui.clockRefresh = now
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
        if !practice && cinema.player.currentItem?.status == .failed && !streaming && !grid && browser == nil {
            let msg = cinema.player.currentItem?.error?.localizedDescription ?? "Unsupported video."
            leave(msg); return
        }
        perf.tick(now,tracking.scans)
        tracking.constrained = heat == .fair || perf.reduced
        var scale:CGFloat = lens.viewer.economy ? 0.78 : 0.9
        #if !targetEnvironment(simulator)
        if tracking.constrained { scale = 0.66 }
        #endif
        if grid { scale = 0.9 }
        let size = viewport((view.window?.screen ?? UIScreen.main).nativeBounds.size,scale:scale)
        if view.drawableSize != size { view.drawableSize = size }
        let dt = Float(min(0.05,max(0,now-lastFrame)))
        lastFrame = now
        // Both projection and passthrough must describe this exact exposure.
        let cameraFrame = tracking.camera
        if !grid { tracking.update(cameraFrame) }
        guard cameraLive(view,now,cameraFrame?.timestamp) else { return }
        if !practice { controls(dt) }
        else if GCController.controllers().first?.extendedGamepad?.buttonMenu.isPressed == true { leave(); return }
        guard active else { return }
        preparePointer(now,dt)
        #if targetEnvironment(simulator)
        if let simulated = ui.demo {
            renderer.hands.add(simulated,false,1,false)
            ui.handVisible = true
        }
        #endif
        let m = tracking.transform
        func axis(_ a: SIMD4<Float>,_ w:Float) -> SIMD4<Float> { SIMD4(a.x,a.y,a.z,w) }
        let ray = m.columns.0*pointer.x + m.columns.1*pointer.y - m.columns.2
        let o = m.columns.3
        let dist = lens.distance
        let h = (dist+o.z)/max(0.001,-ray.z)
        let hit = ray.z < 0 && h > 0 ? SIMD2(o.x+ray.x*h,o.y+ray.y*h)/dist : SIMD2(repeating:Float(2))
        if let browser { browser.update(self,now:now); return }
        if pc.vr {
            guard lens.stereo && !tracking.stationary else {
                leave("For SteamVR, enable Split view, disable Fixed screen and reconnect.")
                return
            }
            pc.sendPose(m,now:now)
        }
        let progress:Float = grid || practice || pc.vr ? 0 : updateDock(hit,now:now)
        guard active else { return }
        if !grid && !practice {
            if !pc.vr {
                handleWorkspace(hit,ray:ray,now:now,dt:dt)
                if browser != nil { return }
            }
            guard active else { return }
            updateGlass(now:now)
        }
        if streaming {
            if let frame = pc.consume(), renderer.use(frame,1,.bgra8Unorm) { hasTexture = true }
            if now-pc.last > (pc.vr ? 20 : 7) { leave("No desktop frames received. Check the PC stream and Wi-Fi."); return }
        } else if !grid && !practice && cinema.tick(renderer:renderer) { hasTexture = true }
        var environment: Float = !tracking.room && space == .orbit ? 0 : 1
        var intrinsics = SIMD4<Float>.zero
        if tracking.room, tracking.ready, let frame = cameraFrame {
            let img = frame.capturedImage
            guard renderer.setCamera(img) else { return }
            intrinsics = Tracking.intrinsics(frame)
            environment = 2
        }
        let visible = handOn && tracking.ready && tracking.primary.alpha > 0 && tracking.tips != nil
        let showStatus = !grid && (practice || dock || moving)
        if showStatus {
            let message: String
            if practice {
                let stats = "  ·  \(perf.fps) fps  /  \(perf.scans) Hz"
                if tracking.visionError { message = "Hand detection unavailable" }
                else if now-tracking.lastHand > 0.35 { message = "Show whole hand" + stats }
                else { message = tracking.coach.instruction(now) + stats }
            }
            else if now < ui.hintUntil { message = ui.hint }
            else if handOn && tracking.visionError { message = "Hand detection unavailable" }
            else if handOn && ui.fingers && !ui.aimIsLive { message = tracking.primary.alpha > 0 ? "Aim lost  •  Show your index finger" : "Show your hand  •  Rear camera" }
            else if handOn && visible && !tracking.canPinch { message = "Aiming  •  Show thumb and index" }
            else if ui.isRing { message = "Choose an app  •  Fist to close" }
            else if ui.surface == .game { message = ui.round.night ? "Pinch the shadow in your beam" : ui.round.beat ? "Pinch the moving light" : "Point at a star to pop it" }
            else if ui.surface == .gallery { message = "Photos   •   \(ui.photoIndex+1) of \(ui.photos.count)" }
            else if moving { message = "Aim, then select to place" }
            else if remoteEnabled { message = "Control  ·  Pinch to click  /  Swipe to scroll" }
            else if streaming && pc.audioPlaying { message = "PC connected  •  Stereo" }
            else if !handOn { message = "Hands off  •  More › Hands" }
            else if !tracking.ready { message = "Starting camera…" }
            else if tracking.visionError { message = "Hand detection unavailable" }
            else if now-tracking.lastScan > 1 { message = "Scanning for hands…" }
            else if visible { message = tracking.pinched ? "Pinched  •  Release to place" : (ui.fingers ? "Point and pinch  •  Palm for apps" : "Aim head  •  Pinch to select") }
            else if !tracking.available { message = "Tracking limited  •  Check light" }
            else { message = "Show palm to rear camera" }
            if statusKey != message {
                renderer.setImage(Glass.status(message),8)
                statusKey = message
            }
        }
        let f = streaming ? Format.flat : format
        let index = Float(Format.allCases.firstIndex(of:f) ?? 0)
        let aspect = streaming ? pc.aspect : cinema.aspect * (f == .side ? 0.5 : (f == .top ? 2 : 1))
        let width = min(0.52,0.29*aspect)*lens.scale
        let split = !practice && (grid || lens.stereo)
        let ratio = Float(size.width) / Float(size.height)
        guard ratio.isFinite && ratio > 0 else { return }
        let nativeSize = (view.window?.screen ?? UIScreen.main).nativeBounds.size
        let wide = Float(max(nativeSize.width,nativeSize.height))
        let short = Float(min(nativeSize.width,nativeSize.height))
        let physical = lens.viewer.parameters(aspect:wide / max(Float(1),short))
        // No added stereo offset for paired movie frames or camera passthrough.
        let baseline:Float = (lens.viewer.matched || grid || tracking.room || f == .side || f == .top) ? 0 : lens.ipd/2000
        let warp = lens.viewer.warp
        ui.panelSize = Point2(width,width/max(aspect,0.05))
        let notePos = location(.note), pic = location(.photo), extent = ui.photoSize
        let playing = ui.surface == .game && ui.round.remaining > 0
        let ball = ui.round.target, burst = ui.round.burstAt
        let solids = ui.surface == .solid
        let basis = ui.ringBasis
        let window = ui.animated(.movie,screen,dt)
        let clockPos = ui.animated(.time,widget,dt)
        let memoPos = ui.animated(.note,notePos,dt)
        let imagePos = ui.animated(.photo,pic,dt)
        var p: [SIMD4<Float>] = [
            axis(m.columns.0,ratio),axis(m.columns.1,0.81),axis(-m.columns.2,baseline),
            axis(o,split ? 1:0),SIMD4(warp.x,warp.y,0,lens.darken),
            SIMD4(window.x,window.y,dist,width),SIMD4(environment,hasTexture ? 1:0,index,max(aspect,0.05)),
            SIMD4(clock && ui.surface == .none ? 1:0,lastSubtitle.isEmpty ? 0:1,barShown && !practice ? Float(actions.count)*0.0745:0,slotY),
            SIMD4(clockPos.x,clockPos.y,(dock || moving || ui.handPoint != nil) && !practice ? 1:0,visible ? 1:0),
            intrinsics,SIMD4(pointer.x,pointer.y,progress,grid ? 1:0),
            SIMD4(hasNote && ui.surface == .none ? 1:0,memoPos.x,memoPos.y,0),lens.viewer.centers(),physical,
            tracking.tips ?? .zero,
            SIMD4(showStatus ? 1:0,visible ? 1:0,practice ? 1:0,tracking.pinched ? 1:0)]
        p.append(SIMD4(ui.surface == .none ? 0:1,ui.handVisible ? 1:0,ui.strokes.isEmpty ? 0:1,ui.isRing ? 1:0))
        p.append(SIMD4(ui.blend,ui.dim,ui.layout.sizes[.note] ?? 1,ui.layout.sizes[.time] ?? 1))
        p.append(SIMD4(imagePos.x,imagePos.y,extent.x,extent.y))
        p.append(SIMD4(ui.photo ? 1:0,ui.wrapPhoto ? 1:0,ui.photoAspect,ui.surface == .gallery ? 1:0))
        p.append(SIMD4(ui.angles.x,ui.angles.y,solids ? ui.radius:0,Float(ui.shape)))
        p.append(SIMD4(ball.x,ball.y,playing ? 1:0,ui.round.beat ? 1:0))
        p.append(SIMD4(burst.x,burst.y,Float(now-ui.round.burst),Float(now-began)))
        p.append(basis.columns.0)
        p.append(basis.columns.1)
        p.append(basis.columns.2)
        let appear = min(Float(1),max(0,Float(now-ui.opened)*5.5))
        p.append(SIMD4(Float(ui.world),Float(ui.source),ui.transition,appear*(2-appear)))
        let hovered = ui.highlight.flatMap { ui.keys.indices.contains($0) ? ui.keys[$0] : nil }
        if let key = hovered { p.append(SIMD4(key.center.x,key.center.y,key.half.x,key.half.y)) }
        else { p.append(.zero) }
        let pulse = max(0,1-Float(now-max(lastPinch,lastInput))*4.5)
        let lit = min(1,Float(now-ui.hoverSince)*12)
        p.append(SIMD4(hovered?.round == true ? 1:0,lit,pulse,tracking.primary.alpha))
        let slot = (Float(focused ?? 0)-Float(actions.count-1)*0.5)*0.149
        p.append(SIMD4(slot,slotY,focused == nil ? 0:1,0))
        p.append(SIMD4(ui.surface == .game && ui.round.night ? 1:0,Float(now-ui.round.spawn),0,0))
        p.append(SIMD4(pc.vr && hasTexture ? 1:0,0,0,0))
        if report {
            let start = began, stamp = cameraFrame?.timestamp
            renderer.presented = { [weak self] t in
                guard let self, self.active, self.began == start, t > self.lastShown else { return }
                if self.lastShown > 0 { self.intervals.add(t-self.lastShown) }
                self.lastShown = t
                if let stamp { self.frameAge.add(t-stamp) }
            }
        }
        renderer.draw(view,p)
    }
}

