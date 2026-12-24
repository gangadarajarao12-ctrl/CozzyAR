import ARKit
import AudioToolbox
import MetalKit
import SwiftUI

/// Runs one headset session. ARKit is the only source of camera, head position and distance.
final class Headset: NSObject, ObservableObject, ARSessionDelegate, MTKViewDelegate {
    enum Mode { case live, grid, demo }
    let mode:Mode
    let renderer:Renderer?
    private let ar = ARSession()
    private let eyes = HandEye()
    private let arQueue = DispatchQueue(label:"cozzy.room",qos:.userInteractive)
    private var lens = Lens.load()
    private var stage = Stage(), hands:Hands
    private let shut:Float
    private var anchor:UUID?
    private var head = Pose(), cam = SIMD4<Float>(0.72,0.96,0.5,0.5)
    private var running = false, began = 0.0, lastPicture = 0.0, saidPlaced = false
    private var status = "", statusSince = 0.0, shown = ""
    private var still = RoomPicture.none
    private let bump = UIImpactFeedbackGenerator(style:.light)

    init(mode:Mode) {
        self.mode = mode
        renderer = Renderer()
        let saved = UserDefaults.standard.float(forKey:"handThreshold5")
        shut = (0.29...0.45).contains(saved) ? saved : 0.34
        hands = Hands(shut:shut)
        super.init()
        ar.delegate = self
        ar.delegateQueue = arQueue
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
        began = CACurrentMediaTime(); lastPicture = began
        hands = Hands(shut:shut); stage = Stage(); anchor = nil; saidPlaced = false
        eyes.reset()
        UIApplication.shared.isIdleTimerDisabled = true
        let info = Bundle.main.infoDictionary
        Report.shared.begin("Cozzy AR \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")), iOS \(UIDevice.current.systemVersion)")
        if renderer == nil { Report.shared.note("graphics could not start") }
        if mode == .live { runCamera(fresh:true) }
    }
    func stop() {
        guard running else { return }
        running = false
        ar.pause()
        eyes.reset()
        UIApplication.shared.isIdleTimerDisabled = false
        Report.shared.end()
    }
    private func runCamera(fresh:Bool) {
        guard ARWorldTrackingConfiguration.isSupported else { Report.shared.note("room tracking is not supported here"); return }
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravity
        c.isAutoFocusEnabled = true
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
        ar.run(c,options:fresh ? [.resetTracking,.removeExistingAnchors] : [])
        let size = c.videoFormat.imageResolution
        Report.shared.note("camera \(Int(size.width))x\(Int(size.height)) at \(c.videoFormat.framesPerSecond), distance sensor \(c.frameSemantics.contains(.sceneDepth) ? "on" : "off")")
    }

    // Room queue. Only hands the picture on; no heavy work here.
    func session(_ session:ARSession,didUpdate frame:ARFrame) { eyes.offer(frame) }
    func session(_ session:ARSession,cameraDidChangeTrackingState camera:ARCamera) { Report.shared.note("room tracking: "+Self.name(camera.trackingState)) }
    func sessionWasInterrupted(_ session:ARSession) { Report.shared.note("camera interrupted") }
    func sessionShouldAttemptRelocalization(_ session:ARSession) -> Bool { false }
    func sessionInterruptionEnded(_ session:ARSession) { restart("camera is back",after:0) }
    func session(_ session:ARSession,didFailWithError error:Error) { restart("camera problem: "+error.localizedDescription,after:1) }
    private func restart(_ why:String,after:Double) {
        Report.shared.note(why)
        DispatchQueue.main.asyncAfter(deadline:.now()+after) { [weak self] in
            guard let self, self.running else { return }
            self.stage = Stage(); self.stage.dimmed = false; self.hands = Hands(shut:self.shut); self.anchor = nil; self.saidPlaced = false
            self.eyes.reset()
            self.runCamera(fresh:true)
        }
    }
    private static func name(_ s:ARCamera.TrackingState) -> String {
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
        // The grid keeps the old 0.78 drawing size so it can be compared with v0.4 pixel for pixel.
        let size = viewport((view.window?.screen ?? UIScreen.main).nativeBounds.size,scale:mode == .grid ? 0.78 : 1)
        if view.drawableSize != size { view.drawableSize = size }

        Report.shared.doing("room")
        var picture = RoomPicture.none, time = now, steady = false, tracking = "starting"
        if mode == .live, let frame = ar.currentFrame {
            time = frame.timestamp
            if time != lastPicture { lastPicture = time }
            cam = calibration(frame.camera)
            if case .notAvailable = frame.camera.trackingState {} else { head = Pose(frame.camera.transform) }
            if case .normal = frame.camera.trackingState { steady = true }
            tracking = Self.name(frame.camera.trackingState)
            picture = .camera(frame.capturedImage,depth:frame.sceneDepth?.depthMap)
            if let id = anchor, let a = frame.anchors.first(where:{ $0.identifier == id }) { stage.settle(Pose(a.transform).p) }
        }
        Report.shared.doing("hands")
        if let r = eyes.take() { hands.add(r.hands,head:r.head,at:r.time) }
        #if targetEnvironment(simulator)
        if mode == .demo { picture = still; steady = true; tracking = "good"; pretend(now) }
        #endif

        for event in stage.step(now,head:head,steady:steady,hands:&hands.slots) { react(event) }

        Report.shared.doing("text")
        let late = now-lastPicture > 1.5 && mode == .live
        words(now,late:late,tracking:tracking,steady:steady)
        Report.shared.doing("drawing")
        let (u,bones) = scene(view,now,time)
        if !renderer.render(view,u,picture,bones) { Report.shared.skip() }
        eyes.hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        Report.shared.frame("room \(tracking), heat \(ProcessInfo.processInfo.thermalState.rawValue)")
    }

    private func react(_ event:Stage.Event) {
        switch event {
        case .tap:
            bump.impactOccurred(); AudioServicesPlaySystemSound(1104)
            Report.shared.note("button clicked")
        case .grabbed:
            bump.impactOccurred(intensity:0.5)
            Report.shared.note("window grabbed")
        case .placed:
            saidPlaced = true
            Report.shared.note("window placed")
            guard mode == .live else { return }
            if let id = anchor, let old = ar.currentFrame?.anchors.first(where:{ $0.identifier == id }) { ar.remove(anchor:old) }
            let a = ARAnchor(name:"window",transform:stage.destination.matrix)
            anchor = a.identifier
            ar.add(anchor:a)
        }
    }

    private func words(_ now:Double,late:Bool,tracking:String,steady:Bool) {
        let seen = hands.slots.contains { $0.alive(now) }
        var next = seen ? "Hand found" : "Hold your hand in front of the camera"
        if late { next = "Waiting for the camera" }
        else if !steady && mode == .live { next = tracking == "too dark or plain" ? "Turn on a light or look around" : "Look around slowly" }
        // Let a message settle so the words do not flicker.
        if next != status { status = next; statusSince = now }
        if now-statusSince > 0.25 || shown.isEmpty { shown = next }
        renderer?.write(title:"Cozzy",line:stage.following ? "Look where you want this window" : "Pinch the button, or drag the bar",
                        status:shown,button:stage.dimmed ? "Brighten my room" : "Dim my room",half:stage.panel.half)
    }

    private func scene(_ view:MTKView,_ now:Double,_ time:Double) -> (Uniforms,[[Bone]]) {
        var u = Uniforms()
        let size = view.drawableSize
        u.display = lens.viewer.parameters(aspect:Float(size.width/size.height))
        u.centers = lens.viewer.centers()
        let w = lens.viewer.warp
        u.warp = SIMD4(w.x,w.y,lens.stereo ? lens.ipd/2000 : 0,1.2)
        u.cam = cam
        u.flags = SIMD4(mode == .grid ? 1 : 0,0,0,Float(now-began))
        u.mood = SIMD4(stage.dim,ramp(0,0.8,Float(now-began)),0,0)
        let p = stage.panel
        u.pc = SIMD4(head.local(p.pose.p-head.p),1)
        u.px = SIMD4(head.local(p.pose.x),p.half.x)
        u.py = SIMD4(head.local(p.pose.y),p.half.y)
        u.pn = SIMD4(head.local(p.pose.z),0.040)
        u.button = SIMD4(Panel.button.center.x,Panel.button.center.y,Panel.button.half.x,Panel.button.half.y)
        u.bar = SIMD4(Panel.bar.center.x,Panel.bar.center.y,Panel.bar.half.x,Panel.bar.half.y)
        u.state = SIMD4(stage.hover,stage.press,stage.barGlow,stage.held)
        let closed = hands.slots.contains { $0.pinch.closed && $0.alive(now) }
        u.cursor = SIMD4(stage.cursor.x,stage.cursor.y,stage.cursorOn,closed ? 1 : 0)
        var bones:[[Bone]] = []
        for (i,h) in hands.slots.enumerated() {
            let (list,index,thumb) = h.alive(now) ? Self.bones(h,head,time,now) : ([],nil,nil)
            bones.append(list)
            let away = V2(9,9), a = index ?? away, b = thumb ?? away
            let look = SIMD4(list.isEmpty ? 0 : h.fade(now),h.pinch.closed ? 1 : 0,h.size,0)
            let tips = SIMD4(a.x,a.y,b.x,b.y)
            if i == 0 { u.handA = look; u.tipsA = tips } else { u.handB = look; u.tipsB = tips }
        }
        if stage.palm > 0, let c = head.project(hands.slots[stage.palmHand].center) {
            u.palm = SIMD4(c.x,c.y,hands.slots[stage.palmHand].size*0.55,stage.palm)
        }
        return (u,bones)
    }

    private static let links:[(Int,Int,Float,Float)] = [
        (0,1,0.17,0.15),(1,2,0.15,0.115),(2,3,0.115,0.10),(3,4,0.10,0.085),
        (0,5,0.17,0.13),(0,9,0.17,0.13),(0,13,0.17,0.12),(0,17,0.16,0.11),(5,9,0.12,0.12),(9,13,0.12,0.11),(13,17,0.11,0.10),(2,5,0.11,0.11),
        (5,6,0.115,0.10),(6,7,0.10,0.09),(7,8,0.09,0.078),(9,10,0.115,0.10),(10,11,0.10,0.09),(11,12,0.09,0.078),
        (13,14,0.11,0.095),(14,15,0.095,0.085),(15,16,0.085,0.075),(17,18,0.095,0.085),(18,19,0.085,0.075),(19,20,0.075,0.068)]
    private static func bones(_ h:HandTrack,_ head:Pose,_ time:Double,_ now:Double) -> ([Bone],V2?,V2?) {
        let points = (0..<21).map { i in now-h.ok[i] < 0.40 ? head.project(h.joints[i].at(time)) : nil }
        let s = h.size
        let list = links.compactMap { a,b,r0,r1 -> Bone? in
            guard let p = points[a], let q = points[b] else { return nil }
            return Bone(ab:SIMD4(p.x,p.y,q.x,q.y),r:SIMD4(r0*s,r1*s,0.07*s,0))
        }
        return (list,points[Joint.indexTip],points[Joint.thumbTip])
    }

    #if targetEnvironment(simulator)
    /// A pretend hand for simulator pictures. Never part of the iPhone build.
    private func pretend(_ now:Double) {
        let t = now-began
        guard t > 6 else { return }
        let args = ProcessInfo.processInfo.arguments
        let shape:[V2] = [V2(0.42,-1.55),V2(0.12,-1.25),V2(-0.12,-0.85),V2(-0.18,-0.48),V2(-0.13,-0.18),
            V2(0.10,-0.62),V2(0.02,-0.30),V2(-0.01,-0.13),V2(0,0),V2(0.32,-0.60),V2(0.34,-0.28),V2(0.33,-0.38),V2(0.31,-0.52),
            V2(0.52,-0.64),V2(0.54,-0.38),V2(0.53,-0.50),V2(0.50,-0.62),V2(0.70,-0.74),V2(0.73,-0.55),V2(0.71,-0.62),V2(0.68,-0.72)]
        let pressing = args.contains("--pinch") && t > 7 && t < 7.6
        let at = head.project(stage.panel.pose.p+stage.panel.pose.x*0.07+stage.panel.pose.y*Panel.button.center.y-head.p) ?? V2(0,0)
        var joints = shape.map { Optional(at+$0*0.21) }
        if pressing { joints[4] = at+V2(-0.008,-0.004) }
        hands.add([HandReading(joints:joints,depth:0.45,tipDepth:nil)],head:head,at:now)
    }
    #endif
}

struct HeadsetSurface: UIViewRepresentable {
    let headset:Headset
    func makeUIView(context:Context) -> MTKView {
        let v = MTKView(frame:.zero,device:headset.renderer?.device)
        v.colorPixelFormat = .bgra8Unorm
        v.framebufferOnly = true
        v.autoResizeDrawable = false
        v.preferredFramesPerSecond = 60
        v.clearColor = MTLClearColor(red:0,green:0,blue:0,alpha:1)
        v.isMultipleTouchEnabled = false
        v.delegate = headset
        return v
    }
    func updateUIView(_ v:MTKView,context:Context) {}
    static func dismantleUIView(_ v:MTKView,coordinator:()) { v.isPaused = true; v.delegate = nil }
}
