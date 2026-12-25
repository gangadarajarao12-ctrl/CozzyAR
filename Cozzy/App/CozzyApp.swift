import AVFoundation
import SwiftUI
import WebKit

@main struct CozzyApp: App {
    var body: some Scene { WindowGroup { Root().preferredColorScheme(.dark) } }
}

struct Root: View {
    @State private var headset:Headset?
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let headset {
                HeadsetScreen(headset:headset) { headset.stop(); self.headset = nil }
            } else {
                Home { self.headset = Headset(mode:$0) }
            }
        }
        .onAppear {
            #if targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--grid") || args.contains("--offsets") { headset = Headset(mode:.grid) }
            if args.contains("--demo") { headset = Headset(mode:.demo) }
            #endif
        }
    }
}

struct Home: View {
    let open:(Headset.Mode)->Void
    @State private var blocked = false
    @State private var signing = false
    @State private var handSetup = false
    @State private var aimMode:AimMode = HandConfig.aimMode()
    @State private var trackerMode:TrackerMode = HandConfig.trackerMode()
    @State private var report = Report.shared.last
    private var version:String {
        let i = Bundle.main.infoDictionary
        return "Version \(i?["CFBundleShortVersionString"] ?? "") · build \(i?["CFBundleVersion"] ?? "")"
    }
    private var lensSummary:String {
        let v = Lens.load().viewer
        let fmt: (Float) -> String = { $0 == 0 ? "0" : String(format:"%+.0f",$0) }
        return "Lenses \(Int(v.separation.rounded())) mm · L(\(fmt(v.leftX)),\(fmt(v.leftY))) R(\(fmt(v.rightX)),\(fmt(v.rightY)))"
    }
    var body: some View {
        HStack(spacing:44) {
            VStack(alignment:.leading,spacing:10) {
                Text("Cozzy AR").font(.system(size:46,weight:.bold))
                Text("Your real room, with windows you control by hand.").font(.title3).foregroundStyle(.secondary)
                Text(version).font(.footnote).foregroundStyle(.tertiary)
                Text(lensSummary).font(.caption).foregroundStyle(.secondary)
                Picker("Aim mode",selection:$aimMode) {
                    Text("Look + Pinch").tag(AimMode.gazePinch)
                    Text("Hand Ray").tag(AimMode.handRay)
                }
                .pickerStyle(.segmented)
                .frame(width:240)
                .onChange(of:aimMode) { _,m in HandConfig.saveAimMode(m) }
                .padding(.top,4)
                Picker("Tracker",selection:$trackerMode) {
                    ForEach(TrackerMode.allCases,id:\.self) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width:240)
                .onChange(of:trackerMode) { _,m in HandConfig.saveTrackerMode(m) }
                Button { begin() } label: {
                    Text("Start").font(.title2.weight(.semibold)).frame(width:200,height:58)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top,14)
                if blocked {
                    Button("Camera is off for Cozzy AR. Open Settings") {
                        if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }.font(.callout)
                }
            }
            VStack(alignment:.leading,spacing:16) {
                step("hand.point.up.left.fill","Point at something. It glows.")
                step("hand.tap.fill","Pinch, then open, to click. Pinch and move to scroll.")
                step("arrow.up.and.down.and.arrow.left.and.right","Pinch the bar to move a window. Use two hands to resize it.")
                step("hand.raised.fill","Hold an open palm still to show or hide your apps.")
                step("gamecontroller.fill","DualShock 4 works too: stick aim, Cross click, Triangle recenter.")
                HStack(spacing:16) {
                    Button("Calibrate hands") { openHands() }
                    Button("Sign in to websites") { signing = true }
                    Button("Check lenses") { open(.grid) }
                    if let report { ShareLink("Report",item:report) }
                }.font(.callout).padding(.top,6)
            }.frame(maxWidth:420,alignment:.leading)
        }
        .padding(24)
        .sheet(isPresented:$signing) { SignIn() }
        .fullScreenCover(isPresented:$handSetup,onDismiss:{ aimMode = HandConfig.aimMode(); trackerMode = HandConfig.trackerMode() }) { HandSetupView() }
    }
    private func openHands() {
        Task { @MainActor in
            if await AVCaptureDevice.requestAccess(for:.video) { handSetup = true } else { blocked = true }
        }
    }
    private func step(_ icon:String,_ text:String) -> some View {
        HStack(spacing:14) { Image(systemName:icon).font(.title3).frame(width:32); Text(text).font(.body) }
    }
    private func begin() {
        Task { @MainActor in
            if await AVCaptureDevice.requestAccess(for:.video) { open(.live) } else { blocked = true }
        }
    }
}

struct HeadsetScreen: View {
    let headset:Headset
    let close:()->Void
    @Environment(\.scenePhase) private var phase
    @State private var controls = false
    @State private var hideTask:Task<Void,Never>?
    var body: some View {
        ZStack(alignment:.bottom) {
            HeadsetSurface(headset:headset).ignoresSafeArea()
                .onTapGesture {
                    controls = true
                    hideTask?.cancel()
                    hideTask = Task {
                        try? await Task.sleep(for:.seconds(4))
                        if !Task.isCancelled { controls = false }
                    }
                }
            if headset.renderer == nil {
                Text("The picture could not start. Close Cozzy AR and open it again.").font(.title3).frame(maxHeight:.infinity)
            }
            if controls || headset.renderer == nil {
                Button(action:close) { Label("Exit",systemImage:"xmark").font(.headline).padding(.horizontal,18).frame(height:44) }
                    .background(.ultraThinMaterial,in:Capsule()).padding(.bottom,18)
            }
        }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .defersSystemGestures(on:.all)
        .onAppear { headset.start() }
        .onDisappear { hideTask?.cancel(); headset.stop() }
        .onChange(of:phase) { _,now in
            if now == .active { headset.resume() } else if now == .background { headset.pause() }
        }
    }
}

/// An ordinary touch browser. Sign-ins made here are kept for the headset, only on this iPhone.
struct SignIn: View {
    @Environment(\.dismiss) private var dismiss
    @State private var place = "https://m.youtube.com/"
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                Picker("Website",selection:$place) {
                    Text("YouTube").tag("https://m.youtube.com/"); Text("Crunchyroll").tag("https://www.crunchyroll.com/")
                    Text("JioHotstar").tag("https://www.hotstar.com/in"); Text("Netflix").tag("https://www.netflix.com/"); Text("Prime").tag("https://www.primevideo.com/")
                }.pickerStyle(.segmented)
                Button("Done") { dismiss() }.fontWeight(.semibold)
            }.padding(10)
            Page(address:place).ignoresSafeArea()
        }
    }
    struct Page: UIViewRepresentable {
        let address:String
        func makeCoordinator() -> Box { Box() }
        final class Box { var last = "" }
        func makeUIView(context:Context) -> WKWebView { WKWebView(frame:.zero,configuration:Web.configuration()) }
        func updateUIView(_ v:WKWebView,context:Context) {
            guard context.coordinator.last != address, let u = URL(string:address) else { return }
            context.coordinator.last = address; v.load(URLRequest(url:u))
        }
    }
}
