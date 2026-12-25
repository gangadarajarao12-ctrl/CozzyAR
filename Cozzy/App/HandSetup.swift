import AVFoundation
import SwiftUI
import Vision

/// Shared persistence helper for the brand-new hand gesture settings.
enum HandConfig {
    static let presetKey = "cozzy.hand.preset"
    static let closeKey = "cozzy.hand.closeThreshold"
    static let aimKey = "cozzy.hand.aimMode"
    static func aimMode() -> AimMode {
        if let raw = UserDefaults.standard.string(forKey:aimKey), let m = AimMode(rawValue:raw) { return m }
        return .gazePinch
    }
    static func saveAimMode(_ m:AimMode) {
        UserDefaults.standard.set(m.rawValue,forKey:aimKey)
    }
    static func preset() -> PinchPreset {
        if let raw = UserDefaults.standard.string(forKey:presetKey), let p = PinchPreset(rawValue:raw) { return p }
        return .balanced
    }
    static func closeThreshold() -> Float {
        let saved = UserDefaults.standard.float(forKey:closeKey)
        if (0.18...0.46).contains(saved) { return saved }
        return preset().defaultClose
    }
    static func savePreset(_ p:PinchPreset) {
        UserDefaults.standard.set(p.rawValue,forKey:presetKey)
        UserDefaults.standard.set(p.defaultClose,forKey:closeKey)
    }
    static func saveCustomClose(_ v:Float) {
        let clamped = min(0.46,max(0.18,v))
        UserDefaults.standard.set(clamped,forKey:closeKey)
    }
}

/// Live out-of-headset hand tester and 2-tap calibrator using the exact same HandEye + HandGestureEngine.
struct HandSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = HandSetupModel()

    var body: some View {
        HStack(spacing:20) {
            ZStack {
                CameraPreview(session:model.session)
                    .clipShape(RoundedRectangle(cornerRadius:18))
                SkeletonOverlay(points:model.points,confs:model.confs,progress:model.progress,pinched:model.state == .pinched)
                    .clipShape(RoundedRectangle(cornerRadius:18))
                VStack {
                    HStack {
                        Text(model.badge)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal,12).padding(.vertical,6)
                            .background(model.state == .pinched ? Color.mint.opacity(0.85) : Color.black.opacity(0.65), in:Capsule())
                            .foregroundStyle(model.state == .pinched ? .black : .white)
                        Spacer()
                        Text("Clicks: \(model.clicks)")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .padding(.horizontal,10).padding(.vertical,6)
                            .background(.black.opacity(0.65), in:Capsule())
                    }
                    Spacer()
                }.padding(12)
            }
            .frame(maxWidth:.infinity, maxHeight:.infinity)
            .overlay(RoundedRectangle(cornerRadius:18).stroke(Color.white.opacity(0.18),lineWidth:1))

            VStack(alignment:.leading,spacing:14) {
                HStack {
                    Text("Hand Setup").font(.title2.weight(.bold))
                    Spacer()
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
                Text("Test pinches here before putting on the headset. Uses the same tracker (LiDAR 3D depth guard activates inside AR headset mode).").font(.caption).foregroundStyle(.secondary)

                VStack(alignment:.leading,spacing:6) {
                    HStack {
                        Text("Pinch meter").font(.caption.weight(.semibold))
                        Spacer()
                        Text("\(Int((model.progress*100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ProgressView(value:Double(model.progress))
                        .tint(model.state == .pinched ? .mint : (model.state == .closing ? .cyan : .white))
                    Text(String(format:"Trigger %.2f · Reading %@",model.closeThreshold,model.liveMetric.map { String(format:"%.2f",$0) } ?? "--"))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                }

                VStack(alignment:.leading,spacing:6) {
                    Text("Aim mode").font(.caption.weight(.semibold))
                    Picker("Aim mode",selection:$model.aimMode) {
                        Text("Look + Pinch").tag(AimMode.gazePinch)
                        Text("Hand Ray").tag(AimMode.handRay)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of:model.aimMode) { _,m in HandConfig.saveAimMode(m) }
                }

                VStack(alignment:.leading,spacing:6) {
                    Text("Sensitivity").font(.caption.weight(.semibold))
                    Picker("Sensitivity",selection:$model.preset) {
                        Text("Easy").tag(PinchPreset.easy)
                        Text("Balanced").tag(PinchPreset.balanced)
                        Text("Strict").tag(PinchPreset.strict)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of:model.preset) { _,p in model.selectPreset(p) }
                }

                Button { model.advanceCalibration() } label: {
                    Text(model.calButtonTitle)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth:.infinity, minHeight:40)
                }
                .buttonStyle(.borderedProminent)
                .tint(model.calStep == 0 ? .blue : .mint)

                if let note = model.calNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(width:270)
        }
        .padding(18)
        .background(Color.black.ignoresSafeArea())
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}

@MainActor private final class HandSetupModel: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    @Published var points:[CGPoint?] = Array(repeating:nil,count:21)
    @Published var confs:[Float] = Array(repeating:0,count:21)
    @Published var progress:Float = 0
    @Published var state:GestureState = .absent
    @Published var clicks = 0
    @Published var preset:PinchPreset = HandConfig.preset()
    @Published var aimMode:AimMode = HandConfig.aimMode()
    @Published var closeThreshold:Float = HandConfig.closeThreshold()
    @Published var liveMetric:Float?
    @Published var calStep = 0
    @Published var calNote:String?

    private nonisolated let queue = DispatchQueue(label:"cozzy.handsetup",qos:.userInitiated)
    private nonisolated let request:VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()
    private var engine = HandGestureEngine(closeThreshold:HandConfig.closeThreshold(),releaseGap:HandConfig.preset().releaseGap)
    private var openSample:Float?
    private var running = false

    var badge:String {
        switch state {
        case .absent: return "Show one hand"
        case .hover: return "Hand ready"
        case .closing: return "Closing \(Int((progress*100).rounded()))%"
        case .pinched: return "PINCHED"
        case .openPalm: return "Open palm"
        }
    }
    var calButtonTitle:String {
        switch calStep {
        case 1: return "Tap while holding PINCH"
        default: return "Auto-calibrate (2 taps)"
        }
    }

    func selectPreset(_ p:PinchPreset) {
        HandConfig.savePreset(p)
        closeThreshold = p.defaultClose
        engine.applySettings(close:closeThreshold,releaseGap:p.releaseGap)
        calStep = 0
        calNote = "Preset saved."
    }

    func advanceCalibration() {
        guard let m = liveMetric else { calNote = "Hold your hand clearly in view first."; return }
        if calStep == 0 {
            openSample = m
            calStep = 1
            calNote = String(format:"Open saved (%.2f). Now pinch lightly and tap again.",m)
        } else {
            let open = openSample ?? 0.85
            let next = PinchMachine.calibratedThreshold(openSample:open,closedSample:m)
            HandConfig.saveCustomClose(next)
            closeThreshold = next
            engine.applySettings(close:next,releaseGap:preset.releaseGap)
            calStep = 0
            calNote = String(format:"Calibrated trigger: %.2f (open %.2f, pinch %.2f)",next,open,m)
        }
    }

    func start() {
        guard !running else { return }
        running = true
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .hd1280x720
            if self.session.inputs.isEmpty,
               let cam = AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.back),
               let input = try? AVCaptureDeviceInput(device:cam),
               self.session.canAddInput(input) {
                self.session.addInput(input)
            }
            if self.session.outputs.isEmpty {
                let out = AVCaptureVideoDataOutput()
                out.alwaysDiscardsLateVideoFrames = true
                out.setSampleBufferDelegate(self,queue:self.queue)
                if self.session.canAddOutput(out) { self.session.addOutput(out) }
            }
            self.session.commitConfiguration()
            self.session.startRunning()
        }
    }

    func stop() {
        guard running else { return }
        running = false
        queue.async { [weak self] in self?.session.stopRunning() }
    }

    nonisolated func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection) {
        guard let buf = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let t = CACurrentMediaTime()
        let handler = VNImageRequestHandler(cvPixelBuffer:buf,orientation:.up,options:[:])
        do { try handler.perform([request]) } catch { return }
        // 16:9 isotropic approximation for .hd1280x720 preview coordinates.
        let k = SIMD4<Float>(0.72,1.28,0.5,0.5)
        let obs = (request.results ?? []).compactMap { HandEye.read($0,k,nil) }
        var drawPts:[CGPoint?] = Array(repeating:nil,count:21)
        var drawConfs:[Float] = Array(repeating:0,count:21)
        if let first = obs.first {
            for i in 0..<21 {
                if let s = first.samples[i] {
                    let u = CGFloat(s.pos.x*k.x+k.z)
                    let v = CGFloat(k.w-s.pos.y*k.y)
                    drawPts[i] = CGPoint(x:u,y:v)
                    drawConfs[i] = s.conf
                }
            }
        }
        let metric = obs.first?.pinchMetric?.value
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.engine.ingest(obs,head:Pose(),at:t)
            var ev:PinchMachine.Event = .none
            for i in self.engine.slots.indices {
                self.engine.slots[i].tick(t)
                if self.engine.slots[i].pendingEvent != .none {
                    ev = self.engine.slots[i].pendingEvent
                    self.engine.slots[i].pendingEvent = .none
                }
            }
            if ev == .ended { self.clicks += 1 }
            self.points = drawPts
            self.confs = drawConfs
            self.liveMetric = metric
            if let active = self.engine.slots.first(where:{ $0.alive(t) }) {
                self.progress = active.pinch.progress
                self.state = active.gestureState
            } else {
                self.progress = 0
                self.state = .absent
            }
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session:AVCaptureSession
    func makeUIView(context:Context) -> PreviewHost {
        let v = PreviewHost()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ v:PreviewHost,context:Context) {
        if let conn = v.preview.connection, conn.isVideoRotationAngleSupported(0) {
            conn.videoRotationAngle = 0
        }
    }
    final class PreviewHost: UIView {
        override class var layerClass:AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview:AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

private struct SkeletonOverlay: View {
    let points:[CGPoint?]
    let confs:[Float]
    let progress:Float
    let pinched:Bool
    private static let edges:[(Int,Int)] = [
        (0,1),(1,2),(2,3),(3,4),(0,5),(5,6),(6,7),(7,8),(0,9),(9,10),(10,11),(11,12),
        (0,13),(13,14),(14,15),(15,16),(0,17),(17,18),(18,19),(19,20),(5,9),(9,13),(13,17)]
    var body: some View {
        Canvas { ctx, size in
            func pt(_ i:Int) -> CGPoint? {
                guard let p = points[i] else { return nil }
                return CGPoint(x:p.x*size.width,y:p.y*size.height)
            }
            for (a,b) in Self.edges {
                guard let p = pt(a), let q = pt(b) else { continue }
                var path = Path(); path.move(to:p); path.addLine(to:q)
                ctx.stroke(path,with:.color(pinched ? .mint : .white.opacity(0.75)),lineWidth:2.5)
            }
            for i in 0..<21 {
                guard let p = pt(i) else { continue }
                let color:Color = confs[i] >= 0.55 ? .mint : .yellow
                let r:CGFloat = (i == 4 || i == 8) ? 7 : 4.5
                ctx.fill(Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2)),with:.color(color))
            }
            if let a = pt(4), let b = pt(8), progress > 0.2 {
                let mid = CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)
                let rr = CGFloat(24 - 12*progress)
                ctx.stroke(Path(ellipseIn:CGRect(x:mid.x-rr,y:mid.y-rr,width:rr*2,height:rr*2)),
                           with:.color(pinched ? .mint : .cyan),lineWidth:3)
            }
        }.allowsHitTesting(false)
    }
}
