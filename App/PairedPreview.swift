import SwiftUI
import WebKit
import QuartzCore

// Both placements share the same WKWebView. The system may composite video
// differently on device. Always verify both presentations before mounting.
final class TwinViewport: UIView {
    override class var layerClass: AnyClass { CAReplicatorLayer.self }
    private let player: WKWebView
    private let lens: Viewer
    var tooSmall: (() -> Void)?
    init(id:String,lens:Viewer) {
        self.lens = lens
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        settings.mediaTypesRequiringUserActionForPlayback = .all
        settings.allowsPictureInPictureMediaPlayback = false
        player = WKWebView(frame:.zero,configuration:settings)
        super.init(frame:.zero)
        isOpaque = false
        backgroundColor = .clear
        player.scrollView.isScrollEnabled = false
        player.isOpaque = false
        player.backgroundColor = .black
        addSubview(player)
        #if targetEnvironment(simulator)
        if id == "demo" {
            player.loadHTMLString("""
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <body style="margin:0;display:grid;place-items:center;background:#073f53;height:100vh">
            <div style="border:4px solid #5febcf;background:#ffa520;width:16px;height:16px;border-radius:50%"></div>
            </body>
            """,baseURL:nil)
            return
        }
        #endif
        guard let url = URL(string:"https://www.youtube.com/embed/\(id)?playsinline=1&fs=0"),
              let bundle = Bundle.main.bundleIdentifier else { return }
        var request = URLRequest(url:url)
        request.setValue("https://\(bundle.lowercased())",forHTTPHeaderField:"Referer")
        player.load(request)
    }
    required init?(coder:NSCoder) { nil }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width>bounds.height, let copies = layer as? CAReplicatorLayer else { return }
        guard let layout = PreviewGeometry(bounds.size,viewer:lens) else {
            player.isHidden = true
            DispatchQueue.main.async { [weak self] in self?.tooSmall?() }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        player.isHidden = false
        player.frame = layout.primary
        copies.instanceCount = 2
        copies.instanceDelay = 0
        copies.instanceTransform = CATransform3DMakeTranslation(layout.offset.x,layout.offset.y,0)
        CATransaction.commit()
    }
    func stop() {
        player.stopLoading()
        player.pauseAllMediaPlayback(completionHandler:nil)
        player.removeFromSuperview()
    }
}

private struct PlayerSurface:UIViewRepresentable {
    let id: String
    let lens: Viewer
    @Binding var unavailable: Bool
    func makeUIView(context:Context) -> TwinViewport {
        let host = TwinViewport(id:id,lens:lens)
        host.tooSmall = { unavailable = true }
        return host
    }
    func updateUIView(_ view:TwinViewport,context:Context) {}
    static func dismantleUIView(_ view:TwinViewport,coordinator:()) { view.stop() }
}

struct PairedPreview: View {
    let id: String
    let lens: Viewer
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var phase
    @State private var unavailable = false
    var body:some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if unavailable {
                Text("This alignment leaves too little space for the player. Use handheld web or PC screen.")
                    .multilineTextAlignment(.center).padding(80)
            } else {
                PlayerSurface(id:id,lens:lens,unavailable:$unavailable).ignoresSafeArea()
            }
            VStack {
                Spacer()
                Button { dismiss() } label: {
                    Label("Exit preview",systemImage:"xmark.circle.fill")
                        .font(.subheadline.bold()).foregroundStyle(.white).padding(.horizontal,18).padding(.vertical,10)
                        .background(.gray.opacity(0.35),in:Capsule())
                }.padding(.bottom,6)
            }
        }
        .preferredColorScheme(.dark).statusBarHidden()
        .onChange(of:phase) { _,value in if value == .background { dismiss() } }
        .task {
            do { try await Task.sleep(nanoseconds:1_200_000_000_000) } catch { return }
            if !Task.isCancelled { dismiss() }
        }
    }
}
