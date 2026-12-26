import ARKit
import AudioToolbox
import AVFoundation
import MetalKit
import SwiftUI

/// Runs one headset session. ARKit provides 6DoF room tracking, 60 fps passthrough, and on-demand QR PC pairing.
@MainActor final class Headset: NSObject, ARSessionDelegate, MTKViewDelegate {
    enum Mode { case live, grid, demo }
    let mode:Mode
    let renderer:Renderer?
    var onExit:(()->Void)?
    private let ar = ARSession()
    private nonisolated let qr = QREye()
    private let arQueue = DispatchQueue(label:"cozzy.room",qos:.userInteractive)
    private var lens = Lens.load()
    private var prefs = CozzyPrefs.load()
    private var desk = Desk(dock:Faces.dock)
    private var padEngine = PadEngine()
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
    private var typed = "", typingInto:Int?, address = false, keyLayer = 0, keyShifted = false
    private let pc = PCLink()
    private var pcStatus = "", pcFrame:CVPixelBuffer?, pcOn = false, pcTries = 0.0, pcAutoPadApplied = false
    private let vrPlayer = VRVideoPlayer()
    private var vrDim:VRDimension = .off, vrOrigin = Pose(), vrNeedsOrigin = false, vrSourceWebID:Int? = nil, initialVRURL:URL? = nil, lastVRError = ""
    private var worldEngine = WorldEngine(), worldActive = false, startInWorld = false
    private var prevHeadPose:Pose?
    private var pcOrigin = V3(0,0,0), pcHolding = false, pcHoldAt = V2(0.5,0.5), pcHoldSent = 0.0
    // Controller & ambient state.
    private var lastHoverID = -1, lastHoverSpot = -1, lastGrabID:Int? = nil, lastPCPadSent = 0.0, lastPCPadKey = ""
    private var lastPadConnected:Bool? = nil, lastPadLabel = ""
    private var prevGridPad = PadInput()
    private var clockText = "", clockAt = -100.0
    private let clockFmt:DateFormatter = { let f = DateFormatter(); f.dateFormat = "h:mm a"; return f }()

    init(mode:Mode,vrURL:URL? = nil,startWorld:Bool = false) {
        self.mode = mode
        self.initialVRURL = vrURL
        self.startInWorld = startWorld
        renderer = Renderer()
        super.init()
        applyPrefs()
        ar.delegate = self
        ar.delegateQueue = arQueue
        web.wantsKeys = { [weak self] id in self?.keys(for:id,address:false) }
        web.wantsFullscreen = { [weak self] id in self?.toggleWebFullscreen(id) }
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
        PadHost.shared.refresh()
        Report.shared.begin("Cozzy AR \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")), iOS \(UIDevice.current.systemVersion)")
        Report.shared.note("controller: \(PadHost.shared.connected ? PadHost.shared.controllerName : "none wired/BT yet")")
        if renderer == nil { Report.shared.note("graphics could not start") }
        if mode == .live { runCamera(fresh:true) }
    }
    func pause() {
        guard running else { return }
        running = false
        ar.pause()
        qr.reset()
        UIApplication.shared.isIdleTimerDisabled = false
        Report.shared.note("paused")
    }
    func resume() {
        guard !running else { return }
        running = true
        lastPicture = CACurrentMediaTime()
        lens = Lens.load()
        prefs = CozzyPrefs.load()
        applyPrefs()
        UIApplication.shared.isIdleTimerDisabled = true
        if mode == .live { runCamera(fresh:false) }
        Report.shared.note("resumed")
    }
    func stop() {
        guard running || startedOnce else { return }
        running = false
        startedOnce = false
        ar.pause()
        qr.code = nil
        qr.reset()
        if pcOn { pc.sendGamepadReset(); pc.setRelayPaused(false) }
        vrPlayer.stop()
        web.closeAll(); pc.stop(); pcOn = false; pcFrame = nil; pcAutoPadApplied = false
        UIApplication.shared.isIdleTimerDisabled = false
        Report.shared.end()
    }
    private func applyPrefs() {
        padEngine.pointerSpeed = prefs.pointerSpeed
        padEngine.scrollSpeed = prefs.scrollSpeed
        padEngine.invertScroll = prefs.invertScroll
        web.adBlockEnabled = prefs.adBlock
    }
    private func fresh() {
        lens = Lens.load()
        prefs = CozzyPrefs.load()
        if pcOn { pc.sendGamepadReset(); pc.setRelayPaused(false) }
        vrPlayer.stop()
        vrDim = .off; vrNeedsOrigin = false; vrSourceWebID = nil; lastVRError = ""
        worldActive = false; worldEngine = WorldEngine()
        web.closeAll(); pc.stop(); pcOn = false; pcFrame = nil; pcAutoPadApplied = false; prevHeadPose = nil; qr.code = nil
        desk = Desk(dock:Faces.dock); desk.dimGoal = initialVRURL == nil ? prefs.defaultMood : 0
        padEngine = PadEngine(); applyPrefs()
        anchors = [:]; painted = [:]; pictures = [:]
        bubbles.stop(); typingInto = nil; prevGridPad = PadInput()
        qr.reset()
        if startInWorld {
            enterOpenWorld()
        } else if let vrURL = initialVRURL {
            vrOrigin = horizontalPose(head)
            vrNeedsOrigin = true
            vrPlayer.open(url:vrURL,securityScoped:true,play:true)
            vrDim = .sphere360
            desk.showDock(false,head:head)
            say("360° VR Sphere · R1: 360°/3D/180° · △ Recenter · ○ Exit",3.5)
        } else if mode == .grid {
            say("Check Lenses · D-Pad: Sep & Focus · L1/R1: Warp · ✕/○ Save",4.0)
        }
    }
    private func runCamera(fresh:Bool) {
        guard ARWorldTrackingConfiguration.isSupported else { Report.shared.note("room tracking is not supported here"); return }
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravity
        c.isAutoFocusEnabled = true
        if let fastest = ARWorldTrackingConfiguration.supportedVideoFormats
            .filter({ $0.framesPerSecond >= 60 })
            .max(by:{ $0.imageResolution.width*$0.imageResolution.height < $1.imageResolution.width*$1.imageResolution.height }) {
            c.videoFormat = fastest
        }
        ar.run(c,options:fresh ? [.resetTracking,.removeExistingAnchors] : [])
        let size = c.videoFormat.imageResolution
        Report.shared.note("camera \(Int(size.width))x\(Int(size.height)) at \(c.videoFormat.framesPerSecond)")
    }

    // Room queue. Only hands the picture to QREye when PC pairing is actively searching.
    nonisolated func session(_ session:ARSession,didUpdate frame:ARFrame) { qr.offer(frame) }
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
            self.anchors = [:]; self.qr.reset(); self.regather = true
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
        if view.preferredFramesPerSecond != 60 { view.preferredFramesPerSecond = 60 }
        let renderScale:CGFloat = mode == .grid ? 0.9 : (mode == .live ? (heat >= ProcessInfo.ThermalState.critical.rawValue ? 0.75 : (heat >= ProcessInfo.ThermalState.serious.rawValue ? 0.85 : 1)) : 1)
        let size = viewport((view.window?.screen ?? UIScreen.main).nativeBounds.size,scale:renderScale)
        if view.drawableSize != size { view.drawableSize = size }

        Report.shared.doing("room")
        var picture = RoomPicture.none, steady = false, tracking = "starting"
        if mode == .live, let frame = ar.currentFrame {
            let time = frame.timestamp
            if time != lastPicture { lastPicture = time }
            cam = calibration(frame.camera)
            if case .notAvailable = frame.camera.trackingState {} else {
                head = Pose(frame.camera.transform)
                if vrNeedsOrigin { vrOrigin = horizontalPose(head); vrNeedsOrigin = false }
            }
            if case .normal = frame.camera.trackingState { steady = true; errorRetries = 0 }
            tracking = Self.name(frame.camera.trackingState)
            picture = .camera(frame.capturedImage)
            if !anchors.isEmpty {
                for a in frame.anchors {
                    if let id = anchors.first(where:{ $0.value.identifier == a.identifier })?.key {
                        desk.settle(id,Pose(a.transform).p,skipID:padEngine.grabbingID)
                    }
                }
            }
            if regather, steady, now-began > 1 {
                regather = false
                for id in desk.bringAll(head:head) { pin(id) }
                desk.showDock(true,head:head); pin(Desk.dockID)
            }
        }
        #if targetEnvironment(simulator)
        if mode == .demo { picture = still; steady = true; tracking = "good"; pretend(now) }
        #endif

        Report.shared.doing("gamepad")
        let btPad = PadHost.shared.sample()
        if mode == .grid {
            stepGridCalibration(btPad,now:now)
            let gridSheets = now < messageUntil ? [toastSheet()] : []
            let u = scene(view,now)
            if view.presentsWithTransaction != false { view.presentsWithTransaction = false }
            _ = renderer.render(view,u,gridSheets,[],.none,together:false)
            return
        }
        let allowPCRelay = !padEngine.pcGameMode
        let pcPadFresh = (allowPCRelay && pcOn && now - pc.pcPadAt < 0.8) ? pc.pcPad : nil
        let padInput = btPad.connected ? btPad : (pcPadFresh ?? btPad)
        if lastPadConnected != padInput.connected || lastPadLabel != padInput.name {
            lastPadConnected = padInput.connected; lastPadLabel = padInput.name
            Report.shared.note("controller active: \(padInput.connected ? padInput.name : "disconnected")")
        }

        if worldActive {
            let events = worldEngine.step(dt:1.0/60.0,input:padInput,head:head)
            for ev in events {
                switch ev {
                case .collected(let c,let tot):
                    pop()
                    say("Crystal \(c)/\(tot) collected!",2.0)
                case .completed:
                    buzz(1.0)
                    say("All 12 Crystals Found! Press △ for New World",4.5)
                case .jumped:
                    buzz(0.35)
                case .pulsed:
                    click()
                case .timeChanged(let tod):
                    click()
                    say("Sky: \(tod.label)",1.8)
                case .reset:
                    click()
                    say("Sky Islands Reset · 12 Crystals ready",2.2)
                case .exit:
                    click()
                    worldActive = false
                    if startInWorld {
                        DispatchQueue.main.async { [weak self] in self?.onExit?() }
                    } else {
                        desk.summonDock(head:head); pin(Desk.dockID)
                    }
                    return
                }
            }
            let wSheets = now < messageUntil ? [toastSheet()] : []
            var wOrbs = worldEngine.nearestCrystalOrbs(limit:7).map { OrbData(at:SIMD4($0.pos,$0.radius),tint:SIMD4($0.color,1)) }
            if worldEngine.pulse.active {
                wOrbs.append(OrbData(at:SIMD4(worldEngine.pulse.pos,0.42),tint:SIMD4(0.45,1.0,0.95,1)))
            }
            var wu = scene(view,now)
            let wb = worldEngine.viewBasis(head:head)
            wu.vrX = SIMD4(wb.x,0)
            wu.vrY = SIMD4(wb.y,0)
            wu.vrZ = SIMD4(wb.z,0)
            wu.worldPos = SIMD4(worldEngine.playerPos,Float(worldEngine.timeOfDay.rawValue))
            if view.presentsWithTransaction != false { view.presentsWithTransaction = false }
            web.placeAll([],in:view.bounds)
            if !renderer.render(view,wu,wSheets,wOrbs,.none,together:false,vrTexture:nil,vrMode:5) { Report.shared.skip() }
            return
        }
        let hasImmersiveSphere = (vrDim != .off) && !desk.wins[0].shown && !desk.wins.contains { $0.shown && $0.kind == .keyboard }
        let hasPortal = !desk.wins[0].shown && vrDim == .off && desk.apps.contains { $0.vr360 && $0.shown }
        for action in padEngine.step(now,input:padInput,head:head,steady:steady,desk:&desk,bubblesPlaying:bubbles.playing,vrImmersive:hasImmersiveSphere || hasPortal) {
            react(action,now)
        }
        for id in anchors.keys where desk[id] == nil { unpin(id) }
        painted = painted.filter { desk[$0.key] != nil }; pictures = pictures.filter { desk[$0.key] != nil }

        Report.shared.doing("games")
        _ = bubbles.step(now,head:head,tips:[])
        memory.step(now)
        streamPC(now)

        // Drive head-tracked 360-degree panning inside YouTube/WebGL 360 portals when active.
        if mode != .grid, hasPortal, let w360 = desk.apps.first(where:{ $0.vr360 && $0.shown }), let prev = prevHeadPose {
            let d = headLookDelta(from:prev,to:head)
            let yaw = min(0.18,max(-0.18,d.x))
            let pitch = min(0.18,max(-0.18,d.y))
            if abs(yaw) > 0.0008 || abs(pitch) > 0.0008 {
                web.panDrag(w360.id,-yaw*380,pitch*380)
            }
        }
        prevHeadPose = head

        Report.shared.doing("text")
        var vrTex:MTLTexture? = nil
        var activeVRMode:VRDimension = .off
        if !desk.wins[0].shown && !desk.wins.contains(where:{ $0.shown && $0.kind == .keyboard }) {
            if pc.vr && vrDim == .steamVR, let f = pcFrame {
                vrTex = renderer.wrap(f); activeVRMode = .steamVR
            } else if pcOn && !pc.vr && vrDim != .off && vrDim != .steamVR, let f = pcFrame {
                vrTex = renderer.wrap(f); activeVRMode = vrDim
            } else if vrPlayer.hasVideo && vrDim != .off && vrDim != .steamVR {
                if let pb = vrPlayer.copyFrame() {
                    vrTex = renderer.wrap(pb); activeVRMode = vrDim
                } else if let err = vrPlayer.errorMessage, err != lastVRError {
                    lastVRError = err
                    Report.shared.note("VR video error: \(err)")
                    say("VR video failed: \(err)",4.0)
                }
            }
        }
        let sheets = self.sheets(now,tracking:tracking,steady:steady,pad:padInput,immersiveVR:activeVRMode != .off,portal:hasPortal)
        Report.shared.doing("website")
        let u = scene(view,now)
        let showing = (activeVRMode == .off) && placeWeb(view,u)
        Report.shared.doing("drawing")
        let orbs = bubbles.balls.prefix(8).map { b -> OrbData in
            let c = [SIMD3<Float>(0.35,0.75,1),SIMD3(1,0.45,0.7),SIMD3(0.45,1,0.65),SIMD3(1,0.78,0.35)][b.tint%4]
            let age = Float(now-b.born)
            return OrbData(at:SIMD4(head.local(b.p-head.p),b.r*ramp(0,0.35,age)+0.001),tint:SIMD4(c,1-ramp(8.2,9,age)))
        }
        if view.presentsWithTransaction != showing { view.presentsWithTransaction = showing }
        if !renderer.render(view,u,sheets,orbs,picture,together:showing,vrTexture:vrTex,vrMode:activeVRMode.rawValue) { Report.shared.skip() }
        let padTag = padInput.connected ? padInput.name : "no-pad"
        Report.shared.frame("room \(tracking), windows \(desk.apps.count), heat \(heat), \(padTag)")
    }

    private func click() {
        if prefs.haptics { bump.impactOccurred() }
        if prefs.sounds { AudioServicesPlaySystemSound(1104) }
    }
    private func buzz(_ intensity:CGFloat = 0.55) {
        if prefs.haptics { bump.impactOccurred(intensity:intensity) }
    }
    private func pop() {
        let boost = min(1,0.75+0.08*Float(bubbles.streak))
        if prefs.haptics { bump.impactOccurred(intensity:CGFloat(boost)) }
        if prefs.sounds { AudioServicesPlaySystemSound(bubbles.streak >= 3 ? 1307 : 1306) }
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

    private func unpin(_ id:Int) {
        guard let old = anchors.removeValue(forKey:id) else { return }
        ar.remove(anchor:old)
    }
    private func pin(_ id:Int) {
        unpin(id)
        guard mode == .live, let w = desk[id] else { return }
        let a = ARAnchor(name:"window",transform:w.goal.matrix)
        anchors[id] = a
        ar.add(anchor:a)
    }

    private func react(_ action:PadEngine.Action,_ now:Double) {
        switch action {
        case .tap(let id,let spot): click(); tap(id,spot,now)
        case .click(let id,let p):
            click()
            if web.has(id) { web.click(id,p) }
            else if desk[id]?.kind == .pc { pc.command("click",at:p) }
        case .webDragBegan(let id,let p):
            if web.has(id) { web.dragDown(id,p) }
        case .webDrag(let id,let p):
            if web.has(id) { web.dragMove(id,p) }
        case .webDragEnded(let id,let p):
            if web.has(id) { web.dragUp(id,p) }
        case .rightClick(let id,let p):
            click()
            if desk[id]?.kind == .pc { pc.command("right",at:p) }
        case .pcHover(let id,let p):
            if desk[id]?.kind == .pc { pc.hover(p) }
        case .dragBegan(let id,let p):
            if desk[id]?.kind == .pc { pcHolding = true; pcHoldAt = p; pcHoldSent = now; pc.command("hold",at:p) }
        case .drag(let id,let p,_):
            if desk[id]?.kind == .pc { pcHoldAt = p; pcHoldSent = now; pc.command("move",at:p) }
        case .dragEnded(let id,let p):
            if desk[id]?.kind == .pc { pcHolding = false; pc.command("release",at:p) }
        case .scroll(let id,let p,let d):
            if web.has(id) { web.scroll(id,p,d) }
        case .pcScroll(let id,let p,let cmd):
            if desk[id]?.kind == .pc { pc.command(cmd,at:p) }
        case .grabbed(let id):
            lastGrabID = id
            buzz(0.55)
        case .placed(let id):
            if lastGrabID == id { buzz(0.35); lastGrabID = nil }
            pin(id)
        case .shoot(let ray):
            if bubbles.shoot(head.p,ray,at:now) { pop() }
        case .playPause:
            click()
            if vrPlayer.hasVideo && vrDim != .off {
                vrPlayer.togglePlay()
                say(vrPlayer.isPlaying ? "Playing" : "Paused",1.5)
            } else if let id = web.liveFocus ?? desk.apps.last(where:{ $0.kind == .web })?.id {
                web.play(id)
            }
        case .vrCycleMode:
            if vrDim != .off && vrDim != .steamVR {
                click()
                let next = vrDim.nextVideoMode
                vrDim = next == .off ? .sphere360 : next
                say("VR Mode: \(vrDim.label)",2.0)
            } else if desk.apps.contains(where:{ $0.vr360 && $0.shown }) {
                click()
                say("Web 360° Portal · Use VR Video or PC VR for 3D SBS/TB",2.6)
            }
        case .vrSeek(let dt):
            if vrPlayer.hasVideo && vrDim != .off {
                click()
                vrPlayer.seek(by:dt)
                say(dt > 0 ? "+10s" : "-10s",1.2)
            } else if let w360 = desk.apps.first(where:{ $0.vr360 && $0.shown }) {
                click()
                web.seek(w360.id,by:dt)
                say(dt > 0 ? "+10s" : "-10s",1.2)
            }
        case .back:
            click()
            if let kbd = desk.wins.first(where:{ $0.shown && $0.kind == .keyboard }) {
                desk.close(kbd.id); typingInto = nil
            } else if vrDim != .off {
                if initialVRURL != nil {
                    vrPlayer.stop(); vrDim = .off
                    DispatchQueue.main.async { [weak self] in self?.onExit?() }
                } else {
                    vrDim = .off
                    if vrPlayer.hasVideo { vrPlayer.stop(); vrSourceWebID = nil }
                    desk.summonDock(head:head); pin(Desk.dockID)
                }
            } else if desk.wins[0].shown && !desk.following {
                desk.showDock(false,head:head)
            } else if let id = web.liveFocus ?? desk.apps.last(where:{ $0.kind == .web })?.id {
                if desk[id]?.vr360 == true {
                    desk.set360(id,on:false,head:head); pin(id)
                    web.panReset(id); web.setFullscreen(id,on:false)
                } else if desk[id]?.cinema != nil {
                    desk.cinema(id,head:head); pin(id)
                    web.setFullscreen(id,on:false)
                } else if web.canGoBack(id) {
                    web.back(id)
                } else {
                    desk.summonDock(head:head); pin(Desk.dockID)
                }
            } else if let modal = desk.apps.last(where:{ $0.kind == .memory || $0.kind == .bubbles }) {
                close(modal.id)
            } else {
                desk.summonDock(head:head); pin(Desk.dockID)
            }
        case .bringAll:
            click()
            if vrDim != .off {
                vrOrigin = horizontalPose(head)
                say("VR view recentered",1.8)
            } else {
                for id in desk.bringAll(head:head) { pin(id) }
            }
        case .toggleDock:
            click()
            if initialVRURL != nil {
                vrPlayer.stop(); vrDim = .off
                DispatchQueue.main.async { [weak self] in self?.onExit?() }
            } else {
                let show = !desk.wins[0].shown
                if show { desk.summonDock(head:head); pin(Desk.dockID) }
                else { desk.showDock(false,head:head) }
            }
        case .cycleMood:
            click()
            desk.dimGoal = nextMood(desk.dimGoal)
        case .togglePCGameMode:
            buzz(0.80)
            pc.setRelayPaused(padEngine.pcGameMode)
            if !padEngine.pcGameMode { pc.sendGamepadReset() }
            say(padEngine.pcGameMode ? "PC Gamepad Mode ON · Hold Share+Options to return" : "PC Mouse Mode",2.5)
        case .pcPad(let input):
            let pkt = input.encodeForPC()
            if (pkt != lastPCPadKey && now - lastPCPadSent >= 0.015) || (now - lastPCPadSent >= 0.12) {
                lastPCPadKey = pkt; lastPCPadSent = now
                pc.sendGamepad(input)
            }
        case .pcPadReset:
            lastPCPadKey = ""
            pc.sendGamepadReset()
            pc.setRelayPaused(false)
        case .exit:
            click()
            DispatchQueue.main.async { [weak self] in self?.onExit?() }
        }
        lastGrabID = padEngine.grabbingID
    }

    private func tap(_ id:Int,_ spot:String,_ now:Double) {
        guard let w = desk[id] else { return }
        Report.shared.note("\(w.kind) \(w.kind == .keyboard ? "key" : spot)")
        switch w.kind {
        case .launcher: launch(spot)
        case .keyboard: key(spot,id)
        case .web:
            if spot != "close" { web.focus(id) }
            switch spot {
            case "tabprev":
                desk.change(id) { $0.tabs?.stepVisible(-1) }
                if let tabID = desk[id]?.tabs?.current?.id { web.selectTab(winID:id,tabID:tabID) }
            case "tab0","tab1","tab2":
                if let slot = Int(spot.dropFirst(3)) {
                    var picked:Int?
                    desk.change(id) { picked = $0.tabs?.select(slot:slot) }
                    if let picked { web.selectTab(winID:id,tabID:picked) }
                }
            case "newtab":
                let site = web.site(id) ?? .browser
                let useDesk = desk[id]?.tabs?.current?.desktop ?? prefs.desktopBrowser
                var newID:Int?
                desk.change(id) { newID = $0.tabs?.add(title:site.rawValue.capitalized,desktop:useDesk) }
                if let newID { web.addTab(winID:id,tabID:newID,site,desktop:useDesk) }
            case "newwin":
                launch((web.site(id) ?? .browser).rawValue)
            case "closetab":
                var res:(closed:Int,next:Int?)?
                desk.change(id) { res = $0.tabs?.closeActive() }
                if let res {
                    web.closeTab(winID:id,tabID:res.closed,nextTabID:res.next)
                    if res.next == nil { close(id) }
                }
            case "desktop":
                web.toggleDesktop(id)
                desk.change(id) {
                    if let cur = $0.tabs?.current?.id { $0.tabs?.update(cur) { $0.desktop.toggle() } }
                }
            case "mute":
                web.toggleMute(id)
                desk.change(id) {
                    if let cur = $0.tabs?.current?.id { $0.tabs?.update(cur) { $0.muted.toggle() } }
                }
            case "back": web.back(id)
            case "home": web.home(id)
            case "apps":
                vrDim = .off
                if vrPlayer.hasVideo { vrPlayer.stop(); vrSourceWebID = nil }
                desk.summonDock(head:head); pin(Desk.dockID)
            case "vr360":
                toggleWebVR360(id)
            case "play": web.play(id)
            case "address": keys(for:id,address:true)
            case "type": keys(for:id,address:false)
            case "cinema": toggleWebFullscreen(id)
            default: close(id)
            }
        case .pc:
            switch spot {
            case "apps":
                vrDim = .off
                desk.summonDock(head:head); pin(Desk.dockID)
            case "gamepad":
                if pcOn {
                    padEngine.pcGameMode.toggle()
                    pc.setRelayPaused(padEngine.pcGameMode)
                    if !padEngine.pcGameMode { pc.sendGamepadReset() }
                    say(padEngine.pcGameMode ? "PC Gamepad Mode ON · Hold Share+Options to return" : "PC Mouse Mode",2.5)
                } else {
                    say("Scan QR code on PC first",2.5)
                }
            case "up","down": pc.command(spot,at:V2(0.5,0.5))
            case "right": pc.command("right",at:V2(0.5,0.5))
            case "type": keys(for:id,address:false)
            case "vr360":
                guard pcOn else { say("Scan QR code on PC first",2.5); break }
                if pc.vr {
                    vrDim = vrDim == .steamVR ? .off : .steamVR
                    say(vrDim == .steamVR ? "SteamVR 360° Full View" : "Floating VR Window",2.2)
                } else {
                    vrOrigin = horizontalPose(head)
                    vrDim = (vrDim == .off || vrDim == .steamVR) ? .sphere360 : vrDim.nextVideoMode
                    if vrDim != .off {
                        desk.showDock(false,head:head)
                        say("My PC VR: \(vrDim.label) · R1 cycles · ○ exits",2.8)
                    } else {
                        say("My PC Flat View",1.8)
                    }
                }
            case "cinema":
                if pc.vr {
                    vrDim = vrDim == .steamVR ? .off : .steamVR
                    say(vrDim == .steamVR ? "SteamVR 360° Full View" : "Floating VR Window",2.2)
                } else {
                    vrDim = .off
                    desk.cinema(id,head:head); pin(id)
                }
            default:
                padEngine.pcGameMode = false; pcAutoPadApplied = false
                vrDim = .off
                pc.sendGamepadReset()
                pc.setRelayPaused(false)
                close(id); pc.stop(); pcOn = false; pcFrame = nil; qr.code = nil
            }
        case .bubbles:
            switch spot {
            case "bubbles": if bubbles.playing { bubbles.stop() } else { bubbles.start(now) }
            case "world": enterOpenWorld()
            case "memory": single(.memory,Faces.memoryHalf,Faces.memory)
            default: bubbles.stop(); close(id)
            }
        case .memory:
            if spot == "close" { close(id) } else if spot == "new" { memory = Memory(); memoryCount += 1 }
            else if let i = Int(spot.dropFirst(4)) { memory.flip(i,now) }
        case .hud: break
        }
    }

    private func enterOpenWorld() {
        bubbles.stop()
        vrPlayer.stop()
        vrDim = .off
        worldEngine = WorldEngine()
        worldActive = true
        desk.showDock(false,head:head)
        say("Sky Islands 360° · L-Stick Move · ✕ Jump · R2 Glide · □ Pulse · R1 Sky",4.2)
    }

    private func toggleWebVR360(_ id:Int) {
        if vrDim != .off && vrSourceWebID == id {
            vrDim = .off; vrPlayer.stop(); vrSourceWebID = nil
            return
        }
        if desk[id]?.vr360 == true {
            desk.set360(id,on:false,head:head); pin(id)
            web.panReset(id); web.setFullscreen(id,on:false)
            return
        }
        web.extractDirectMedia(id) { [weak self] media in
            guard let self else { return }
            if let media {
                self.web.pauseMedia(id)
                self.vrSourceWebID = id
                self.vrOrigin = horizontalPose(self.head)
                self.vrPlayer.open(url:media.url,at:media.time,play:!media.paused)
                self.vrDim = .sphere360
                self.desk.showDock(false,head:self.head)
                self.say("360° VR Sphere · R1: 360°/3D/180° · △ Recenter · ○ Exit",3.2)
            } else {
                self.web.vrStatus(id) { [weak self] st in
                    guard let self else { return }
                    self.desk.set360(id,on:true,head:self.head); self.pin(id)
                    self.web.setFullscreen(id,on:true)
                    self.desk.showDock(false,head:self.head)
                    Report.shared.note("web 360 portal: is360=\(st.is360) \(st.width)x\(st.height) playing=\(st.playing)")
                    if st.is360 {
                        self.say("YouTube 360° VR Active · Turn head left/right/up/down",3.5)
                    } else {
                        self.say("Flat 2D video · Open a 360° video (Desktop ON) or VR file",3.8)
                    }
                }
            }
        }
    }

    private func toggleWebFullscreen(_ id:Int) {
        if vrDim != .off && vrSourceWebID == id {
            vrDim = .off; vrPlayer.stop(); vrSourceWebID = nil
            return
        }
        if desk[id]?.vr360 == true {
            desk.set360(id,on:false,head:head); pin(id)
            web.panReset(id); web.setFullscreen(id,on:false)
            return
        }
        if desk[id]?.cinema != nil {
            desk.cinema(id,head:head); pin(id)
            web.setFullscreen(id,on:false)
            return
        }
        web.vrStatus(id) { [weak self] st in
            guard let self else { return }
            if st.is360 {
                self.desk.set360(id,on:true,head:self.head); self.pin(id)
                self.web.setFullscreen(id,on:true)
                self.desk.showDock(false,head:self.head)
                Report.shared.note("auto 360 fullscreen: \(st.width)x\(st.height) playing=\(st.playing)")
                self.say("YouTube 360° VR Active · Turn head left/right/up/down",3.5)
            } else {
                self.desk.cinema(id,head:self.head); self.pin(id)
                self.web.setFullscreen(id,on:self.desk[id]?.cinema != nil)
            }
        }
    }

    private func close(_ id:Int) {
        let wasCinema = desk[id]?.cinema != nil || desk[id]?.vr360 == true
        if vrSourceWebID == id { vrDim = .off; vrPlayer.stop(); vrSourceWebID = nil }
        if typingInto == id { typingInto = nil; for w in desk.wins where w.kind == .keyboard { desk.close(w.id) } }
        web.panReset(id)
        desk.close(id); web.close(id); unpin(id)
        if wasCinema { desk.dimGoal = desk.apps.contains { $0.cinema != nil || $0.vr360 } ? 1 : 0 }
    }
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
            if pc.vr && pcFrame != nil { vrDim = .steamVR }
            if !pcOn { pcStatus = ""; findPC() }
        default:
            guard let site = Web.Site(rawValue:app) else { return }
            guard let id = desk.open(.web,half:Faces.screenHalf,spots:Faces.web,view:Faces.screenView,head:head) else { full(); return }
            if !prefs.desktopBrowser {
                desk.change(id) { $0.tabs = TabDeck(firstTitle:"Loading",desktop:false) }
            }
            pin(id)
            web.open(id,tabID:desk[id]?.tabs?.current?.id ?? 1,site,desktop:prefs.desktopBrowser)
        }
        desk.showDock(false,head:head)
    }

    // Typing.
    private func keys(for id:Int,address:Bool) {
        guard desk[id] != nil else { return }
        let isPC = desk[id]?.kind == .pc
        let open = desk.wins.contains { $0.kind == .keyboard && $0.shown }
        if open, typingInto == id, self.address == address { return }
        typingInto = id; self.address = address; typed = ""; keyShifted = false
        keyLayer = isPC ? 1 : 0
        pin(desk.openKeyboard(under:id,half:Faces.keyHalf,spots:keyLayer == 1 ? Faces.pcKeys : Faces.keys,head:head))
    }
    private func key(_ k:String,_ board:Int) {
        guard let id = typingInto else { desk.close(board); return }
        let toPC = desk[id]?.kind == .pc
        switch k {
        case "close": desk.close(board); typingInto = nil
        case "fn":
            keyLayer = 1 - keyLayer
            desk.change(board) { $0.spots = keyLayer == 1 ? Faces.pcKeys : Faces.keys }
        case "shift":
            keyShifted.toggle()
        case "go":
            if toPC { pc.key("Enter"); typed = "" }
            else {
                if address { web.go(id,typed) } else { web.fill(id,typed) }
                desk.close(board); typingInto = nil
            }
        case "erase": if toPC { pc.key("Erase") }; if !typed.isEmpty { typed.removeLast() }
        case "clear": typed = ""
        case "space": if toPC { pc.key("Space") }; if typed.count < 140 { typed += " " }
        default:
            let ch = (keyShifted && k.count == 1) ? k.uppercased() : k
            if toPC {
                pc.key(ch)
                if k.count == 1 && typed.count < 140 { typed += ch }
            } else {
                if ch.count == 1 && typed.count < 140 { typed += ch }
            }
            if keyShifted && k.count == 1 { keyShifted = false }
        }
    }

    // The PC screen.
    private func findPC() {
        qr.code = { [weak self] code in
            guard let self, self.running, !self.pcOn, CACurrentMediaTime() > self.pcTries else { return }
            self.pcTries = CACurrentMediaTime()+3
            self.pcStatus = "Connecting"
            do {
                try self.pc.connect(code) { [weak self] why in
                    guard let self else { return }
                    self.pc.stop(); self.pcOn = false; if self.vrDim == .steamVR || self.vrSourceWebID == nil { self.vrDim = .off }; self.pcFrame = nil; self.pcStatus = why; self.findPC()
                }
                self.pcOn = true; self.pcOrigin = self.head.p; self.qr.code = nil; self.click()
            } catch { self.pcStatus = error.localizedDescription }
        }
    }
    private func streamPC(_ now:Double) {
        guard pcOn else { return }
        if pc.consumeToggleGamepad() && padEngine.pcGameMode {
            padEngine.pcGameMode = false
            pc.sendGamepadReset()
            pc.setRelayPaused(false)
            say("PC Mouse Mode",2.0)
        }
        if pc.vr { pc.sendPose(head,origin:pcOrigin) }
        if pcHolding, now-pcHoldSent > 0.20 { pcHoldSent = now; pc.command("move",at:pcHoldAt) }
        if let f = pc.consume() {
            let firstVR = pc.vr && pcFrame == nil
            let firstDesktop = !pc.vr && pcFrame == nil
            pcFrame = f; pcStatus = pc.vr ? "SteamVR" : "My PC"
            if firstVR {
                vrDim = .steamVR
                vrOrigin = horizontalPose(head)
                desk.showDock(false,head:head)
                say("SteamVR 360° Mode · Hold Share+Opt = Xbox Pad · Options = Apps",3.2)
            } else if firstDesktop && prefs.autoPCGamepad && !pcAutoPadApplied {
                pcAutoPadApplied = true
                padEngine.pcGameMode = true
                pc.setRelayPaused(true)
                say("PC Gamepad Mode ON · Hold Share+Options to toggle",2.8)
            }
        }
        if now-pc.last > 6 { pc.stop(); pcOn = false; pcAutoPadApplied = false; if vrSourceWebID == nil && !vrPlayer.hasVideo { vrDim = .off }; pcHolding = false; pcFrame = nil; pcStatus = "The PC stopped answering."; findPC() }
    }

    private func stepGridCalibration(_ pad:PadInput,now:Double) {
        if !pad.connected { prevGridPad = pad; return }
        var changed = false
        let dl = pad.dpad.x < -0.5 && prevGridPad.dpad.x >= -0.5
        let dr = pad.dpad.x > 0.5 && prevGridPad.dpad.x <= 0.5
        let du = pad.dpad.y > 0.5 && prevGridPad.dpad.y <= 0.5
        let dd = pad.dpad.y < -0.5 && prevGridPad.dpad.y >= -0.5
        let l1 = pad.l1 && !prevGridPad.l1
        let r1 = pad.r1 && !prevGridPad.r1
        let yBtn = pad.y && !prevGridPad.y
        let exitBtn = (pad.a && !prevGridPad.a) || (pad.b && !prevGridPad.b)
        prevGridPad = pad
        if dl { lens.nudge(sepDelta:-0.5); changed = true }
        if dr { lens.nudge(sepDelta:0.5); changed = true }
        if du { lens.nudge(focalDelta:1); changed = true }
        if dd { lens.nudge(focalDelta:-1); changed = true }
        if l1 { lens.nudge(warpDelta:-0.05); changed = true }
        if r1 { lens.nudge(warpDelta:0.05); changed = true }
        if yBtn { lens = Lens(); changed = true }
        if changed {
            buzz(0.45)
            Lens.save(lens)
            say(String(format:"Sep %.1f mm · Focus %.0f mm · Warp %.2f×",lens.viewer.separation,lens.viewer.focal,lens.viewer.strength),3.2)
        }
        if exitBtn {
            click()
            Lens.save(lens)
            DispatchQueue.main.async { [weak self] in self?.onExit?() }
        }
    }

    private func toastSheet() -> Sheet {
        let label = paint(-99,"toast|\(message)") { Faces.drawToast(message) }
        var d = PanelData()
        d.pc = SIMD4(0,-0.25,-0.95,0.96)
        d.px = SIMD4(1,0,0,Faces.toastHalf.x)
        d.py = SIMD4(0,1,0,Faces.toastHalf.y)
        d.pn = SIMD4(0,0,1,0.030)
        d.spot = SIMD4(0,10,0.01,0.01)
        d.bar = SIMD4(0,10,0.001,0.001)
        d.look = SIMD4(1,0,1,0)
        return Sheet(data:d,label:label,media:nil)
    }

    // Drawing.
    private func paint(_ id:Int,_ key:String,_ draw:()->CGContext?) -> MTLTexture? {
        if let p = painted[id], p.key == key { return p.texture }
        let t = draw().flatMap { renderer?.upload($0) }
        painted[id] = (key,t)
        return t
    }
    private func hint(_ now:Double,tracking:String,steady:Bool,pad:PadInput) -> String {
        var next:String
        if padEngine.pcGameMode {
            next = "PC Gamepad Mode · Hold Share + Options (0.8s) for mouse/AR"
        } else if padEngine.reticle.exitProgress > 0.05 {
            if pad.menu && pad.options {
                next = "Toggling PC Gamepad Mode (\(Int((padEngine.reticle.exitProgress*100).rounded()))%)"
            } else {
                next = "Hold Options or Share to exit (\(Int((padEngine.reticle.exitProgress*100).rounded()))%)"
            }
        } else if padEngine.grabbingID != nil {
            next = "Moving window · R-Stick / 2-Finger up-down sets depth"
        } else if padEngine.precisionActive {
            next = "Precision aim · Release L2 for full speed"
        } else if pad.connected {
            next = "\(pad.name) · Touchpad/L-Stick aim · ✕ select · Share+Opt = PC Pad"
        } else {
            next = "Pair DualShock 4 via Bluetooth · or Start PC link"
        }
        if now-lastPicture > 1.5 && mode == .live { next = "Waiting for the camera" }
        else if !steady && mode == .live { next = tracking == "too dark or plain" ? "Turn on a light or look around" : "Look around slowly" }
        if now < messageUntil { next = message }
        if next != status { status = next; statusSince = now }
        if now-statusSince > 0.25 || shown.isEmpty { shown = next }
        return shown
    }
    private func sheets(_ now:Double,tracking:String,steady:Bool,pad:PadInput,immersiveVR:Bool = false,portal:Bool = false) -> [Sheet] {
        let words = hint(now,tracking:tracking,steady:steady,pad:pad)
        let clock = statusBar(now)
        let order = desk.wins.filter {
            guard $0.alpha > 0.005 else { return false }
            if immersiveVR { return $0.kind == .launcher || $0.kind == .keyboard }
            if portal { return $0.kind == .launcher || $0.kind == .keyboard || $0.vr360 }
            return true
        }.sorted { len($0.pose.p-head.p) > len($1.pose.p-head.p) }
        if let top = order.last, top.hover > 0.5, (top.id != lastHoverID || top.lit != lastHoverSpot) {
            lastHoverID = top.id; lastHoverSpot = top.lit
            buzz(0.32)
        } else if order.allSatisfy({ $0.hover < 0.2 }) { lastHoverID = -1; lastHoverSpot = -1 }
        var out = order.suffix(12).map { w in
            var d = PanelData(), label:MTLTexture?, media:MTLTexture?, content:Float = 0
            switch w.kind {
            case .launcher:
                label = paint(w.id,"\(clock)|\(words)|\(desk.dimGoal)") { Faces.drawDock(hint:words,mood:desk.dimGoal,clock:clock) }
            case .web:
                let isLive = web.isLive(w.id)
                let deskMode = web.isDesktop(w.id)
                let muted = web.isMuted(w.id)
                let title = isLive ? web.title(w.id) : "Sleeping · Press ✕"
                if isLive { content = 1 }
                else if let (image,n) = web.still(w.id) {
                    if pictures[w.id]?.key != n { pictures[w.id] = (n,picture(image)) }
                    media = pictures[w.id]?.texture; content = media == nil ? 0 : 2
                }
                let paused = !isLive && media == nil
                let tabVis = w.tabs?.visible(maxVisible:3) ?? []
                var tabTitles:[Int:String] = [:]
                for item in tabVis { tabTitles[item.tab.id] = web.tabTitle(w.id,tabID:item.tab.id) }
                let tabKey = tabVis.map { "\($0.tab.id):\($0.active ? 1 : 0):\(tabTitles[$0.tab.id] ?? "")" }.joined(separator:",")
                label = paint(w.id,"\(title)|\(w.cinema != nil)|\(w.vr360)|\(deskMode)|\(muted)|\(paused)|\(w.tabs?.count ?? 1)|\(tabKey)") {
                    Faces.drawWeb(title,tabs:w.tabs,tabTitles:tabTitles,cinema:w.cinema != nil,vr360:w.vr360,desktop:deskMode,muted:muted,paused:paused)
                }
            case .pc:
                let title = pcFrame != nil ? (pc.vr ? "SteamVR" : (padEngine.pcGameMode ? "PC Gamepad Active" : "My PC · Desktop")) : "Connect your PC"
                let activePCDim = (pcOn && !pc.vr && vrSourceWebID == nil && !vrPlayer.hasVideo) ? vrDim : .off
                label = paint(w.id,"\(title)|\(w.cinema != nil)|\(padEngine.pcGameMode)|\(pc.vr)|\(activePCDim.rawValue)") { Faces.drawPc(title,cinema:w.cinema != nil,gameMode:padEngine.pcGameMode,vrMode:pc.vr,vrDim:activePCDim) }
                if let f = pcFrame { media = renderer?.wrap(f) }
                else {
                    let key = pcStatus.hashValue
                    if pictures[w.id]?.key != key {
                        let lines = ["Connect your Windows PC","1. Run Start-PC.cmd in Cozzy PC folder","2. Pick [1] Desktop/Games or [2] SteamVR","3. Look at the QR code on monitor",pcStatus].filter { !$0.isEmpty }
                        pictures[w.id] = (key,Faces.drawPcHelp(lines).flatMap { renderer?.upload($0) })
                    }
                    media = pictures[w.id]?.texture
                }
                content = (pc.vr && pcFrame != nil) ? 3 : 2
            case .keyboard:
                let ask = typingInto.flatMap { desk[$0]?.kind } == .pc ? "PC Key / Text (tap PC for F1-F12 & Arrows)" : (address ? (typingInto.flatMap { web.site($0) } == .youtube ? "Search YouTube" : "Search or website") : "Type for this page")
                label = paint(w.id,"\(typed)|\(ask)|\(keyLayer)|\(keyShifted)") { Faces.drawKeyboard(typed,hint:ask,layer:keyLayer,shifted:keyShifted) }
            case .bubbles:
                let left = bubbles.left(now)
                label = paint(w.id,"\(bubbles.playing)|\(bubbles.score)|\(left)|\(bubbles.best)|\(bubbles.streak)|\(bubbles.bestStreak)") { Faces.drawGames(playing:bubbles.playing,score:bubbles.score,left:left,best:bubbles.best,streak:bubbles.streak,bestStreak:bubbles.bestStreak) }
            case .memory:
                label = paint(w.id,"\(memoryCount)|\(memory.open)|\(memory.done.sorted())|\(memory.moves)") { Faces.drawMemory(memory) }
            case .hud: break
            }
            if w.kind == .web && w.vr360 && portal {
                d.pc = SIMD4(0,0,-1,w.alpha)
                d.px = SIMD4(1,0,0,1.99)
                d.py = SIMD4(0,1,0,1.12)
                d.pn = SIMD4(0,0,1,0.001)
                d.look = SIMD4(0,1,1,1)
                d.view = SIMD4(0,0,1.99,1.12)
                return Sheet(data:d,label:label,media:media)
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
        if now < messageUntil && !message.isEmpty && !desk.wins[0].shown && out.count < 12 {
            out.append(toastSheet())
        }
        return out
    }
    private func picture(_ image:CGImage) -> MTLTexture? {
        guard let c = Renderer.canvas(min(1920,image.width),min(1080,image.height)) else { return nil }
        c.draw(image,in:CGRect(x:0,y:0,width:c.width,height:c.height))
        return renderer?.upload(c)
    }

    private func scene(_ view:MTKView,_ now:Double) -> Uniforms {
        var u = Uniforms()
        let native = (view.window?.screen ?? UIScreen.main).nativeBounds.size
        let wide = Float(max(native.width,native.height)), short = Float(min(native.width,native.height))
        u.display = lens.viewer.parameters(aspect:wide/max(1,short))
        u.centers = lens.viewer.centers()
        let w = lens.viewer.warp
        u.warp = SIMD4(w.x,w.y,lens.stereo ? lens.ipd/2000 : 0,1.2)
        u.cam = cam
        u.flags = SIMD4(mode == .grid ? 1 : 0,0,0,Float(now-began))
        u.mood = SIMD4(desk.dim,ramp(0,0.8,Float(now-began)),0,0)
        u.reticleDir = SIMD4(padEngine.reticle.ray,padEngine.reticle.depth)
        u.reticleState = SIMD4(padEngine.reticle.alpha,padEngine.reticle.press,padEngine.reticle.mode.rawValue,padEngine.reticle.exitProgress)
        u.vrX = SIMD4(vrOrigin.local(head.x),0)
        u.vrY = SIMD4(vrOrigin.local(head.y),0)
        u.vrZ = SIMD4(vrOrigin.local(head.z),0)
        return u
    }
    private func placeWeb(_ view:MTKView,_ u:Uniforms) -> Bool {
        let bounds = view.bounds
        guard mode != .grid, bounds.width > 0 else {
            web.placeAll([],in:bounds); return false
        }
        let dockOpen = desk.wins[0].shown
        func eye(_ w:Win,_ v:Area,_ side:Float,_ center:V2) -> [CGPoint]? {
            var out:[CGPoint] = []
            for q in Web.points {
                let e:V3
                if w.vr360 && !dockOpen {
                    e = V3((q.x*2-1)*1.99 - side*u.warp.z,(1-q.y*2)*1.12,-1.0)
                } else {
                    let p = V2(v.c.x+(q.x*2-1)*v.h.x,v.c.y+(1-q.y*2)*v.h.y)*w.size
                    e = head.local(w.pose.p+w.pose.x*p.x+w.pose.y*p.y-head.p)-V3(side*u.warp.z,0,0)
                }
                guard e.z < -0.12 else { return nil }
                let mm = throughLens(V2(e.x,e.y)/(-e.z),V2(u.warp.x,u.warp.y))*u.display.w+center
                out.append(CGPoint(x:bounds.width*(0.5+CGFloat(mm.x/u.display.x)),y:bounds.height*(0.5-CGFloat(mm.y/u.display.y))))
            }
            return out
        }
        let order = desk.wins.filter { $0.alpha > 0.02 && $0.kind == .web }.sorted { len($0.pose.p-head.p) > len($1.pose.p-head.p) }
        var placements:[(winID:Int,quad:(left:[CGPoint],right:[CGPoint])?)] = []
        var showingAny = false
        for w in order {
            guard web.isLive(w.id), let v = w.view,
                  let l = eye(w,v,-1,V2(u.centers.x,u.centers.y)),
                  let r = eye(w,v,1,V2(u.centers.z,u.centers.w)) else {
                placements.append((w.id,nil))
                continue
            }
            placements.append((w.id,(l,r)))
            showingAny = true
        }
        web.placeAll(placements,in:bounds)
        return showingAny
    }

    #if targetEnvironment(simulator)
    /// Pretend controller demo windows for simulator verification screenshots. Never part of iPhone builds.
    private var acted = false
    private func pretend(_ now:Double) {
        let t = now-began, args = ProcessInfo.processInfo.arguments
        guard t > 6 else { return }
        if !acted {
            acted = true
            if args.contains("--web") { launch("movies") }
            if args.contains("--youtube") { launch("youtube") }
            if args.contains("--windows") { launch("anime"); launch("movies"); launch("games"); launch("pc") }
            if args.contains("--keys") { launch("browser"); if let id = web.liveFocus { keys(for:id,address:true); typed = "hello" } }
            if args.contains("--games") { launch("games"); single(.memory,Faces.memoryHalf,Faces.memory); bubbles.start(now) }
            if args.contains("--cinema") { launch("movies"); if let id = web.liveFocus { desk.cinema(id,head:head) } }
        }
        if let front = desk.apps.last ?? desk.wins.first, let spot = front.spots.first {
            let p = front.pose.p + (front.pose.x*spot.c.x + front.pose.y*spot.c.y)*front.size - head.p
            if let proj = head.project(p) { padEngine.aim = proj }
        }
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
