import GameController
import Observation
import SwiftUI
import UIKit
import WebKit

enum SettingsTab: String, CaseIterable, Identifiable {
    case optics = "Lenses"
    case controls = "Controls"
    case room = "Browser & Room"
    case pc = "PC & SteamVR"
    case diagnostics = "Diagnostics"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .optics: return "eyeglasses"
        case .controls: return "gamecontroller.fill"
        case .room: return "macwindow"
        case .pc: return "desktopcomputer"
        case .diagnostics: return "waveform.path.ecg"
        }
    }
}

/// Shared @Observable store synchronizing Optics (`optics.v2`), Preferences (`cozzy.prefs.v1`), and controller status.
@Observable @MainActor final class AppConfigStore {
    var lens = Lens.load()
    var prefs = CozzyPrefs.load()
    private(set) var padConnected = false
    private(set) var padName = ""
    private(set) var isDualShock = false
    private(set) var reportText: String?

    var versionSummary: String {
        let info = Bundle.main.infoDictionary
        return "v\(info?["CFBundleShortVersionString"] ?? "1.1.0") · Build \(info?["CFBundleVersion"] ?? "1")"
    }
    var lensBadgeText: String {
        "\(Int(lens.viewer.separation.rounded())) mm · IPD \(Int(lens.ipd.rounded()))"
    }

    init() { refresh() }

    func reloadSaved() {
        lens = Lens.load()
        prefs = CozzyPrefs.load()
        refresh()
    }
    func refresh() {
        PadHost.shared.refresh()
        padConnected = PadHost.shared.connected
        padName = PadHost.shared.controllerName
        isDualShock = PadHost.shared.isDualShock
        reportText = Report.shared.last
    }
    func saveLens() { Lens.save(lens) }
    func resetLens() { lens = Lens(); Lens.save(lens) }
    func savePrefs() { prefs = prefs.clamped(); CozzyPrefs.save(prefs) }
    func resetPrefs() { prefs = CozzyPrefs(); CozzyPrefs.save(prefs) }
}

struct SettingsSheetView: View {
    @Bindable var store: AppConfigStore
    let initialTab: SettingsTab
    let onOpenGrid: () -> Void
    let onOpenSignIn: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tab: SettingsTab
    @State private var showFineOffsets = false

    init(store: AppConfigStore, initialTab: SettingsTab = .optics, onOpenGrid: @escaping () -> Void, onOpenSignIn: @escaping () -> Void) {
        self.store = store
        self.initialTab = initialTab
        self.onOpenGrid = onOpenGrid
        self.onOpenSignIn = onOpenSignIn
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.10))
            HStack(spacing: 0) {
                sidebar
                Divider().overlay(Color.white.opacity(0.10))
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case .optics: opticsPane
                        case .controls: controlsPane
                        case .room: roomPane
                        case .pc: pcPane
                        case .diagnostics: diagnosticsPane
                        }
                    }
                    .padding(18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Color(red: 0.06, green: 0.07, blue: 0.11).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onChange(of: store.lens) { _, _ in store.saveLens() }
        .onChange(of: store.prefs) { _, _ in store.savePrefs() }
    }

    private var header: some View {
        HStack {
            Label("Cozzy AR Settings", systemImage: "slider.horizontal.3")
                .font(.headline.weight(.semibold))
            Spacer()
            Button("Done") { dismiss() }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.white.opacity(0.03))
    }

    private var sidebar: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { item in
                    Button { tab = item } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon).frame(width: 20)
                            Text(item.rawValue).font(.subheadline.weight(tab == item ? .semibold : .medium))
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(tab == item ? Color.accentColor.opacity(0.24) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .foregroundStyle(tab == item ? Color.white : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
        .frame(width: 192)
        .background(Color.black.opacity(0.22))
    }

    @ViewBuilder private var opticsPane: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Optical Alignment Grid").font(.subheadline.weight(.semibold))
                Text("Put iPhone in your headset and tune Separation & Focus live with the D-pad.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                dismiss()
                onOpenGrid()
            } label: {
                Label("Open Grid", systemImage: "viewfinder")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
        }
        .settingCardStyle()

        VStack(spacing: 12) {
            SettingSliderRow(
                title: "Lens Eye Separation",
                valueText: String(format: "%.1f mm", store.lens.viewer.separation),
                value: $store.lens.viewer.separation,
                range: 54...76, step: 0.5
            )
            Divider().overlay(Color.white.opacity(0.08))
            Toggle(isOn: $store.lens.stereo) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Stereo 3D Depth").font(.subheadline.weight(.medium))
                    Text("Adjusts virtual eye convergence for 3D UI & movies").font(.caption).foregroundStyle(.secondary)
                }
            }
            if store.lens.stereo {
                SettingSliderRow(
                    title: "Virtual Eye IPD",
                    valueText: String(format: "%.0f mm", store.lens.ipd),
                    value: $store.lens.ipd,
                    range: 55...75, step: 1
                )
            }
            Divider().overlay(Color.white.opacity(0.08))
            SettingSliderRow(
                title: "Optical Focal Length",
                valueText: String(format: "%.0f mm", store.lens.viewer.focal),
                value: $store.lens.viewer.focal,
                range: 35...60, step: 1
            )
            SettingSliderRow(
                title: "Distortion Warp Strength",
                valueText: String(format: "%.2f×", store.lens.viewer.strength),
                value: $store.lens.viewer.strength,
                range: 0.0...1.4, step: 0.05
            )
            Divider().overlay(Color.white.opacity(0.08))
            Toggle(isOn: $store.lens.viewer.trayAligned) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bottom Tray Lens Offset").font(.subheadline.weight(.medium))
                    Text("Off centers lenses symmetrically at mid-screen height").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .settingCardStyle()

        DisclosureGroup("Fine Eye Offsets (L / R mm)", isExpanded: $showFineOffsets) {
            VStack(spacing: 10) {
                SettingSliderRow(title: "Left X", valueText: String(format: "%+.1f", store.lens.viewer.leftX), value: $store.lens.viewer.leftX, range: -8...8, step: 0.5)
                SettingSliderRow(title: "Left Y", valueText: String(format: "%+.1f", store.lens.viewer.leftY), value: $store.lens.viewer.leftY, range: -8...8, step: 0.5)
                SettingSliderRow(title: "Right X", valueText: String(format: "%+.1f", store.lens.viewer.rightX), value: $store.lens.viewer.rightX, range: -8...8, step: 0.5)
                SettingSliderRow(title: "Right Y", valueText: String(format: "%+.1f", store.lens.viewer.rightY), value: $store.lens.viewer.rightY, range: -8...8, step: 0.5)
            }.padding(.top, 8)
        }
        .font(.subheadline.weight(.semibold))
        .settingCardStyle()

        HStack {
            Spacer()
            Button("Reset Optics Defaults", role: .destructive) { store.resetLens() }
                .font(.caption.weight(.semibold))
        }
    }

    @ViewBuilder private var controlsPane: some View {
        VStack(spacing: 12) {
            SettingSliderRow(
                title: "Pointer & Stick Aim Speed",
                valueText: String(format: "%.2f×", store.prefs.pointerSpeed),
                value: $store.prefs.pointerSpeed,
                range: 0.5...2.0, step: 0.05
            )
            SettingSliderRow(
                title: "2-Finger & Stick Scroll Speed",
                valueText: String(format: "%.2f×", store.prefs.scrollSpeed),
                value: $store.prefs.scrollSpeed,
                range: 0.5...2.0, step: 0.05
            )
            Divider().overlay(Color.white.opacity(0.08))
            Toggle("Invert Vertical Scroll", isOn: $store.prefs.invertScroll).font(.subheadline.weight(.medium))
            Toggle("Controller & Tap Haptics", isOn: $store.prefs.haptics).font(.subheadline.weight(.medium))
            Toggle("UI Click & Pop Sounds", isOn: $store.prefs.sounds).font(.subheadline.weight(.medium))
        }
        .settingCardStyle()

        VStack(alignment: .leading, spacing: 6) {
            Text("DualShock 4 Quick Map").font(.subheadline.weight(.semibold))
            Text("• Touchpad glide / Left Stick aims · L2 slows aim on web/UI\n• ✕ / Touchpad click / R2 selects · Hold & slide drags pages or 360° video\n• 2-finger Touchpad / Right Stick scrolls at cursor or sets grab depth\n• Options toggles App Dock · Hold Share + Options (0.8s) toggles PC Gamepad")
                .font(.caption).foregroundStyle(.secondary)
        }
        .settingCardStyle()

        HStack {
            Spacer()
            Button("Reset Control Defaults") { store.resetPrefs() }
                .font(.caption.weight(.semibold))
        }
    }

    @ViewBuilder private var roomPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Default Web Page Mode").font(.subheadline.weight(.medium))
                Picker("Browser Mode", selection: $store.prefs.desktopBrowser) {
                    Text("Desktop (1080p)").tag(true)
                    Text("Mobile (540p)").tag(false)
                }.pickerStyle(.segmented)
            }
            Divider().overlay(Color.white.opacity(0.08))
            Toggle(isOn: $store.prefs.adBlock) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ad Blocker (YouTube & Browser)").font(.subheadline.weight(.medium))
                    Text("Blocks ad/tracker networks and auto-skips YouTube video ads")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider().overlay(Color.white.opacity(0.08))
            VStack(alignment: .leading, spacing: 6) {
                Text("Starting Room Ambience").font(.subheadline.weight(.medium))
                Picker("Ambience", selection: $store.prefs.defaultMood) {
                    Text("Natural Room").tag(Float(0.0))
                    Text("Twilight").tag(Float(0.55))
                    Text("Cinema Dark").tag(Float(0.88))
                }.pickerStyle(.segmented)
            }
        }
        .settingCardStyle()

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Streaming & Web Accounts").font(.subheadline.weight(.semibold))
                Text("Sign in once cleanly with touch before wearing the headset.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Sign In") {
                dismiss()
                onOpenSignIn()
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
        }
        .settingCardStyle()
    }

    @ViewBuilder private var pcPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $store.prefs.autoPCGamepad) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto Xbox Gamepad on My PC").font(.subheadline.weight(.medium))
                    Text("Switches directly to Xbox 360 controller mode when PC desktop connects.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .settingCardStyle()

        VStack(alignment: .leading, spacing: 8) {
            Text("Flat PC Games (My PC Mode)").font(.subheadline.weight(.semibold))
            Text("1. Run Start-PC.cmd on Windows and pick [1] My PC.\n2. Scan the QR code inside Cozzy AR -> My PC.\n3. Tap Gamepad (or hold Share + Options 0.8s) to drive XInput games — works with your DS4 paired to either iPhone OR PC.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .settingCardStyle()

        VStack(alignment: .leading, spacing: 8) {
            Text("SteamVR 3D Games (With DS4DualVR Motion Hands)").font(.subheadline.weight(.semibold))
            Text("1. Connect your DualShock 4 to your PC (USB or Windows Bluetooth) and close SteamVR if Error 108 is open.\n2. Open DS4DualVR (run_app.bat) -> Start Cozzy iPhone VR QR, OR Start-PC.cmd [2] SteamVR.\n3. Scan QR in Cozzy AR until the PC window turns green ('iPhone Cozzy VR CONNECTED!'), then click Launch / Restart SteamVR.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .settingCardStyle()
    }

    @ViewBuilder private var diagnosticsPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("App & Hardware").font(.subheadline.weight(.semibold))
            Text("Build: \(store.versionSummary)").font(.caption).foregroundStyle(.secondary)
            Text("Controller: \(store.padConnected ? store.padName : "None paired to iPhone (PC DS4 relay supported)")").font(.caption).foregroundStyle(.secondary)
            Text("Optics: \(store.lensBadgeText)").font(.caption).foregroundStyle(.secondary)
        }
        .settingCardStyle()

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Last Session Log").font(.subheadline.weight(.semibold))
                Spacer()
                if let log = store.reportText {
                    ShareLink(item: log) {
                        Label("Share Log", systemImage: "square.and.arrow.up").font(.caption.weight(.semibold))
                    }
                }
            }
            Text(store.reportText ?? "No AR session recorded yet on this device.")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .settingCardStyle()
    }
}

private struct SettingSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let step: Float

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Text(valueText).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.tint)
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}

private struct SettingCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.11), lineWidth: 1))
    }
}

extension View {
    func settingCardStyle() -> some View { modifier(SettingCardModifier()) }
}

/// Visual DualShock 4 reference sheet keeping control learning clean and out of Home's launch surface.
struct ControllerGuideSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("DualShock 4 & PC Controls", systemImage: "gamecontroller.fill").font(.headline.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            Divider().overlay(Color.white.opacity(0.10))
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    guideRow("hand.draw.fill", "Aim & Move Windows", "Touchpad glide or Left Stick aims · Hold ✕ on bottom pill bar to drag window in 3D space (R-Stick Y changes depth).")
                    guideRow("checkmark.circle.fill", "Select & Drag Web", "✕, Touchpad click, or R2 clicks · Hold & slide across a webpage to swipe or pan 360° videos · L2 slows cursor for tiny buttons.")
                    guideRow("arrow.up.and.down", "Scroll & Step", "2-finger Touchpad or Right Stick scrolls smoothly right at cursor · D-pad steps focus across UI buttons or scrolls pages.")
                    guideRow("plus.magnifyingglass", "Size, Back & Recenter", "L1 / R1 shrinks & enlarges focused window · ○ goes Back / exits 360° · □ Play/Pause · △ Brings all windows in front.")
                    guideRow("view.3d", "360° / 180° VR Mode", "R1 cycles 360° -> 360° 3D -> 180° 3D · D-pad L/R seeks ±10s · △ recenters horizon · Options peeks out.")
                    guideRow("desktopcomputer", "PC & Xbox Gamepad", "Hold Share + Options (0.8s) toggles Xbox 360 controller mode · Options taps Dock · Hold Options (1.1s) exits session.")
                }
                .padding(18)
            }
        }
        .background(Color(red: 0.06, green: 0.07, blue: 0.11).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private func guideRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .settingCardStyle()
    }
}

/// Interactive touch web browser for logging into streaming services cleanly before putting on the headset.
struct SignInBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var place = "https://www.youtube.com/"
    @State private var nav = NavState()

    @Observable @MainActor final class NavState {
        weak var webView: WKWebView?
        var canGoBack = false
        var canGoForward = false
        var loading = false
        var title = "YouTube"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { nav.webView?.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!nav.canGoBack)
                Button { nav.webView?.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!nav.canGoForward)
                Button { nav.webView?.reload() } label: { Image(systemName: "arrow.clockwise") }
                Picker("Website", selection: $place) {
                    Text("YouTube").tag("https://www.youtube.com/")
                    Text("Crunchyroll").tag("https://www.crunchyroll.com/")
                    Text("JioHotstar").tag("https://www.hotstar.com/in")
                    Text("Netflix").tag("https://www.netflix.com/")
                    Text("Prime").tag("https://www.primevideo.com/")
                }
                .pickerStyle(.segmented)
                if nav.loading { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider().overlay(Color.white.opacity(0.10))
            Page(address: place, nav: nav).ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
    }

    struct Page: UIViewRepresentable {
        let address: String
        let nav: NavState

        func makeCoordinator() -> Box { Box(nav: nav) }
        final class Box: NSObject, WKNavigationDelegate {
            var last = ""
            let nav: NavState
            init(nav: NavState) { self.nav = nav }

            func webView(_ v: WKWebView, didStartProvisionalNavigation _: WKNavigation!) {
                Task { @MainActor in
                    nav.loading = true
                    nav.canGoBack = v.canGoBack
                    nav.canGoForward = v.canGoForward
                }
            }
            func webView(_ v: WKWebView, didFinish _: WKNavigation!) {
                Task { @MainActor in
                    nav.loading = false
                    nav.canGoBack = v.canGoBack
                    nav.canGoForward = v.canGoForward
                    nav.title = v.title ?? ""
                }
            }
            func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
                guard let url = a.request.url, let safe = inAppURL(url, desktop: true) else { decisionHandler(.cancel); return }
                if safe != url && a.targetFrame?.isMainFrame != false { v.load(URLRequest(url: safe)); decisionHandler(.cancel); return }
                decisionHandler(WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow)
            }
        }
        func makeUIView(context: Context) -> WKWebView {
            let v = WKWebView(frame: .zero, configuration: Web.configuration(desktop: true))
            v.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
            v.navigationDelegate = context.coordinator
            Task { @MainActor in nav.webView = v }
            return v
        }
        func updateUIView(_ v: WKWebView, context: Context) {
            guard context.coordinator.last != address, let u = URL(string: address) else { return }
            context.coordinator.last = address
            v.load(URLRequest(url: u))
        }
    }
}
