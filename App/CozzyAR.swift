import SwiftUI
import MetalKit
import WebKit
import AVFoundation
import UniformTypeIdentifiers
import GameController

@main
struct CozzyARApp: App {
    @StateObject private var studio = Studio()
    var previewTest:Bool {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--paired")
        #else
        return false
        #endif
    }
    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.black.ignoresSafeArea()
                if previewTest {
                    PairedPreview(id:"demo",lens:Viewer())
                } else if studio.active {
                    Headset(studio:studio).ignoresSafeArea().persistentSystemOverlays(.hidden)
                } else {
                    Launch(studio:studio)
                }
            }
            .preferredColorScheme(.dark)
            .onAppear {
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--preview") {
                    DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                        studio.lens.hands = false
                        let args = ProcessInfo.processInfo.arguments
                        if args.contains("--offsets") {
                            studio.lens.viewer.trayAligned = false
                            studio.lens.viewer.leftX = 2
                            studio.lens.viewer.rightY = -1
                        }
                        if args.contains("--movie") {
                            let docs = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
                            studio.load(docs.appendingPathComponent("stereo.mp4"))
                            studio.load(docs.appendingPathComponent("stereo.srt"))
                            studio.format = .side
                        }
                        if args.contains("--webtest") { studio.webLaunch = .youtube }
                        if args.contains("--site-probe") {
                            let docs = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
                            for host in ["m.youtube.com","www.crunchyroll.com"] {
                                let config = WKWebViewConfiguration()
                                config.websiteDataStore = .nonPersistent()
                                config.allowsInlineMediaPlayback = true
                                let probe = WKWebView(frame:CGRect(x:0,y:0,width:438,height:226),configuration:config)
                                probe.load(URLRequest(url:URL(string:"https://"+host+"/")!))
                                DispatchQueue.main.asyncAfter(deadline:.now()+10) {
                                    probe.evaluateJavaScript("""
                                    [document.readyState,document.body?.innerText.length>50,document.querySelectorAll('a[href]').length,!!document.querySelector('ytm-app,ytd-app')].join(' ')
                                    """) { value,_ in
                                        let status = host+"  "+(value as? String ?? "no DOM")
                                        try? status.write(to:docs.appendingPathComponent(host),atomically:true,encoding:.utf8)
                                        probe.stopLoading()
                                    }
                                }
                            }
                        }
                        studio.start(test:args.contains("--grid") || args.contains("--offsets"))
                        if args.contains("--apps") { studio.checkWorkspace() }
                        if args.contains("--keys") { studio.show(.keyboard); studio.command("A") }
                        if args.contains("--solids") {
                            studio.clock = false
                            studio.show(.solid)
                            studio.command("Sunset")
                        }
                        if args.contains("--night") {
                            studio.clock = false
                            studio.show(.game)
                            studio.command("Night")
                        }
                        if args.contains("--play") { studio.clock = false; studio.show(.game) }
                        if args.contains("--theater") { studio.show(.theater) }
                        if args.contains("--photo"),let image = Renderer.backdrop {
                            studio.clock = false
                            studio.ui.photos = [image,image,image]
                            studio.show(.gallery)
                            studio.command("Expand")
                        }
                        if args.contains("--skeleton") {
                            studio.clock = false
                            var joints: [Point2?] = [Point2(0,-0.21)]
                            for finger in 0...4 {
                                let side = Float(finger-2)
                                for index in 1...4 {
                                    let t = Float(index)
                                    let x = side * (0.035+0.013*t)
                                    let y = -0.145 + t*(0.10-abs(side)*0.014)
                                    joints.append(Point2(x,y))
                                }
                            }
                            var demo = HandMotion()
                            demo.ingest(HandSample(joints:joints,gap:1),at:1)
                            demo.tick(1.04,0.05)
                            studio.ui.demo = demo
                        }
                        if args.contains("--ink") {
                            studio.clock = false
                            studio.show(.ink)
                            studio.ui.strokes = [Stroke(color:0,path:(0..<80).map { i in
                                let x = Float(i)*0.009-0.35
                                return Point2(x,sin(12*x)*0.14)
                            })]
                            studio.ui.redraw = true
                        }
                    }
                }
                #endif
            }
            .statusBarHidden(true)
            .alert("Cozzy AR",isPresented:Binding(get:{ !studio.alert.isEmpty },set:{ if !$0 { studio.alert = "" } })) {
                Button("OK") { studio.alert = "" }
            } message: { Text(studio.alert) }
        }
    }
}

struct Headset: UIViewRepresentable {
    let studio: Studio
    func makeUIView(context:Context) -> MTKView {
        let screen = UIScreen.main
        let v = MTKView(frame:screen.bounds,device:studio.renderer?.gpu)
        v.autoResizeDrawable = false
        #if targetEnvironment(simulator)
        v.framebufferOnly = false
        #endif
        v.drawableSize = viewport(screen.nativeBounds.size,scale:0.9)
        studio.stage = v
        v.delegate = studio
        if let web = studio.webLaunch {
            studio.webLaunch = nil
            DispatchQueue.main.async { [weak studio] in
                if let studio, studio.active { studio.openWeb(web) }
            }
        }
        v.preferredFramesPerSecond = 60
        v.clearColor = MTLClearColorMake(0,0,0,1)
        let tap = UITapGestureRecognizer(target:context.coordinator,action:#selector(Input.tap))
        let hold = UILongPressGestureRecognizer(target:context.coordinator,action:#selector(Input.hold(_:)))
        let twice = UITapGestureRecognizer(target:context.coordinator,action:#selector(Input.center))
        twice.numberOfTapsRequired = 2
        tap.require(toFail:twice)
        for recognizer in [tap,twice,hold] as [UIGestureRecognizer] { recognizer.delegate = context.coordinator }
        v.addGestureRecognizer(tap)
        v.addGestureRecognizer(twice)
        v.addGestureRecognizer(hold)
        return v
    }
    func updateUIView(_ uiView: MTKView,context:Context) {}
    func makeCoordinator() -> Input { Input(studio) }
    class Input:NSObject,UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch) -> Bool {
            guard let web = studio.browser else { return true }
            if gestureRecognizer is UILongPressGestureRecognizer { return !web.contains(touch.view) }
            return false
        }
        let studio: Studio
        init(_ studio:Studio) { self.studio = studio }
        @objc func tap() { studio.press() }
        @objc func center() { studio.recenter() }
        @objc func hold(_ g:UILongPressGestureRecognizer) { if g.state == .began { studio.leave() } }
    }
}

enum Menu: String,Identifiable {
    case optics, browser, desktop, help, media, hands, youtube, anime
    var id:String { rawValue }
}

struct Launch:View {
    @ObservedObject var studio: Studio
    @State private var sheet: Menu?
    @State private var pick = false
    @State private var wantsHands = false
    @State private var wantsApps = false
    @State private var wantsTest = false
    @State private var wantsStream = false
    @State private var accepted = false
    @State private var consent = false
    let ice = Color(red:0.63,green:0.95,blue:1)
    var body:some View {
        GeometryReader { geo in
            ZStack {
                Image(uiImage:Renderer.backdrop ?? UIImage()).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).clipped()
                LinearGradient(colors:[.black.opacity(0.86),.black.opacity(0.13),.clear],startPoint:.leading,endPoint:.trailing)
                LinearGradient(colors:[.black.opacity(0.45),.clear,.black.opacity(0.83)],startPoint:.top,endPoint:.bottom)
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Image(systemName:"circle.dotted.circle").font(.title).foregroundStyle(ice)
                        Text("COZZY  AR").tracking(3).font(.system(size:15,weight:.heavy))
                        Spacer()
                        Label(studio.lens.stereo ? "Headset" : "Single view",systemImage:"visionpro")
                        Text("•").foregroundStyle(ice)
                        Text(Date(),style:.time)
                        Button { sheet = .help } label: { Image(systemName:"questionmark.circle").font(.title2) }.padding(.leading,6)
                    }.font(.subheadline.weight(.medium))
                    Spacer()
                    Text("0.6.0 (6)   /   ORBITAL LOUNGE").tracking(2).font(.system(size:11,weight:.bold)).foregroundStyle(ice)
                    Text("Your private orbit").font(.system(size:min(52,geo.size.height*0.117),weight:.semibold,design:.rounded))
                    HStack(spacing:12) {
                        Button { proceed() } label: {
                            Label(studio.info.isEmpty ? "Enter orbit" : "Open cinema",systemImage:"play.fill")
                                .font(.headline).padding(.horizontal,22).frame(height:50).foregroundStyle(.black).background(.white,in:Capsule())
                        }
                        Button { sheet = .hands } label: {
                            Label(studio.lens.hands ? "Check hands" : "Hands off",systemImage:"hand.raised.fill")
                                .font(.headline).padding(.horizontal,18).frame(height:50)
                                .background(.ultraThinMaterial,in:Capsule())
                        }
                        Button { wantsApps = true; proceed() } label: {
                            Label("Apps",systemImage:"circle.grid.3x3.fill")
                                .font(.headline).padding(.horizontal,18).frame(height:50)
                                .background(.ultraThinMaterial,in:Capsule())
                        }
                        if !studio.info.isEmpty {
                            Text(studio.info).font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer()
                    HStack(spacing:9) {
                        launchItem("YouTube","play.rectangle.fill") { studio.webLaunch = .youtube; proceed() }
                        launchItem("Crunchyroll","sparkles.tv") { studio.webLaunch = .anime; proceed() }
                        launchItem("Library","folder.fill") { sheet = .media }
                        launchItem("Web","safari.fill") { sheet = .browser }
                        launchItem("PC screen","display") { sheet = .desktop }
                        launchItem("Headset","slider.horizontal.3") { sheet = .optics }
                    }
                }.buttonStyle(.plain).padding(.horizontal,max(geo.safeAreaInsets.leading+16,64)).padding(.vertical,24)
            }.frame(width:geo.size.width,height:geo.size.height)
        }.ignoresSafeArea()
        .sheet(item:$sheet,onDismiss:{
            if wantsTest || wantsStream || wantsHands || wantsApps { proceed() }
        }) { option in
            switch option {
            case .browser: Browser(studio:studio,initial:"")
            case .youtube: Browser(studio:studio,initial:"https://www.youtube.com")
            case .anime: Browser(studio:studio,initial:"https://www.crunchyroll.com")
            case .hands: HandsPanel(studio:studio,check:{ wantsHands = true; sheet = nil },preview:{ wantsApps = true; sheet = nil })
            case .optics: Optics(studio:studio) { wantsTest = true; sheet = nil }
            case .desktop: DesktopPanel(studio:studio) { wantsStream = true; sheet = nil }
            case .media: Library(studio:studio)
            case .help: HelpPanel()
            }
        }
        .onAppear {
            if let menu = studio.nextMenu {
                studio.nextMenu = nil
                sheet = menu
            }
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--hands-panel") { sheet = .hands }
            #endif
        }
        .alert("Stay seated",isPresented:$consent) {
            Button("Cancel",role:.cancel) { studio.webLaunch = nil; wantsTest = false; wantsStream = false; wantsHands = false; wantsApps = false }
            Button("Continue") { accepted = true; proceed() }
        } message: {
            Text("Use a clear seated space. Camera views may lag and lack depth. For web, check both pictures match before mounting. Exit on discomfort or a blank eye. Hold outside web content or press Options to exit. Double-tap to recenter.")
        }
    }
    func proceed() {
        if !wantsHands && !accepted { consent = true; return }
        studio.start(test:wantsTest,live:wantsStream,check:wantsHands,launcher:wantsApps)
        wantsApps = false
        wantsHands = false
        wantsTest = false
        wantsStream = false
    }
    func launchItem(_ text:String,_ icon:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            VStack(spacing:5) {
                Image(systemName:icon).foregroundStyle(ice).font(.system(size:19))
                Text(text).font(.system(size:15,weight:.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth:.infinity,minHeight:68)
            .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:19))
            .overlay(RoundedRectangle(cornerRadius:19).stroke(.white.opacity(0.21)))
        }
    }
}

struct SheetBody<Content:View>:View {
    @Environment(\.dismiss) var dismiss
    let title:String
    @ViewBuilder let content:()->Content
    var body:some View {
        NavigationStack {
            Form { content() }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct Library:View {
    @ObservedObject var studio:Studio
    @State private var pick = false
    @State private var error = ""
    @State private var album = false
    @AppStorage("memo") private var memo = ""
    var body:some View {
        SheetBody(title:"Cinema library") {
            Section {
                Button { pick = true } label: { Label("Choose video, audio, picture or .srt",systemImage:"folder") }
                if !studio.info.isEmpty {
                    Text(studio.info)
                    Button("Unload",role:.destructive) { studio.cinema.close(); studio.info = ""; studio.format = .flat }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
            } footer:{ Text("Open a movie first, then optionally choose UTF-8 SRT subtitles. Use Files for downloaded media. The app keeps your playback position.") }
            Section {
                Button { album = true } label: {
                    Label("Choose up to 8 photos or panoramas",systemImage:"photo.stack")
                }.fileImporter(isPresented:$album,allowedContentTypes:[.image],allowsMultipleSelection:true) { selection in
                    do { try studio.loadPhotos(selection.get()); error = "" }
                    catch { self.error = error.localizedDescription }
                }
                if studio.photoCount > 0 {
                    Text("\(studio.photoCount) photos ready  •  Enter orbit or choose Apps → Photos")
                    Button("Clear photo tray") {
                        studio.ui.photos = []
                        studio.photoCount = 0
                        studio.showAlbum = false
                    }
                }
            } header: { Text("Photo tray") } footer: { Text("Photos stay in memory until cleared or the app closes. Expand wraps a panorama around you.") }
            Picker("Screen format",selection:$studio.format) {
                ForEach(Format.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            Section {
                TextField("Your note",text:$memo,axis:.vertical)
                    .lineLimit(2...4)
                    .onChange(of:memo) { _,value in
                        if value.count > 180 { memo = String(value.prefix(180)) }
                    }
            } header: { Text("Floating note") } footer: {
                Text("A note opens to your left in the headset. Clear the text to remove it. Saved on this device.")
            }
        }.fileImporter(isPresented:$pick,allowedContentTypes:[.movie,.audio,.image,UTType(filenameExtension:"srt") ?? .data]) { result in
            do {
                studio.load(try result.get())
                error = studio.alert
                studio.alert = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct Optics:View {
    @ObservedObject var studio:Studio
    let test:()->Void
    var body:some View {
        SheetBody(title:"Headset & environment") {
            Section {
                Button(action:test) {
                    Label("Check alignment",systemImage:"scope").font(.headline)
                }
                setting("Lens centers (mm)",$studio.lens.viewer.separation,55...75,0.5)
                Picker("Phone position",selection:$studio.lens.viewer.trayAligned) {
                    Text("Bottom tray").tag(true)
                    Text("Centered").tag(false)
                }.pickerStyle(.segmented)
                Toggle("Match left and right panels",isOn:$studio.lens.viewer.matched)
                Button("Reset IRUSU alignment") {
                    studio.lens.viewer = Viewer()
                    studio.lens.ipd = 63
                    studio.lens.stereo = true
                }
            } header: {
                Text("IRUSU Monster   •   v0.4 optics")
            } footer: {
                Text("Set lens centers to the distance between the two lenses. Choose Centered if the phone sits in the middle of the holder. The stationary grid has one gold dot per eye. Tap to exit. Stop if you see double or feel strain.")
            }
            Section("Fine alignment") {
                setting("Left horizontal",$studio.lens.viewer.leftX,-4...4,0.25)
                setting("Right horizontal",$studio.lens.viewer.rightX,-4...4,0.25)
                setting("Left vertical",$studio.lens.viewer.leftY,-4...4,0.25)
                setting("Right vertical",$studio.lens.viewer.rightY,-4...4,0.25)
                setting("Black margin (mm)",$studio.lens.viewer.inset,0...6,0.25)
                setting("Lens distance (mm)",$studio.lens.viewer.focal,38...52,0.5)
                setting("Distortion strength",$studio.lens.viewer.strength,0...1.25,0.025)
                setting("Display width (mm)",$studio.lens.viewer.displayWidth,125...175,0.25)
                if !studio.lens.viewer.matched {
                    setting("Virtual IPD (mm)",$studio.lens.ipd,50...76,1)
                    setting("Distance (m)",$studio.lens.distance,1...4,0.05)
                }
                Text("Offsets are in millimeters. Positive values move right or up. Display width defaults to iPhone 17 Pro Max. Distortion 1.00 uses IRUSU’s profile.").font(.footnote)
            }
            Section {
                Picker("Scene",selection:Binding(get:{studio.space},set:{studio.overrideScene = true; studio.space = $0})) {
                    ForEach(Space.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Split view for VR", isOn:$studio.lens.stereo)
                Toggle("Lightweight rendering",isOn:$studio.lens.viewer.economy)
                Toggle("Fixed screen • controller aiming",isOn:$studio.lens.viewer.still)
                Toggle("Pinch selection • camera",isOn:$studio.lens.hands)
                if studio.lens.hands { Toggle("Resize with two pinches • experimental",isOn:$studio.lens.twoHands) }
                Toggle("Select after 1.5 seconds of aiming",isOn:$studio.lens.dwell)
                Toggle("Room planes, mesh and depth • experimental",isOn:$studio.lens.mesh)
            } footer: { Text("Room uses one rear camera for both eyes. Keep the camera clear. For camera-free playback, choose Orbit or Void and disable pinch selection and room mapping.") }
            Section("Cinema") {
                setting("Screen scale",$studio.lens.scale,0.42...1.65,0.01)
                setting("Cabin dimming",$studio.lens.darken,0...1,0.01)
                Button("Restore defaults") { studio.lens = Lens() }
            }
        }.onDisappear { studio.lens.save() }
    }
    func setting(_ name:String,_ value:Binding<Float>,_ range:ClosedRange<Float>,_ step:Float) -> some View {
        HStack {
            Text(name).frame(width:178,alignment:.leading)
            Slider(value:value,in:range,step:step)
            Text(String(format:"%.2f",value.wrappedValue)).monospacedDigit().frame(width:75)
        }
    }
}

struct HandsPanel: View {
    @AppStorage("handSide6") private var side = 0
    @AppStorage("diagnostics6") private var report = false
    @AppStorage("timing6") private var timings = ""
    @AppStorage("lastExit6") private var reason = ""
    @ObservedObject var studio: Studio
    let check: () -> Void
    let preview: () -> Void
    @Environment(\.openURL) var openURL
    @Environment(\.scenePhase) var phase
    @AppStorage("useFinger") private var fingers = true
    @AppStorage("showBones") private var bones = true
    @State private var permission = AVCaptureDevice.authorizationStatus(for:.video)
    var body: some View {
        SheetBody(title:"Hand tracking") {
            Section {
                Toggle("Pinch to select in the headset",isOn:$studio.lens.hands)
                Picker("Preferred hand",selection:$side) {
                    Text("Auto").tag(0)
                    Text("Left").tag(-1)
                    Text("Right").tag(1)
                }.pickerStyle(.segmented)
                Text(studio.lens.hands ? (bones ? "Headset hands on • Model visible" : "Headset hands on • Pointer only") : "Headset hands off • Test works independently")
                    .font(.footnote).foregroundStyle(.mint)
                if permission == .denied {
                    Button("Open camera settings") {
                        if let url = URL(string:UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } else if permission == .restricted {
                    Text("Camera access is restricted on this phone.")
                } else {
                    Button(action:check) { Label("Test with rear camera",systemImage:"camera.viewfinder") }
                    Button(action:preview) { Label("Preview headset settings",systemImage:"viewfinder") }
                }
            } footer: {
                Text("Test uses one wire hand. Preview uses your actual settings. Take the phone out of the headset. Hold it sideways with the port on the right. Show your whole hand to the back camera in good light. Follow the four prompts. Hold a palm, pinch until calibrated, open and pinch again, then make a fist. Tap to exit. The last number is hand scans per second.")
            }
            Section("In the headset") {
                Toggle("Point with your index finger",isOn:$fingers)
                Toggle("Virtual hands in VR",isOn:$bones)
                Text("Uncover the rear camera. Hold up a still open palm for Apps. Make a fist to dismiss. Point at a control, then pinch to select. Hold to drag a window, or pinch twice to focus and restore it. Turn off pointing to aim with your head.")
                Button("Reset pinch calibration") { UserDefaults.standard.removeObject(forKey:"handThreshold5") }
                Toggle("Resize with two pinches",isOn:$studio.lens.twoHands).disabled(!studio.lens.hands)
                Toggle("Select with a 1.5 second gaze",isOn:$studio.lens.dwell)
            }
            Section("Session report • 0.6.0 (6)") {
                Toggle("Keep last timing report on this iPhone",isOn:$report)
                    .onChange(of:report) { _,enabled in if !enabled { timings = "" } }
                Text("Exit to see the latest report. Only counts and timings are saved. Metal frame timings exclude web pages.")
                    .font(.footnote)
                if !reason.isEmpty { Text("Last exit • "+reason) }
                if report && !timings.isEmpty { Text(timings).font(.caption.monospacedDigit()).textSelection(.enabled) }
                Button("Clear report") { reason = ""; timings = "" }
            }
        }
        .onChange(of:phase) { _, value in
            if value == .active { permission = AVCaptureDevice.authorizationStatus(for:.video) }
        }
        .onDisappear { studio.lens.save() }
    }
}

struct DesktopPanel:View {
    @ObservedObject var studio:Studio
    let open:()->Void
    var body:some View {
        SheetBody(title:"PC screen • experimental") {
            Section("On the same private Wi-Fi") {
                Text("Start the Cozzy AR companion on Windows. Choose view only, CONTROL for optional mouse and typing, or VR for the experimental SteamVR driver. Paste the private pairing line below. Keep your controller and any call microphone connected to the PC.")
                SecureField("Pairing line",text:$studio.pairing).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Connect to PC",action:open).disabled(studio.pairing.isEmpty)
                Text("For a floating YouTube screen or a video call, open it on your PC first. This shares the first monitor including notifications. Some content may be blank. The stream ends when you exit.").font(.footnote)
            }
        }
    }
}

struct HelpPanel:View {
    var body:some View {
        SheetBody(title:"Quick guide") {
            Text("Check hands → Test with rear camera runs the four-step palm, pinch and fist tutorial. Open your fingers first after losing tracking. Apps → Play → Night starts Night Watch. Pinch the moving shadow in your beam.")
            Text("Keep the charging port on your right. Hold a still open palm for Apps. Point your index finger and pinch to select. Close your fist to hide controls. Grab a panel to drag and release to place. Double-pinch to bring it forward or send it back.")
            Text("Apps → YouTube, Anime, or More → Web opens two views of one page. Find searches, Tab switches pages and Apps returns. Pinch to click or hold and swipe to scroll. Phone switches the same page to touch. Use VR to return. Check both images before mounting. Exit if either eye is blank.")
            Text("Apps → Cinema blends your room with a scene in 25% steps. Keys edits your floating note. Draw with a held pinch. Play switches between pointing and pinch games. More → Reset restores window positions. Anime opens Crunchyroll. Remove the viewer to use login forms or choose files.")
            Text("Tap away from the dock to hide or reveal it. Double-tap to recenter. Hold the screen to exit. Move follows your aim until you tap again. It moves the clock when visible, otherwise the movie.")
            Text("DualShock 4 • D-pad up opens Apps. Left and right adjust immersion. Left stick aims, × selects or toggles ink, ○ closes tools, △ recenters, □ plays or pauses. L1 and R1 resize. Options exits.")
            Text("Stay seated. Take off the headset before walking or using the Library, Web or PC setup screens. Stop if you feel dizzy or see double.")
            DisclosureGroup("Credits") {
                if let file = Bundle.main.url(forResource:"Credits",withExtension:"txt"),
                   let notice = try? String(contentsOf:file,encoding:.utf8) {
                    Text(notice).font(.footnote)
                }
            }
        }
    }
}

struct Browser:View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var studio:Studio
    @State private var web: WKWebView
    @State private var address: String
    @State private var empty: Bool
    @State private var lastNavigation = ""
    @State private var previewID = ""
    @State private var preview = false
    @State private var explain = false
    let youtube: Bool
    init(studio: Studio, initial: String) {
        self.studio = studio
        youtube = initial == "https://www.youtube.com"
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        _web = State(initialValue:WKWebView(frame:.zero,configuration:configuration))
        _address = State(initialValue:initial)
        _empty = State(initialValue:initial.isEmpty)
    }
    @State private var note = ""
    var body:some View {
        VStack(spacing:6) {
            HStack {
                Button { web.goBack() } label: { Image(systemName:"chevron.left") }
                TextField("https://",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).onSubmit(go)
                Button("Go",action:go)
                Button { web.reload() } label: { Image(systemName:"arrow.clockwise") }.disabled(empty)
                Button {
                    guard let page = web.url ?? URL(string:address), page.scheme == "https" else { return }
                    UIApplication.shared.open(page)
                } label: { Image(systemName:"safari") }.disabled(empty)
                if youtube {
                    Button("Headset") {
                        let typed = youTubeVideoID(address)
                        let current = web.url.flatMap { youTubeVideoID($0.absoluteString) }
                        guard let id = (lastNavigation == address ? current ?? typed : typed ?? current) else {
                            note = "Open a YouTube video or paste its HTTPS link into the address field first."
                            return
                        }
                        previewID = id
                        explain = true
                    }
                } else {
                    Button("Pin still") {
                        web.takeSnapshot(with:nil) { image,_ in
                            guard let image else { note = "Couldn't capture this page."; return }
                            studio.cinema.picture(image,name:"Web still")
                            studio.info = "Web still"
                            studio.format = .flat
                            dismiss()
                        }
                    }
                }
                Button("Done") { dismiss() }
            }.padding(.horizontal)
            Text(note.isEmpty ? (youtube ? "Open a video or paste its link, then try Headset. For a movable window use PC screen." : "Handheld web • Pin still saves a picture. For floating video, use PC screen. Protected video may be blank.") : note).font(.caption)
            if empty {
                Spacer()
                Text("Enter a website or choose a shortcut").font(.headline)
                HStack(spacing:20) {
                    Button("YouTube") { address = "https://www.youtube.com"; go() }
                    Button("Crunchyroll") { address = "https://www.crunchyroll.com"; go() }
                }.buttonStyle(.bordered)
                Spacer()
            } else {
                WebSurface(web:web)
            }
        }.padding(.top,10).onAppear { if !empty && web.url == nil { go() } }
        .alert("Experimental fixed screen",isPresented:$explain) {
            Button("Cancel",role:.cancel) {}
            Button("Preview") {
                web.pauseAllMediaPlayback(completionHandler:nil)
                preview = true
            }
        } message: {
            Text("Stay seated. Tap Play on the left before mounting. Check that both sides show the same moving picture. This uses your lens centers without lens warping or head tracking. Exit if one side is blank, images differ, or viewing feels uncomfortable. Some videos block embedding.")
        }
        .fullScreenCover(isPresented:$preview) {
            PairedPreview(id:previewID,lens:studio.lens.viewer)
        }
    }
    func go() {
        let raw = address.contains("://") ? address : "https://"+address
        guard let url = URL(string:raw), url.scheme == "https", url.host != nil else { note = "Use an HTTPS website."; return }
        note = ""
        empty = false
        lastNavigation = address
        web.load(URLRequest(url:url))
    }
}
struct WebSurface:UIViewRepresentable {
    let web:WKWebView
    func makeUIView(context:Context) -> WKWebView { web }
    func updateUIView(_ uiView:WKWebView,context:Context) {}
}
