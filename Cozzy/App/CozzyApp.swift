import AVFoundation
import GameController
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
                Home { mode, vrURL in self.headset = Headset(mode:mode,vrURL:vrURL) }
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
    let open:(Headset.Mode,URL?)->Void
    @State private var blocked = false
    @State private var signing = false
    @State private var pickingVR = false
    @State private var padConnected = PadHost.shared.connected
    @State private var padName = PadHost.shared.controllerName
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
        ZStack {
            LinearGradient(colors:[Color(red:0.05,green:0.07,blue:0.12),Color.black],startPoint:.topLeading,endPoint:.bottomTrailing)
                .ignoresSafeArea()
            HStack(spacing:36) {
                VStack(alignment:.leading,spacing:12) {
                    Text("Cozzy AR").font(.system(size:44,weight:.bold,design:.rounded))
                    Text("Your real room with floating spatial windows controlled by DualShock 4.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack(spacing:8) {
                        Circle().fill(padConnected ? Color.green : Color.orange).frame(width:9,height:9)
                        Text(padConnected ? "\(padName) connected · Press ✕ or Start" : "Pair DualShock 4 (Share + PS -> Bluetooth) or PC relay")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(padConnected ? .primary : .secondary)
                    }
                    .padding(.horizontal,12).padding(.vertical,7)
                    .background(.ultraThinMaterial,in:Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.14),lineWidth:1))

                    VStack(alignment:.leading,spacing:3) {
                        Text(version).font(.footnote).foregroundStyle(.tertiary)
                        Text(lensSummary).font(.caption).foregroundStyle(.secondary)
                    }.padding(.top,2)

                    Button { begin() } label: {
                        Text(padConnected ? "Start  (or press ✕)" : "Start")
                            .font(.headline.weight(.semibold)).frame(width:220,height:50)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top,6)

                    if blocked {
                        Button("Camera is off for Cozzy AR. Open Settings") {
                            if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }.font(.caption)
                    }
                }
                .frame(maxWidth:360,alignment:.leading)

                VStack(alignment:.leading,spacing:11) {
                    step("hand.draw.fill","Touchpad glide or Left Stick aims · Grab bottom bar to move.")
                    step("checkmark.circle.fill","✕, Touchpad click, or R2 selects · Hold & slide to drag pages/360°.")
                    step("arrow.up.and.down","2-Finger Touchpad or R-Stick scrolls at cursor, or sets depth.")
                    step("plus.magnifyingglass","L1 / R1 resizes windows · D-pad hops buttons or quick-scrolls.")
                    step("gamecontroller.fill","○ Back / Apps · □ Play/Pause · △ Recenter · Fullscreen & 360° bar.")
                    step("ellipsis.circle.fill","Options Dock · Share Dim · Hold Share+Options (0.8s) = PC Gamepad Mode.")

                    HStack(spacing:16) {
                        Button("Sign in to websites") { signing = true }
                        Button("VR Video") { pickingVR = true }
                        Button("Check lenses") { open(.grid,nil) }
                        if let report { ShareLink("Report",item:report) }
                    }.font(.callout).padding(.top,6)
                }
                .padding(20)
                .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:24,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:24,style:.continuous).stroke(Color.white.opacity(0.14),lineWidth:1))
                .frame(maxWidth:460,alignment:.leading)
            }
            .padding(.horizontal,24).padding(.vertical,16)
        }
        .sheet(isPresented:$signing) { SignIn() }
        .sheet(isPresented:$pickingVR) {
            VRFilePicker { url in
                Task { @MainActor in
                    if await AVCaptureDevice.requestAccess(for:.video) { open(.live,url) } else { blocked = true }
                }
            }
        }
        .onAppear { syncPad() }
        .onReceive(NotificationCenter.default.publisher(for:.GCControllerDidConnect)) { _ in syncPad() }
        .onReceive(NotificationCenter.default.publisher(for:.GCControllerDidDisconnect)) { _ in syncPad() }
        .task {
            while !Task.isCancelled {
                syncPad()
                if !signing && !blocked && PadHost.shared.pollHomeStart() { begin() }
                try? await Task.sleep(for:.milliseconds(80))
            }
        }
    }

    private func syncPad() {
        PadHost.shared.refresh()
        padConnected = PadHost.shared.connected
        padName = PadHost.shared.controllerName
        report = Report.shared.last
    }
    private func step(_ icon:String,_ text:String) -> some View {
        HStack(spacing:12) { Image(systemName:icon).font(.body).frame(width:24).foregroundStyle(.tint); Text(text).font(.subheadline) }
    }
    private func begin() {
        Task { @MainActor in
            if await AVCaptureDevice.requestAccess(for:.video) { open(.live,nil) } else { blocked = true }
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
        .onAppear { headset.onExit = close; headset.start() }
        .onDisappear { hideTask?.cancel(); headset.onExit = nil; headset.stop() }
        .onChange(of:phase) { _,now in
            if now == .active { headset.resume() } else if now == .background { headset.pause() }
        }
    }
}

/// An ordinary touch browser. Sign-ins made here are kept for the headset, only on this iPhone.
struct SignIn: View {
    @Environment(\.dismiss) private var dismiss
    @State private var place = "https://www.youtube.com/"
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                Picker("Website",selection:$place) {
                    Text("YouTube").tag("https://www.youtube.com/"); Text("Crunchyroll").tag("https://www.crunchyroll.com/")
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
        final class Box: NSObject, WKNavigationDelegate {
            var last = ""
            func webView(_ v:WKWebView,decidePolicyFor a:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
                guard let url = a.request.url, let safe = inAppURL(url,desktop:true) else { decisionHandler(.cancel); return }
                if safe != url && a.targetFrame?.isMainFrame != false { v.load(URLRequest(url:safe)); decisionHandler(.cancel); return }
                decisionHandler(WKNavigationActionPolicy(rawValue:WKNavigationActionPolicy.allow.rawValue+2) ?? .allow)
            }
        }
        func makeUIView(context:Context) -> WKWebView {
            let v = WKWebView(frame:.zero,configuration:Web.configuration(desktop:true))
            v.navigationDelegate = context.coordinator
            return v
        }
        func updateUIView(_ v:WKWebView,context:Context) {
            guard context.coordinator.last != address, let u = URL(string:address) else { return }
            context.coordinator.last = address; v.load(URLRequest(url:u))
        }
    }
}
