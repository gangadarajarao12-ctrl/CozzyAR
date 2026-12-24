import AVFoundation
import SwiftUI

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
    @State private var report = Report.shared.last
    private var version:String {
        let i = Bundle.main.infoDictionary
        return "Version \(i?["CFBundleShortVersionString"] ?? "") · build \(i?["CFBundleVersion"] ?? "")"
    }
    var body: some View {
        HStack(spacing:44) {
            VStack(alignment:.leading,spacing:10) {
                Text("Cozzy AR").font(.system(size:46,weight:.bold))
                Text("Your real room, with windows you control by hand.").font(.title3).foregroundStyle(.secondary)
                Text(version).font(.footnote).foregroundStyle(.tertiary)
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
                step("hand.point.up.left","Point at the button. It glows.")
                step("hand.pinch","Pinch, then open, to click.")
                step("arrow.up.and.down.and.arrow.left.and.right","Pinch the bar and move to drag.")
                step("hand.raised","Hold an open palm still to bring the window to you.")
                HStack(spacing:18) {
                    Button("Check lenses") { open(.grid) }
                    if let report { ShareLink("Share test report",item:report) }
                }.font(.callout).padding(.top,6)
            }.frame(maxWidth:330,alignment:.leading)
        }
        .padding(24)
    }
    private func step(_ icon:String,_ text:String) -> some View {
        HStack(spacing:14) { Image(systemName:icon).font(.title3).frame(width:32); Text(text).font(.body) }
    }
    private func begin() {
        AVCaptureDevice.requestAccess(for:.video) { ok in
            DispatchQueue.main.async { if ok { open(.live) } else { blocked = true } }
        }
    }
}

struct HeadsetScreen: View {
    let headset:Headset
    let close:()->Void
    @Environment(\.scenePhase) private var phase
    @State private var controls = false
    var body: some View {
        ZStack(alignment:.bottom) {
            HeadsetSurface(headset:headset).ignoresSafeArea()
                .onTapGesture {
                    controls = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+4) { controls = false }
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
        .onDisappear { headset.stop() }
        .onChange(of:phase) { _,now in
            if now == .active { headset.start() } else if now == .background { headset.stop() }
        }
    }
}
