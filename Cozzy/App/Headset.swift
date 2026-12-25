import ARKit
import AudioToolbox
import AVFoundation
import GameController
import MetalKit
import SwiftUI

/// Runs one headset session. ARKit is the only source of camera, head position and distance.
@MainActor final class Headset: NSObject, ARSessionDelegate, MTKViewDelegate {
    enum Mode { case live, grid, demo }
    let mode:Mode
    let renderer:Renderer?
    private let ar = ARSession()
    private nonisolated let eyes = HandEye()
    private let arQueue = DispatchQueue(label:"cozzy.room",qos:.userInteractive)
    private var lens = Lens.load()
    private var desk = Desk(dock:Faces.dock), hands:HandGestureEngine
    private let closeThreshold:Float, releaseGap:Float
    private var anchors:[Int:ARAnchor] = [:]
    private var head = Pose(), cam = SIMD4<Float>(0.72,0.96,0.5,0.5)
    private var regather = false
    private var running = false, startedOnce = false, began = 0.0, lastPicture = 0.0
    private var errorRetries = 0
    private var status = "", statusSince = 0.0, shown = ""
    private var still = RoomPicture.none
    private let bump = UIImpactFeedbackGenerator(style:.light)
    // Apps.
    let web = Web()
    private var painted:[Int:(key:String,texture:MTLTexture?)] = [:]
    private var pictures:[Int:(key:Int,texture:MTLTexture?)] = [:]
    private var bubbles = Bubbles(), memory = Memory(), memoryCount = 0
    private var typed = "", typingInto:Int?, address = false
    private let pc = PCLink()
    private var pcStatus = "", pcFrame:CVPixelBuffer?, pcOn = false, pcRight = false, pcTries = 0.0
    private var pcOrigin = V3(0,0,0), pcHolding = false, pcHoldAt = V2(0.5,0.5), pcHoldSent = 0.0
    // Controller & ambient status.
    private var padAim = V2(0,0), padPrev = (a:false,b:false,x:false,y:false,menu:false), padScrollAt = 0.0, padAt = -1.0
    private var lastHoverID = -1, lastHoverSpot = -1, wasPinched = false, wasScrolling = false
    private var clockText = "", clockAt = -100.0
    private let clockFmt:DateFormatter = { let f = DateFormatter(); f.dateFormat = "h:mm a"; return f }()
    // Smooth scroll inertia (Meta Quest / iOS feel).
    private var scrollVel = V2(0,0), scrollWinID = -1, scrollAt = -10.0

    init(mode:Mode) {
        self.mode = mode
        renderer = Renderer()
        let preset = HandConfig.preset()
        closeThreshold = HandConfig.closeThreshold()
        releaseGap = preset.releaseGap
        hands = HandGestureEngine(closeThreshold:closeThreshold,releaseGap:releaseGap)
        desk.aimMode = HandConfig.aimMode()
        eyes.trackerMode = HandConfig.trackerMode()
        super.init()
        ar.delegate = self
        ar.delegateQueue = arQueue
        web.wantsKeys = { [weak self] id in self?.keys(for:id,address:false) }
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--offsets") { lens = Lens(); lens.viewer.trayAligned = false; lens.viewer.leftX = 2; lens.viewer.rightY = -1 }
        if mode == .demo, let renderer {
            let docs = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            if let image = UIImage(contentsOfFile:docs.appendingPathComponent("room.jpg").path)?.cgImage { still = renderer.still(image) }
        }
        #endif
    }

    func start() {
        guard !running else { return }
        running = true
        began = CACurrentMediaTime(); lastPicture = began; errorRetries = 0
        if !startedOnce { startedOnce = true; fresh() }
        UIApplication.shared.isIdleTimerDisabled = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let info = Bundle.main.infoDictionary
        Report.shared.begin("Cozzy AR \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")), iOS \(UIDevice.current.systemVersion)")
        Report.shared.note(String(format:"config tracker=%@, aim=%@, preset=%@, close=%.2f",HandConfig.trackerMode().rawValue,HandConfig.aimMode().rawValue,HandConfig.preset().rawValue,closeThreshold))
        if renderer == nil { Report.shared.note("graphics could not start") }
        if mode == .live { runCamera(fresh:true) }
    }
    func pause() {
        guard running else { return }
        running = false
        ar.pause()
        eyes.reset()
        UIApplication.shared.isIdleTimerDisabled = false
        Report.shared.note("paused")
    }
    func resume() {
        guard !running else { return }
        running = true
        lastPicture = CACurrentMediaTime()
        UIApplication.shared.isIdleTimerDisabled = true
        if mode == .live { runCamera(fresh:false) }
        Report.shared.note("resumed")
    }
    func stop() {
        guard running || startedOnce else { return }
        running = false
        startedOnce = false
        ar.pause()
        eyes.code = nil
        eyes.reset()
        web.closeAll(); pc.stop(); pcOn = false; pcFrame = nil
        UIApplication.shared.isIdleTimerDisabled = false
        Report.shared.end()
    }
    private func fresh() {
        web.closeAll(); pc.stop(); pcOn = false; pcFrame = nil; eyes.code = nil
        hands = HandGestureEngine(closeThreshold:closeThreshold,releaseGap:releaseGap); desk = Desk(dock:Faces.dock); anchors = [:]; painted = [:]; pictures = [:]
        bubbles.stop(); typingInto = nil
        eyes.reset()
    }
    private func runCamera(fresh:Bool) {
        guard ARWorldTrackingConfiguration.isSupported else { Report.shared.note("room tracking is not supported here"); return }
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravity
        c.isAutoFocusEnabled = true
        // Prefer ARKit's fastest 60 fps wide camera format (cuts capture latency from 33 ms to 16.7 ms on Pro Max).
        if let fastest = ARWorldTrackingConfiguration.supportedVideoFormats
            .filter({ $0.framesPerSecond >= 60 })
            .max(by:{ $0.imageResolution.width*$0.imageResolution.height < $1.imageResolution.width*$1.imageResolution.height }) {
            c.videoFormat = fastest
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
        ar.run(c,options:fresh ? [.resetTracking,.removeExistingAnchors] : [])
        let size = c.videoFormat.imageResolution
        Report.shared.note("camera \(Int(size.width))x\(Int(size.height)) at \(c.videoFormat.framesPerSecond), distance sensor \(c.frameSemantics.contains(.sceneDepth) ? "on" : "off")")
    }

    // Room queue. Only hands the picture on; no heavy work here.
    nonisolated func session(_ session:ARSession,didUpdate frame:ARFrame) { eyes.offer(frame) }
    nonisolated func session(_ session:ARSession,cameraDidChangeTrackingState camera:ARCamera) { Report.shared.note("room tracking: "+Self.name(camera.trackingState)) }
    nonisolated func sessionWasInterrupted(_ session:ARSession) { Report.shared.note("camera interrupted") }
    nonisolated func sessionShouldAttemptRelocalization(_ session:ARSession) -> Bool { false }
    nonisolated func sessionInterruptionEnded(_ session:ARSession) { restart("camera is back",after:0,countError:false) }
    nonisolated func session(_ session:ARSession,didFailWithError error:Error) { restart("camera problem: "+error.localizedDescription,after:1,countError:true) }
    private nonisolated func restart(_ why:String,after:Double,countError:Bool) {
        Report.shared.note(why)
        Task { @MainActor [weak self] in
            guard let self, self.running else { return }
            var wait = after
            if countError {
                self.errorRetries += 1
                guard self.errorRetries <= 5 else {
                    Report.shared.note("camera stopped after 5 retries")
                    self.say("Camera failed. Exit and retry",6)
                    return
                }
                wait = min(8,pow(2,Double(self.errorRetries-1)))
            } else {
                self.errorRetries = 0
            }
            if wait > 0 { try? await Task.sleep(for:.seconds(wait)) }
            guard self.running else { return }
            // Windows stay open. They are placed again in front of the viewer once the room is known.
            self.hands = HandGestureEngine(closeThreshold:self.closeThreshold,releaseGap:self.releaseGap); self.anchors = [:]; self.eyes.reset(); self.regather = true
            self.runCamera(fresh:true)
        }
    }
    private nonisolated static func name(_ s:ARCamera.TrackingState) -> String {
        switch s {
        case .normal: return "good"
        case .notAvailable: return "not available"
        case .limited(.initializing): return "starting"
        case .limited(.excessiveMotion): return "moving too fast"
        case .limited(.insufficientFeatures): return "too dark or plain"
        case .limited(.relocalizing): return "finding the room"
        case .limited: return "limited"
        }
    }

    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize) {}
    func draw(in view:MTKView) {
        guard running, let renderer else { return }
        let now = CACurrentMediaTime()
        let heat = ProcessInfo.processInfo.thermalState.rawValue
        // Always lock at 60 fps matching ARKit's 60 fps camera (real iPhone telemetry showed 44-49 ms stutter at 120 Hz vs 21 ms locked at 60 Hz).
        if view.preferredFramesPerSecond != 60 { view.preferredFramesPerSecond = 60 }
        // The accepted grid was drawn at 0.9; live mode eases resolution smoothly when warm.
        let renderScale:CGFloat = mode == .grid ? 0.9 : (mode == .live ? (heat >= ProcessInfo.ThermalState.critical.rawValue ? 0.75 : (heat >= ProcessInfo.ThermalState.serious.rawValue ? 0.85 : 1)) : 1)
        let size = viewport((view.window?.screen ?? UIScreen.main).nativeBounds.size,scale:renderScale)
        if view.drawableSize != size { view.drawableSize = size }

        Report.shared.doing("room")
        var picture = RoomPicture.none, time = now, steady = false, tracking = "starting"
        if mode == .live, let frame = ar.currentFrame {
            time = frame.timestamp
            if time != lastPicture { lastPicture = time }
            cam = calibration(frame.camera)
            if case .notAvailable = frame.camera.trackingState {} else { head = Pose(frame.camera.transform) }
            if case .normal = frame.camera.trackingState { steady = true; errorRetries = 0 }
            tracking = Self.name(frame.camera.trackingState)
            picture = .camera(frame.capturedImage,depth:frame.sceneDepth?.depthMap)
            if !anchors.isEmpty {
                for a in frame.anchors { if let id = anchors.first(where:{ $0.value.identifier == a.identifier })?.key { desk.settle(id,Pose(a.transform).p) } }
            }
            if regather, steady, now-began > 1 {
                regather = false
                for id in desk.bringAll(head:head) { pin(id) }
                desk.showDock(true,head:head); pin(Desk.dockID)
            }
        }
        Report.shared.doing("hands")
        if let r = eyes.take() { hands.ingest(r.hands,head:r.head,at:r.time) }
        #if targetEnvironment(simulator)
        if mode == .demo { picture = still; steady = true; tracking = "good"; pretend(now) }
        #endif

        let isPinchedNow = hands.slots.contains { $0.pinch.closed && $0.alive(now) }
        if isPinchedNow && !wasPinched { bump.impactOccurred(intensity:0.55) }
        wasPinched = isPinchedNow
        for event in desk.step(now,head:head,steady:steady,hands:&hands.slots) { react(event,now) }
        let isScrollingNow = desk.isScrolling
        if isScrollingNow && !wasScrolling { bump.impactOccurred(intensity:0.35) }
        wasScrolling = isScrollingNow
        for id in anchors.keys where desk[id] == nil { unpin(id) }
        painted = painted.filter { desk[$0.key] != nil }; pictures = pictures.filter { desk[$0.key] != nil }

        Report.shared.doing("games")
        let tips = hands.slots.filter { $0.canPoint(now) && now-$0.tipTime < 0.22 }.compactMap { h -> V3? in
            let d = h.joints[Joint.indexTip].at(now), z = -head.local(d).z
            guard let m = h.tipDepth, z > 0.2 else { return nil }
            return head.p+d*(m/z)
        }
        if bubbles.step(now,head:head,tips:tips) > 0 { pop() }
        memory.step(now)
        stepController(now)
        stepMomentum(now)
        streamPC(now)

        Report.shared.doing("text")
        let sheets = self.sheets(now,tracking:tracking,steady:steady)
        Report.shared.doing("website")
        let u = scene(view,now)
        let showing = placeWeb(view,u)
        Report.shared.doing("drawing")
        let (hand,bones) = handScene(u,now,time)
        let orbs = bubbles.balls.prefix(8).map { b -> OrbData in
            let c = [SIMD3<Float>(0.35,0.75,1),SIMD3(1,0.45,0.7),SIMD3(0.45,1,0.65),SIMD3(1,0.78,0.35)][b.tint%4]
            let age = Float(now-b.born)
            return OrbData(at:SIMD4(head.local(b.p-head.p),b.r*ramp(0,0.35,age)+0.001),tint:SIMD4(c,1-ramp(8.2,9,age)))
        }
        if view.presentsWithTransaction != showing { view.presentsWithTransaction = showing }
        if !renderer.render(view,hand,sheets,orbs,picture,bones,together:showing) { Report.shared.skip() }
        let heatNow = ProcessInfo.processInfo.thermalState.rawValue
        eyes.hot = heatNow >= ProcessInfo.ThermalState.serious.rawValue
        let diag:String
        if let active = hands.slots.first(where:{ $0.alive(now) }) {
            let cm = active.pinchMeters.map { String(format:" %.1fcm",$0*100) } ?? ""
            let curlPct = Int((active.indexCurl*100).rounded())
            let modeTag = active.twoFingerScrolling ? "2F-SCROLL" : (active.openPalm ? "OPEN-4/4" : active.pinch.debugReason)
            diag = ", \(active.engine.rawValue)\(cm) c=\(curlPct)% \(modeTag)"
        } else {
            diag = ", \(eyes.lastEngine)"
        }
        Report.shared.frame("room \(tracking), windows \(desk.apps.count), heat \(heatNow)\(diag)")
    }

    // What happens.
    private func click() { bump.impactOccurred(); AudioServicesPlaySystemSound(1104) }
    private func pop() {
        let boost = min(1,0.75+0.08*Float(bubbles.streak))
        bump.impactOccurred(intensity:CGFloat(boost))
        AudioServicesPlaySystemSound(bubbles.streak >= 3 ? 1307 : 1306)
    }
    private func statusBar(_ now:Double) -> String {
        if now-clockAt >= 15 {
            clockAt = now
            let time = clockFmt.string(from:Date())
            let level = UIDevice.current.batteryLevel
            clockText = level >= 0 ? "\(time)  ·  \(Int((level*100).rounded()))%" : time
        }
        return clockText
    }
    private func stepController(_ now:Double) {
        let dt = Float(padAt < 0 ? 1.0/60 : min(0.05,max(0.004,now-padAt)))
        padAt = now
        guard let pad = GCController.controllers().first?.extendedGamepad else { return }
        let sx = abs(pad.leftThumbstick.xAxis.value) > 0.14 ? pad.leftThumbstick.xAxis.value : 0
        let sy = abs(pad.leftThumbstick.yAxis.value) > 0.14 ? pad.leftThumbstick.yAxis.value : 0
        padAim.x = min(0.55,max(-0.55,padAim.x+sx*dt*0.75))
        padAim.y = min(0.38,max(-0.38,padAim.y+sy*dt*0.75))
        let ray = unit(head.world(V3(padAim.x,padAim.y,-1)))
        let a = pad.buttonA.isPressed, b = pad.buttonB.isPressed, x = pad.buttonX.isPressed, y = pad.buttonY.isPressed, m = pad.buttonMenu.isPressed
        defer { padPrev = (a,b,x,y,m) }
        func hitWin() -> (Win,V2,Win.Part)? {
            var found:(Win,V2,Win.Part)?, near = Float.infinity
            for w in desk.wins where w.shown && w.alpha > 0.4 {
                guard let h = w.hit(head.p,ray), h.t < near else { continue }
                let part = w.part(h.p)
                if part != .nothing { found = (w,h.p,part); near = h.t }
            }
            return found
        }
        let target = hitWin()
        if let (w,p,part) = target {
            desk.change(w.id) {
                $0.cursor = p; $0.cursorOn = 1
                if case .spot(let s) = part { $0.lit = s; $0.hover = 1 }
            }
        }
        if a && !padPrev.a {
            if bubbles.playing && bubbles.shoot(head.p,ray,at:now) { pop(); return }
            if let (w,p,part) = target {
                switch part {
                case .spot(let s): click(); tap(w.id,w.spots[s].id,now)
                case .view:
                    click()
                    if web.has(w.id) { if web.live == w.id { web.click(w.id,w.inView(p)) } else { web.activate(w.id) } }
                    else if w.kind == .pc { pc.command(pcRight ? "right" : "click",at:w.inView(p)); pcRight = false }
                default: break
                }
            }
        }
        if b && !padPrev.b {
            click()
            if let id = web.live { web.back(id) } else { desk.showDock(!desk.wins[0].shown,head:head); pin(Desk.dockID) }
        }
        if x && !padPrev.x, let id = web.live { click(); web.play(id) }
        if y && !padPrev.y { click(); for id in desk.bringAll(head:head) { pin(id) }; padAim = V2(0,0) }
        if m && !padPrev.menu { click(); let show = !desk.wins[0].shown; desk.showDock(show,head:head); if show { pin(Desk.dockID) } }
        if now-padScrollAt > 0.08 {
            if pad.dpad.up.isPressed || pad.dpad.down.isPressed {
                let dy:Float = pad.dpad.up.isPressed ? -0.18 : 0.18
                if let id = web.live { web.scroll(id,V2(0.5,0.5),V2(0,dy)); padScrollAt = now }
                else if desk.apps.contains(where:{ $0.kind == .pc }) { pc.command(dy < 0 ? "up" : "down",at:V2(0.5,0.5)); padScrollAt = now }
            }
        }
        if pad.leftShoulder.isPressed || pad.rightShoulder.isPressed {
            let delta:Float = (pad.rightShoulder.isPressed ? 1.1 : -1.1)*dt
            if let id = target?.0.id ?? web.live ?? desk.apps.last?.id, id != Desk.dockID {
                desk.change(id) { $0.sizeGoal = min(3.2,max(0.55,$0.sizeGoal+delta)) }
            }
        }
    }
    private func unpin(_ id:Int) {
        guard let old = anchors.removeValue(forKey:id) else { return }
        ar.remove(anchor:old)
    }
    /// Ties a window to the real room.
    private func pin(_ id:Int) {
        unpin(id)
        guard mode == .live, let w = desk[id] else { return }
        let a = ARAnchor(name:"window",transform:w.goal.matrix)
        anchors[id] = a
        ar.add(anchor:a)
    }
    private func react(_ event:Desk.Event,_ now:Double) {
        switch event {
        case .tap(let id,let spot): click(); tap(id,spot,now)
        case .grabbed: bump.impactOccurred(intensity:0.5)
        case .placed(let id): pin(id)
        case .palm: click(); Report.shared.note("open palm")
        case .air(let ray): if bubbles.shoot(head.p,ray,at:now) { pop() }
        case .click(let id,let p):
            click()
            if web.has(id) { if web.live == id { web.click(id,p) } else { web.activate(id) } }
            else if desk[id]?.kind == .pc { pc.command(pcRight ? "right" : "click",at:p); pcRight = false }
        case .dragBegan(let id,let p):
            scrollVel = V2(0,0); scrollWinID = -1
            if web.has(id) { web.activate(id) } else if desk[id]?.kind == .pc { pcHolding = true; pcHoldAt = p; pcHoldSent = now; pc.command("hold",at:p) }
        case .drag(let id,let p,let d):
            if web.live == id {
                web.scroll(id,p,d)
                scrollVel = mix(scrollVel,d*0.85,0.5); scrollWinID = id; scrollAt = now
            } else if desk[id]?.kind == .pc { pcHoldAt = p; pcHoldSent = now; pc.command("move",at:p) }
        case .dragEnded(let id,let p):
            if desk[id]?.kind == .pc { pcHolding = false; pc.command("release",at:p) }
            else if web.live == id, len(scrollVel) > 0.008 { scrollWinID = id; scrollAt = now }
        }
    }
    private func tap(_ id:Int,_ spot:String,_ now:Double) {
        guard let w = desk[id] else { return }
        Report.shared.note("\(w.kind) \(w.kind == .keyboard ? "key" : spot)")
        switch w.kind {
        case .launcher: launch(spot)
        case .keyboard: key(spot,id)
        case .web:
            if web.live != id, spot != "close" { web.activate(id) }
            switch spot {
            case "back": web.back(id)
            case "home": web.home(id)
            case "play": web.play(id)
            case "address": keys(for:id,address:true)
            case "type": keys(for:id,address:false)
            case "cinema": desk.cinema(id,head:head); pin(id)
            default: close(id)
            }
        case .pc:
            switch spot {
            case "up","down": pc.command(spot,at:V2(0.5,0.5))
            case "right": pcRight.toggle()
            case "type": keys(for:id,address:false)
            case "cinema": desk.cinema(id,head:head); pin(id)
            default: close(id); pc.stop(); pcOn = false; pcFrame = nil; eyes.code = nil
            }
        case .bubbles:
            switch spot {
            case "bubbles": if bubbles.playing { bubbles.stop() } else { bubbles.start(now) }
            case "memory": single(.memory,Faces.memoryHalf,Faces.memory)
            default: bubbles.stop(); close(id)
            }
        case .memory:
            if spot == "close" { close(id) } else if spot == "new" { memory = Memory(); memoryCount += 1 }
            else if let i = Int(spot.dropFirst(4)) { memory.flip(i,now) }
        }
    }
    private func close(_ id:Int) {
        let wasCinema = desk[id]?.cinema != nil
        if typingInto == id { typingInto = nil; for w in desk.wins where w.kind == .keyboard { desk.close(w.id) } }
        desk.close(id); web.close(id); unpin(id)
        if wasCinema { desk.dimGoal = desk.apps.contains { $0.cinema != nil } ? 1 : 0 }
    }
    /// Opens a window that should exist only once, or brings it here.
    private func single(_ kind:Kind,_ half:V2,_ spots:[Spot],_ view:Area? = nil) {
        if let w = desk.wins.first(where:{ $0.kind == kind && $0.shown }) {
            let p = Pose.facing(head,at:head.p+head.forward*1.0); desk.change(w.id) { $0.goal = p }; pin(w.id)
        } else if let id = desk.open(kind,half:half,spots:spots,view:view,head:head) { pin(id) } else { full() }
    }
    private func full() { say("Close a window first",3) }
    private var message = "", messageUntil = 0.0
    private func say(_ t:String,_ s:Double) { message = t; messageUntil = CACurrentMediaTime()+s }
    private func launch(_ app:String) {
        switch app {
        case "dim": desk.dimGoal = nextMood(desk.dimGoal); return
        case "here": for id in desk.bringAll(head:head) { pin(id) }
        case "games": single(.bubbles,Faces.gamesHalf,Faces.games)
        case "pc":
            single(.pc,Faces.screenHalf,Faces.pc,Faces.screenView)
            if !pcOn { pcStatus = ""; findPC() }
        default:
            guard let site = Web.Site(rawValue:app) else { return }
            // Four websites is what the phone's memory can comfortably hold.
            guard desk.apps.filter({ $0.kind == .web }).count < 4,
                  let id = desk.open(.web,half:Faces.screenHalf,spots:Faces.web,view:Faces.screenView,head:head) else { full(); return }
            pin(id); web.open(id,site)
        }
        desk.showDock(false,head:head)
    }

    // Typing.
    private func keys(for id:Int,address:Bool) {
        guard desk[id] != nil else { return }
        let open = desk.wins.contains { $0.kind == .keyboard && $0.shown }
        if open, typingInto == id, self.address == address { return }
        typingInto = id; self.address = address; typed = ""
        pin(desk.openKeyboard(under:id,half:Faces.keyHalf,spots:Faces.keys,head:head))
    }
    private func key(_ k:String,_ board:Int) {
        guard let id = typingInto else { desk.close(board); return }
        let toPC = desk[id]?.kind == .pc
        switch k {
        case "close": desk.close(board); typingInto = nil
        case "go":
            if toPC { pc.key("Enter"); typed = "" }
            else {
                if address { web.go(id,typed) } else { web.fill(id,typed) }
                desk.close(board); typingInto = nil
            }
        case "erase": if toPC { pc.key("Erase") }; if !typed.isEmpty { typed.removeLast() }
        case "clear": typed = ""
        case "space": if toPC { pc.key("Space") }; if typed.count < 140 { typed += " " }
        default: if toPC { pc.key(k) }; if typed.count < 140 { typed += k }
        }
    }

    // The PC screen.
    private func findPC() {
        eyes.code = { [weak self] code in
            guard let self, self.running, !self.pcOn, CACurrentMediaTime() > self.pcTries else { return }
            self.pcTries = CACurrentMediaTime()+3
            self.pcStatus = "Connecting"
            do {
                try self.pc.connect(code) { [weak self] why in
                    guard let self else { return }
                    self.pc.stop(); self.pcOn = false; self.pcFrame = nil; self.pcStatus = why; self.findPC()
                }
                self.pcOn = true; self.pcOrigin = self.head.p; self.eyes.code = nil; self.click()
            } catch { self.pcStatus = error.localizedDescription }
        }
    }
    private func stepMomentum(_ now:Double) {
        guard scrollWinID >= 0, web.live == scrollWinID else { scrollVel = V2(0,0); return }
        let dt = now-scrollAt
        guard dt >= 0.016 else { return }
        scrollAt = now
        let decay = Float(exp(-6.0*min(0.1,dt)))
        scrollVel *= decay
        if len(scrollVel) < 0.003 { scrollVel = V2(0,0); scrollWinID = -1; return }
        web.scroll(scrollWinID,V2(0.5,0.5),scrollVel)
    }
    private func streamPC(_ now:Double) {
        guard pcOn else { return }
        if pc.vr { pc.sendPose(head,origin:pcOrigin) }
        if pcHolding, now-pcHoldSent > 0.20 { pcHoldSent = now; pc.command("move",at:pcHoldAt) }
        if let f = pc.consume() { pcFrame = f; pcStatus = pc.vr ? "SteamVR" : "My PC" }
        if now-pc.last > 6 { pc.stop(); pcOn = false; pcHolding = false; pcFrame = nil; pcStatus = "The PC stopped answering."; findPC() }
    }

    // Drawing.
    private func paint(_ id:Int,_ key:String,_ draw:()->CGContext?) -> MTLTexture? {
        if let p = painted[id], p.key == key { return p.texture }
        let t = draw().flatMap { renderer?.upload($0) }
        painted[id] = (key,t)
        return t
    }
    private func hint(_ now:Double,tracking:String,steady:Bool) -> String {
        let active = hands.slots.first { $0.alive(now) }
        let style = desk.aimMode == .gazePinch ? "Look + Pinch" : "Hand Ray"
        var next:String
        if desk.isScrolling || active?.gestureState == .twoFingerScroll {
            next = "2-Finger Scroll · Move hand up or down"
        } else if let active {
            let tag = active.engine == .mediapipe ? "3D" : "2D"
            let cm = active.pinchMeters.map { String(format:" %.1fcm",$0*100) } ?? ""
            switch active.gestureState {
            case .pinched: next = "Pinched (\(tag)\(cm)) · Release to click or drag bar"
            case .closing: next = "Closing pinch (\(tag)\(cm))..."
            case .twoFingerScroll: next = "2-Finger Scroll · Move hand up or down"
            case .openPalm: next = desk.palm > 0.05 ? "Open palm (4/4) · Apps \(Int((desk.palm*100).rounded()))%" : "Hold flat palm (4/4) for apps"
            default: next = "\(tag)\(cm) · Pinch/Tap = Click · 2 Fingers = Scroll"
            }
        } else {
            next = desk.following ? "\(style) · Raise hand (\(eyes.lastEngine))" : "Hold hand in view (\(eyes.lastEngine))"
        }
        if now-lastPicture > 1.5 && mode == .live { next = "Waiting for the camera" }
        else if !steady && mode == .live { next = tracking == "too dark or plain" ? "Turn on a light or look around" : "Look around slowly" }
        if now < messageUntil { next = message }
        // Let a message settle so the words do not flicker.
        if next != status { status = next; statusSince = now }
        if now-statusSince > 0.25 || shown.isEmpty { shown = next }
        return shown
    }
    private func sheets(_ now:Double,tracking:String,steady:Bool) -> [Sheet] {
        let words = hint(now,tracking:tracking,steady:steady)
        let clock = statusBar(now)
        let order = desk.wins.filter { $0.alpha > 0.005 }.sorted { len($0.pose.p-head.p) > len($1.pose.p-head.p) }
        if let top = order.last, top.hover > 0.5, (top.id != lastHoverID || top.lit != lastHoverSpot) {
            lastHoverID = top.id; lastHoverSpot = top.lit
            bump.impactOccurred(intensity:0.32)
        } else if order.allSatisfy({ $0.hover < 0.2 }) { lastHoverID = -1; lastHoverSpot = -1 }
        return order.suffix(10).map { w in
            var d = PanelData(), label:MTLTexture?, media:MTLTexture?, content:Float = 0
            switch w.kind {
            case .launcher:
                label = paint(w.id,"\(clock)|\(words)|\(desk.dimGoal)") { Faces.drawDock(hint:words,mood:desk.dimGoal,clock:clock) }
            case .web:
                let live = web.live == w.id, title = live ? web.title(w.id) : "Paused. Pinch to use"
                if live { content = 1 }
                else if let (image,n) = web.still(w.id) {
                    if pictures[w.id]?.key != n { pictures[w.id] = (n,picture(image)) }
                    media = pictures[w.id]?.texture; content = media == nil ? 0 : 2
                }
                let paused = !live && media == nil
                label = paint(w.id,"\(title)|\(w.cinema != nil)|\(paused)") { Faces.drawWeb(title,cinema:w.cinema != nil,playing:live,paused:paused) }
            case .pc:
                let title = pcFrame != nil ? (pc.vr ? "SteamVR" : "My PC") : "Connect your PC"
                label = paint(w.id,"\(title)|\(w.cinema != nil)|\(pcRight)") { Faces.drawPc(title,cinema:w.cinema != nil,right:pcRight) }
                if let f = pcFrame { media = renderer?.wrap(f) }
                else {
                    let key = pcStatus.hashValue
                    if pictures[w.id]?.key != key {
                        let lines = ["Look at the code on your PC","Open Start-PC.cmd in the Cozzy PC folder","Use the same Wi-Fi. A cable or 5 GHz is best",pcStatus]
                        pictures[w.id] = (key,Faces.drawPcHelp(lines).flatMap { renderer?.upload($0) })
                    }
                    media = pictures[w.id]?.texture
                }
                content = (pc.vr && pcFrame != nil) ? 3 : 2
            case .keyboard:
                let ask = typingInto.flatMap { desk[$0]?.kind } == .pc ? "Typing on your PC" : (address ? (typingInto.flatMap { web.site($0) } == .youtube ? "Search YouTube" : "Search or website") : "Type for this page")
                label = paint(w.id,typed+"|"+ask) { Faces.drawKeyboard(typed,hint:ask) }
            case .bubbles:
                let left = bubbles.left(now)
                label = paint(w.id,"\(bubbles.playing)|\(bubbles.score)|\(left)|\(bubbles.best)|\(bubbles.streak)|\(bubbles.bestStreak)") { Faces.drawGames(playing:bubbles.playing,score:bubbles.score,left:left,best:bubbles.best,streak:bubbles.streak,bestStreak:bubbles.bestStreak) }
            case .memory:
                label = paint(w.id,"\(memoryCount)|\(memory.open)|\(memory.done.sorted())|\(memory.moves)") { Faces.drawMemory(memory) }
            }
            let k = w.size
            d.pc = SIMD4(head.local(w.pose.p-head.p),w.alpha)
            d.px = SIMD4(head.local(w.pose.x),w.half.x*k)
            d.py = SIMD4(head.local(w.pose.y),w.half.y*k)
            d.pn = SIMD4(head.local(w.pose.z),(w.kind == .launcher ? 0.001 : 0.036)*k)
            let s = w.spots.indices.contains(w.lit) ? w.spots[w.lit] : Spot(id:"",c:V2(0,0),h:V2(0.01,0.01))
            d.spot = SIMD4(s.c.x*k,s.c.y*k,s.h.x*k,s.h.y*k)
            d.state = SIMD4(w.hover,w.press,w.bar,w.held)
            d.cursor = SIMD4(w.cursor.x*k,w.cursor.y*k,w.cursorOn,w.cursorCharge)
            d.look = SIMD4(w.kind == .launcher ? 0 : 1,content,w.kind == .keyboard || w.kind == .memory ? 0.55 : 1,0)
            if let v = w.view { d.view = SIMD4(v.c.x*k,v.c.y*k,v.h.x*k,v.h.y*k) }
            d.bar = SIMD4(w.barAt.x*k,w.barAt.y*k,Win.barHalf.x*k,Win.barHalf.y*k)
            return Sheet(data:d,label:label,media:media)
        }
    }
    private func picture(_ image:CGImage) -> MTLTexture? {
        guard let c = Renderer.canvas(min(1536,image.width),min(864,image.height)) else { return nil }
        c.draw(image,in:CGRect(x:0,y:0,width:c.width,height:c.height))
        return renderer?.upload(c)
    }

    private func scene(_ view:MTKView,_ now:Double) -> Uniforms {
        var u = Uniforms()
        // Physical lens geometry must not change with rounded render resolution.
        let native = (view.window?.screen ?? UIScreen.main).nativeBounds.size
        let wide = Float(max(native.width,native.height)), short = Float(min(native.width,native.height))
        u.display = lens.viewer.parameters(aspect:wide/max(1,short))
        u.centers = lens.viewer.centers()
        let w = lens.viewer.warp
        u.warp = SIMD4(w.x,w.y,lens.stereo ? lens.ipd/2000 : 0,1.2)
        u.cam = cam
        u.flags = SIMD4(mode == .grid ? 1 : 0,0,0,Float(now-began))
        u.mood = SIMD4(desk.dim,ramp(0,0.8,Float(now-began)),0,0)
        return u
    }
    /// Finds where the live website belongs on the screen for each eye.
    private func placeWeb(_ view:MTKView,_ u:Uniforms) -> Bool {
        let bounds = view.bounds
        guard mode != .grid, let id = web.live, let w = desk[id], w.alpha > 0.02, let v = w.view, bounds.width > 0 else {
            web.place(nil,in:bounds); return false
        }
        func eye(_ side:Float,_ center:V2) -> [CGPoint]? {
            var out:[CGPoint] = []
            for q in Web.points {
                let p = V2(v.c.x+(q.x*2-1)*v.h.x,v.c.y+(1-q.y*2)*v.h.y)*w.size
                let e = head.local(w.pose.p+w.pose.x*p.x+w.pose.y*p.y-head.p)-V3(side*u.warp.z,0,0)
                guard e.z < -0.12 else { return nil }
                let mm = throughLens(V2(e.x,e.y)/(-e.z),V2(u.warp.x,u.warp.y))*u.display.w+center
                out.append(CGPoint(x:bounds.width*(0.5+CGFloat(mm.x/u.display.x)),y:bounds.height*(0.5-CGFloat(mm.y/u.display.y))))
            }
            return out
        }
        guard let l = eye(-1,V2(u.centers.x,u.centers.y)), let r = eye(1,V2(u.centers.z,u.centers.w)) else { web.place(nil,in:bounds); return false }
        web.place((l,r),in:bounds)
        return true
    }
    private func handScene(_ base:Uniforms,_ now:Double,_ time:Double) -> (Uniforms,[[Bone]]) {
        var u = base
        var bones:[[Bone]] = []
        for (i,h) in hands.slots.enumerated() {
            let (list,index,thumb) = h.alive(now) ? Self.bones(h,head,time,now) : ([],nil,nil)
            bones.append(list)
            let showTips = h.canPoint(now) || h.pinch.closed || h.twoFingerScrolling
            let away = V2(9,9), a = showTips ? (index ?? away) : away, b = showTips ? (thumb ?? away) : away
            // Negative charge signals Two-Finger Scroll cyan feedback in Shaders.metal without altering Uniforms layout.
            let charge = h.twoFingerScrolling ? -max(0.35, h.scrollProgress) : (h.pinch.closed ? Float(1.0) : h.pinch.progress)
            let look = SIMD4(list.isEmpty ? 0 : h.fade(now),charge,h.palmScale,h.depth ?? 0)
            let tips = SIMD4(a.x,a.y,b.x,b.y)
            if i == 0 { u.handA = look; u.tipsA = tips } else { u.handB = look; u.tipsB = tips }
        }
        u.palm = SIMD4(0,0,0,0)
        return (u,bones)
    }

    private static let links:[(Int,Int,Float,Float)] = [
        (0,1,0.17,0.15),(1,2,0.15,0.115),(2,3,0.115,0.10),(3,4,0.10,0.085),
        (0,5,0.17,0.13),(0,9,0.17,0.13),(0,13,0.17,0.12),(0,17,0.16,0.11),(5,9,0.12,0.12),(9,13,0.12,0.11),(13,17,0.11,0.10),(2,5,0.11,0.11),
        (5,6,0.115,0.10),(6,7,0.10,0.09),(7,8,0.09,0.078),(9,10,0.115,0.10),(10,11,0.10,0.09),(11,12,0.09,0.078),
        (13,14,0.11,0.095),(14,15,0.095,0.085),(15,16,0.085,0.075),(17,18,0.095,0.085),(18,19,0.085,0.075),(19,20,0.075,0.068)]
    private static func bones(_ h:TrackedHand,_ head:Pose,_ time:Double,_ now:Double) -> ([Bone],V2?,V2?) {
        let points = (0..<21).map { i in now-h.ok[i] < 0.40 ? head.project(h.joints[i].at(time)) : nil }
        let s = h.palmScale
        let list = links.compactMap { a,b,r0,r1 -> Bone? in
            guard let p = points[a], let q = points[b] else { return nil }
            return Bone(ab:SIMD4(p.x,p.y,q.x,q.y),r:SIMD4(r0*s,r1*s,0.07*s,0))
        }
        return (list,points[Joint.indexTip],points[Joint.thumbTip])
    }

    #if targetEnvironment(simulator)
    /// Pretend hands and taps for simulator pictures. Never part of the iPhone build.
    private var acted = false
    private func pretend(_ now:Double) {
        let t = now-began, args = ProcessInfo.processInfo.arguments
        guard t > 6 else { return }
        if !acted {
            acted = true
            if args.contains("--web") { launch("movies") }
            if args.contains("--youtube") { launch("youtube") }
            if args.contains("--windows") { launch("anime"); launch("movies"); launch("games"); launch("pc") }
            if args.contains("--keys") { launch("browser"); if let id = web.live { keys(for:id,address:true); typed = "hello" } }
            if args.contains("--games") { launch("games"); single(.memory,Faces.memoryHalf,Faces.memory); bubbles.start(now) }
            if args.contains("--cinema") { launch("movies"); if let id = web.live { desk.cinema(id,head:head) } }
        }
        guard !args.contains("--windows"), !args.contains("--cinema") else { return }
        let shape:[V2] = [V2(0.42,-1.55),V2(0.12,-1.25),V2(-0.12,-0.85),V2(-0.18,-0.48),V2(-0.13,-0.18),
            V2(0.10,-0.62),V2(0.02,-0.30),V2(-0.01,-0.13),V2(0,0),V2(0.32,-0.60),V2(0.34,-0.28),V2(0.33,-0.38),V2(0.31,-0.52),
            V2(0.52,-0.64),V2(0.54,-0.38),V2(0.53,-0.50),V2(0.50,-0.62),V2(0.70,-0.74),V2(0.73,-0.55),V2(0.71,-0.62),V2(0.68,-0.72)]
        let front = desk.apps.last ?? desk[Desk.dockID]!
        let at = head.project(front.pose.p+front.pose.x*0.08+front.pose.y*(-0.08)-head.p) ?? V2(0,0)
        let joints = shape.map { Optional(at+$0*0.21) }
        hands.ingest([HandObservation(joints:joints,side:.right,depth:0.45,tipDepth:nil)],head:head,at:now)
    }
    #endif
}

/// The 3D picture on top, the live website underneath.
final class HeadsetView: UIView {
    let picture:MTKView
    let web:UIView
    init(_ headset:Headset) {
        picture = MTKView(frame:.zero,device:headset.renderer?.device); web = headset.web.base
        super.init(frame:.zero)
        backgroundColor = .black
        picture.colorPixelFormat = .bgra8Unorm
        picture.framebufferOnly = true
        picture.autoResizeDrawable = false
        picture.preferredFramesPerSecond = 60
        picture.clearColor = MTLClearColor(red:0,green:0,blue:0,alpha:1)
        // The lens check stays opaque so it is drawn exactly as in v0.4.
        picture.isOpaque = headset.mode == .grid
        picture.backgroundColor = headset.mode == .grid ? .black : .clear
        picture.delegate = headset
        addSubview(web); addSubview(picture)
    }
    required init?(coder:NSCoder) { nil }
    override func layoutSubviews() { super.layoutSubviews(); picture.frame = bounds }
}
struct HeadsetSurface: UIViewRepresentable {
    let headset:Headset
    func makeUIView(context:Context) -> HeadsetView { HeadsetView(headset) }
    func updateUIView(_ v:HeadsetView,context:Context) {}
    static func dismantleUIView(_ v:HeadsetView,coordinator:()) { v.picture.isPaused = true; v.picture.delegate = nil }
}
