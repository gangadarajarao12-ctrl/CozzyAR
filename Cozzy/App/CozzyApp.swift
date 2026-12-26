import AVFoundation
import GameController
import SwiftUI

@main struct CozzyApp: App {
    var body: some Scene { WindowGroup { Root().preferredColorScheme(.dark) } }
}

struct Root: View {
    @State private var headset: Headset?
    @State private var store = AppConfigStore()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let headset {
                HeadsetScreen(headset: headset) {
                    headset.stop()
                    self.headset = nil
                    store.reloadSaved()
                }
            } else {
                Home(store: store) { mode, vrURL, startWorld in
                    self.headset = Headset(mode: mode, vrURL: vrURL, startWorld: startWorld)
                }
            }
        }
        .onAppear {
            #if targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--grid") || args.contains("--offsets") { headset = Headset(mode: .grid) }
            if args.contains("--demo") { headset = Headset(mode: .demo) }
            #endif
        }
    }
}

private enum HomeSheet: Identifiable, Equatable {
    case settings(SettingsTab)
    case controls
    case signIn
    case vrPicker

    var id: String {
        switch self {
        case .settings(let t): return "settings-\(t.rawValue)"
        case .controls: return "controls"
        case .signIn: return "signIn"
        case .vrPicker: return "vrPicker"
        }
    }
}

struct Home: View {
    @Bindable var store: AppConfigStore
    let open: (Headset.Mode, URL?, Bool) -> Void

    @State private var blocked = false
    @State private var activeSheet: HomeSheet?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ambientBackdrop
                VStack(spacing: 14) {
                    topBar
                    HStack(spacing: 16) {
                        heroCard
                            .frame(width: max(250, (geo.size.width - 48) * 0.43))
                        actionGrid
                            .frame(maxWidth: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .settings(let tab):
                SettingsSheetView(
                    store: store,
                    initialTab: tab,
                    onOpenGrid: { open(.grid, nil, false) },
                    onOpenSignIn: {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(220))
                            activeSheet = .signIn
                        }
                    }
                )
            case .controls:
                ControllerGuideSheetView()
            case .signIn:
                SignInBrowserView()
            case .vrPicker:
                VRFilePicker { url in
                    Task { @MainActor in
                        if await AVCaptureDevice.requestAccess(for: .video) { open(.live, url, false) } else { blocked = true }
                    }
                }
            }
        }
        .onAppear { store.reloadSaved() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in store.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in store.refresh() }
        .task {
            while !Task.isCancelled {
                store.refresh()
                if activeSheet == nil && !blocked && PadHost.shared.pollHomeStart() {
                    begin()
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private var ambientBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.07, blue: 0.13), Color(red: 0.02, green: 0.02, blue: 0.04)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color(red: 0.18, green: 0.34, blue: 0.72).opacity(0.24), Color.clear],
                center: .topLeading, startRadius: 20, endRadius: 520
            )
            RadialGradient(
                colors: [Color(red: 0.85, green: 0.45, blue: 0.16).opacity(0.12), Color.clear],
                center: .bottomTrailing, startRadius: 20, endRadius: 420
            )
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "cube.transparent.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                Text("Cozzy AR")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                Text(store.versionSummary)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.white.opacity(0.07), in: Capsule())
            }
            Spacer()
            Button { activeSheet = .controls } label: {
                HStack(spacing: 7) {
                    Circle().fill(store.padConnected ? Color.green : Color.orange).frame(width: 8, height: 8)
                    Text(store.padConnected ? "\(store.padName) · Ready" : "PC Relay / Pair DS4")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button { activeSheet = .settings(.optics) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "eyeglasses").font(.caption)
                    Text(store.lensBadgeText).font(.caption.monospacedDigit().weight(.semibold))
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button { activeSheet = .settings(.optics) } label: {
                Image(systemName: "gearshape.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(8)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spatial Room")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.tint)
            Text("Enter Your AR Desk")
                .font(.system(size: 26, weight: .bold, design: .rounded))
            Text("Floating 1080p web screens, cinema 360° / 3D theater, and live PC & SteamVR streaming controlled with DualShock 4.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                profileTag(store.prefs.desktopBrowser ? "Desktop 1080p" : "Mobile 540p", icon: "macwindow")
                profileTag(store.prefs.autoPCGamepad ? "PC Pad Auto" : "PC Mouse", icon: "gamecontroller")
            }

            Button { begin() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                    Text(store.padConnected ? "Start Cozzy AR (or press ✕)" : "Start Cozzy AR")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).frame(height: 46)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)

            if blocked {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } label: {
                    Label("Camera access is off · Open Settings", systemImage: "camera.fill")
                        .font(.caption.weight(.semibold))
                }
                .tint(.orange)
            }
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
    }

    private var actionGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                QuickActionTile(
                    icon: "mountain.2.fill",
                    tint: .teal,
                    title: "Sky Islands 360°",
                    subtitle: "Open-world 3D VR exploration with full DualShock 4 gamepad controls",
                    action: {
                        Task { @MainActor in
                            if await AVCaptureDevice.requestAccess(for: .video) { open(.live, nil, true) } else { blocked = true }
                        }
                    }
                )
                QuickActionTile(
                    icon: "view.3d",
                    tint: .blue,
                    title: "360° & 3D Video",
                    subtitle: "Play VR video files from iPhone or iCloud in spherical 360° / 180°",
                    action: { activeSheet = .vrPicker }
                )
                QuickActionTile(
                    icon: "person.crop.circle.badge.checkmark",
                    tint: .purple,
                    title: "Web Accounts",
                    subtitle: "Sign in to YouTube, Crunchyroll, Netflix, JioHotstar & Prime",
                    action: { activeSheet = .signIn }
                )
                QuickActionTile(
                    icon: "gamecontroller.fill",
                    tint: .green,
                    title: "Controller Map",
                    subtitle: "Touchpad aim, 2-finger scroll, grab bars, 360° & Xbox Gamepad chord",
                    action: { activeSheet = .controls }
                )
                QuickActionTile(
                    icon: "slider.horizontal.3",
                    tint: .orange,
                    title: "Settings & Lenses",
                    subtitle: "Separation, IPD, pointer speed, browser defaults, PC guide & logs",
                    action: { activeSheet = .settings(.optics) }
                )
            }
        }
    }

    private func profileTag(_ label: String, icon: String) -> some View {
        Label(label, systemImage: icon)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color.white.opacity(0.07), in: Capsule())
    }

    private func begin() {
        Task { @MainActor in
            if await AVCaptureDevice.requestAccess(for: .video) { open(.live, nil, false) } else { blocked = true }
        }
    }
}

private struct QuickActionTile: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(tint.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct HeadsetScreen: View {
    let headset: Headset
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var controls = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .bottom) {
            HeadsetSurface(headset: headset).ignoresSafeArea()
                .onTapGesture {
                    controls = true
                    hideTask?.cancel()
                    hideTask = Task {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { controls = false }
                    }
                }
            if headset.renderer == nil {
                Text("The picture could not start. Close Cozzy AR and open it again.").font(.title3).frame(maxHeight: .infinity)
            }
            if controls || headset.renderer == nil {
                Button(action: close) { Label("Exit", systemImage: "xmark").font(.headline).padding(.horizontal, 18).frame(height: 44) }
                    .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 18)
            }
        }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .defersSystemGestures(on: .all)
        .onAppear { headset.onExit = close; headset.start() }
        .onDisappear { hideTask?.cancel(); headset.onExit = nil; headset.stop() }
        .onChange(of: phase) { _, now in
            if now == .active { headset.resume() } else if now == .background { headset.pause() }
        }
    }
}
