import UIKit
import WebKit

private final class PairView: UIView { override class var layerClass:AnyClass { CAReplicatorLayer.self } }

/// Spatial browser manager: runs multiple live 3D stereo web windows side-by-side with unlimited + tabs,
/// crisp 720p Desktop Mode, and in-app link confinement so external apps never hijack playback.
@MainActor final class Web: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Site: String { case youtube, anime, movies, browser }
    struct TabKey: Hashable { let win:Int, tab:Int }

    static let desktopSize = CGSize(width:1920,height:1080)
    static let mobileSize = CGSize(width:960,height:540)
    private static let edge:CGFloat = 10
    private static let maxLiveWindows = 6
    private static let maxWarmViews = 8
    private static let blockedNavHosts = ["doubleclick.net","popads.net","popcash.net","propellerads.com","exoclick.com","juicyads.com"]
    private static let adRuleID = "cozzy.adblock.v1"
    private static let adRuleJSON = """
    [
      {"trigger":{"url-filter":"^https?://([a-z0-9-]+[.])*(doubleclick|googlesyndication|googleadservices|google-analytics|googletagmanager|amazon-adsystem|adnxs|taboola|outbrain|pubmatic|rubiconproject|openx|criteo|popads|popcash|propellerads|exoclick|juicyads|zedo|moatads|scorecardresearch|quantserve|adsrvr|advertising)[.]com/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([a-z0-9-]+[.])*(doubleclick|popads|popcash)[.]net/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([a-z0-9-]+[.])*adservice[.]google[.]"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([a-z0-9-]+[.])*youtube[.]com/(pagead/|api/stats/ads|ptracking|get_midroll_info)"},"action":{"type":"block"}},
      {"trigger":{"url-filter":".*"},"action":{"type":"css-display-none","selector":"ytd-ad-slot-renderer,ytd-banner-promo-renderer,ytd-promoted-sparkles-web-renderer,ytd-display-ad-renderer,ytd-companion-slot-renderer,.ytp-ad-overlay-container,.ytp-ad-image-overlay,#player-ads,ins.adsbygoogle,.adsbygoogle,[id^='div-gpt-ad']"}}
    ]
    """

    @MainActor private final class Surface {
        let pair = PairView(), clip = UIView(), sheet = UIView()
        var activeTabID:Int
        var live = true
        var boundsSize = Web.desktopSize

        init(tabID:Int,desktop:Bool) {
            activeTabID = tabID
            pair.addSubview(clip); clip.addSubview(sheet)
            clip.clipsToBounds = true
            sheet.backgroundColor = UIColor(white:0.05,alpha:1)
            sheet.layer.anchorPoint = .zero
            sheet.layer.position = .zero
            sheet.isHidden = true
            (pair.layer as? CAReplicatorLayer)?.instanceCount = 2
            applySize(desktop ? Web.desktopSize : Web.mobileSize)
        }
        func applySize(_ s:CGSize) {
            boundsSize = s
            sheet.bounds = CGRect(x:0,y:0,width:s.width+Web.edge*2,height:s.height+Web.edge*2)
        }
    }

    private struct Tab {
        var site:Site
        var view:WKWebView?
        var desktop:Bool
        var muted:Bool = false
        var fullscreen:Bool = false
        var title:String
        var url:URL?
        var loaded = false
        var still:CGImage? = nil
        var count = 0
        var lastUsed:Double = 0
    }

    let base = UIView()
    private var surfaces:[Int:Surface] = [:]
    private var tabs:[TabKey:Tab] = [:]
    private var recentWins:[Int] = []
    private(set) var liveFocus:Int?
    private var adRules:WKContentRuleList?
    var adBlockEnabled:Bool = true
    var wantsKeys:((Int)->Void)?
    var wantsFullscreen:((Int)->Void)?

    override init() {
        super.init()
        base.backgroundColor = .black
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier:Self.adRuleID,encodedContentRuleList:Self.adRuleJSON) { [weak self] list, _ in
            Task { @MainActor in
                guard let self, let list else { return }
                self.adRules = list
                if self.adBlockEnabled {
                    for (_,tab) in self.tabs { tab.view?.configuration.userContentController.add(list) }
                }
            }
        }
    }

    static func configuration(desktop:Bool = true) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.allowsPictureInPictureMediaPlayback = false
        c.mediaTypesRequiringUserActionForPlayback = []
        c.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        c.preferences.isElementFullscreenEnabled = false
        if !desktop {
            c.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"
        }
        return c
    }

    private func makeView(desktop:Bool,muted:Bool) -> WKWebView {
        let c = Self.configuration(desktop:desktop)
        c.userContentController.addUserScript(WKUserScript(source:Self.script,injectionTime:.atDocumentStart,forMainFrameOnly:false))
        if adBlockEnabled, let adRules { c.userContentController.add(adRules) }
        c.userContentController.add(Relay(self),name:"cozzy")
        let size = desktop ? Self.desktopSize : Self.mobileSize
        let v = WKWebView(frame:CGRect(origin:CGPoint(x:Self.edge,y:Self.edge),size:size),configuration:c)
        if desktop {
            v.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        }
        v.navigationDelegate = self; v.uiDelegate = self
        v.isOpaque = false
        v.backgroundColor = UIColor(white:0.07,alpha:1)
        v.scrollView.backgroundColor = UIColor(white:0.07,alpha:1)
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.isUserInteractionEnabled = false
        if muted { v.evaluateJavaScript("window.__cozzy&&__cozzy.mute(true)") { _,_ in } }
        return v
    }

    func open(_ winID:Int,tabID:Int,_ site:Site,desktop:Bool = true) {
        let surf = Surface(tabID:tabID,desktop:desktop)
        surfaces[winID] = surf
        base.addSubview(surf.pair)
        let v = makeView(desktop:desktop,muted:false)
        let key = TabKey(win:winID,tab:tabID)
        tabs[key] = Tab(site:site,view:v,desktop:desktop,title:"Loading",url:nil,lastUsed:CACurrentMediaTime())
        surf.sheet.addSubview(v)
        loadHome(key)
        touchWindow(winID)
    }

    func addTab(winID:Int,tabID:Int,_ site:Site,desktop:Bool = true) {
        guard let surf = surfaces[winID] else { open(winID,tabID:tabID,site,desktop:desktop); return }
        detachCurrentTab(winID:winID,surf:surf,pauseAudio:false)
        surf.activeTabID = tabID
        surf.applySize(desktop ? Self.desktopSize : Self.mobileSize)
        let v = makeView(desktop:desktop,muted:false)
        let key = TabKey(win:winID,tab:tabID)
        tabs[key] = Tab(site:site,view:v,desktop:desktop,title:"Loading",url:nil,lastUsed:CACurrentMediaTime())
        surf.sheet.addSubview(v)
        loadHome(key)
        touchWindow(winID)
    }

    func selectTab(winID:Int,tabID:Int) {
        guard let surf = surfaces[winID], let existing = tabs[TabKey(win:winID,tab:tabID)] else { return }
        if surf.activeTabID != tabID {
            detachCurrentTab(winID:winID,surf:surf,pauseAudio:false)
            surf.activeTabID = tabID
        }
        surf.applySize(existing.desktop ? Self.desktopSize : Self.mobileSize)
        let key = TabKey(win:winID,tab:tabID)
        ensureAttached(key,onto:surf)
        touchWindow(winID)
    }

    func closeTab(winID:Int,tabID:Int,nextTabID:Int?) {
        let key = TabKey(win:winID,tab:tabID)
        if let t = tabs.removeValue(forKey:key), let v = t.view {
            v.configuration.userContentController.removeAllScriptMessageHandlers()
            v.stopLoading(); v.removeFromSuperview()
        }
        guard let nextTabID else { close(winID); return }
        selectTab(winID:winID,tabID:nextTabID)
    }

    func close(_ winID:Int) {
        for key in Array(tabs.keys) where key.win == winID {
            if let t = tabs.removeValue(forKey:key), let v = t.view {
                v.configuration.userContentController.removeAllScriptMessageHandlers()
                v.stopLoading(); v.removeFromSuperview()
            }
        }
        if let surf = surfaces.removeValue(forKey:winID) {
            surf.pair.removeFromSuperview()
        }
        recentWins.removeAll { $0 == winID }
        if liveFocus == winID { liveFocus = recentWins.first }
    }

    func closeAll() { for winID in Array(surfaces.keys) { close(winID) } }

    func focus(_ winID:Int) {
        guard surfaces[winID] != nil else { return }
        touchWindow(winID)
        if let surf = surfaces[winID] {
            ensureAttached(TabKey(win:winID,tab:surf.activeTabID),onto:surf)
        }
    }

    private func touchWindow(_ winID:Int) {
        liveFocus = winID
        recentWins.removeAll { $0 == winID }
        recentWins.insert(winID,at:0)
        rebalanceLivePool()
    }

    private func ensureAttached(_ key:TabKey,onto surf:Surface) {
        guard var tab = tabs[key] else { return }
        let s = tab.desktop ? Self.desktopSize : Self.mobileSize
        if surf.boundsSize != s { surf.applySize(s) }
        if tab.view == nil {
            let v = makeView(desktop:tab.desktop,muted:tab.muted)
            tab.view = v
            if let url = tab.url, let safe = inAppURL(url,desktop:tab.desktop) {
                v.load(URLRequest(url:safe))
            } else {
                tabs[key] = tab
                loadHome(key)
            }
        }
        tab.lastUsed = CACurrentMediaTime()
        tabs[key] = tab
        if let v = tab.view {
            v.frame = CGRect(origin:CGPoint(x:Self.edge,y:Self.edge),size:s)
            if v.superview !== surf.sheet {
                for sub in surf.sheet.subviews where sub !== v { sub.removeFromSuperview() }
                surf.sheet.addSubview(v)
            }
        }
        surf.live = true
    }

    private func detachCurrentTab(winID:Int,surf:Surface,pauseAudio:Bool) {
        let key = TabKey(win:winID,tab:surf.activeTabID)
        guard var tab = tabs[key], let v = tab.view else { return }
        if pauseAudio { v.pauseAllMediaPlayback(completionHandler:nil) }
        if tab.loaded {
            v.takeSnapshot(with:nil) { [weak self] image,_ in
                guard let self else { return }
                if let cg = image?.cgImage, !Self.isBlankWhite(cg) {
                    self.tabs[key]?.still = cg; self.tabs[key]?.count += 1
                }
                if self.surfaces[winID]?.activeTabID != key.tab || !(self.surfaces[winID]?.live ?? false) {
                    v.removeFromSuperview()
                }
            }
        } else {
            v.removeFromSuperview()
        }
        tab.lastUsed = CACurrentMediaTime()
        tabs[key] = tab
    }

    /// Keeps multiple open floating windows live side-by-side up to maxLiveWindows without blocking multitasking.
    private func rebalanceLivePool() {
        let openWinIDs = Array(surfaces.keys)
        let keepLive = liveWebPool(recent:recentWins,openWebIDs:openWinIDs,maxLive:Self.maxLiveWindows)
        for winID in openWinIDs {
            guard let surf = surfaces[winID] else { continue }
            let wantLive = keepLive.contains(winID)
            if surf.live && !wantLive {
                surf.live = false
                surf.sheet.isHidden = true
                detachCurrentTab(winID:winID,surf:surf,pauseAudio:true)
            } else if !surf.live && wantLive {
                surf.live = true
                ensureAttached(TabKey(win:winID,tab:surf.activeTabID),onto:surf)
            }
        }
        // Hibernate surplus detached hidden tabs only if total active WKWebViews exceed maxWarmViews.
        let activeKeys = Set(surfaces.filter { $0.value.live }.map { TabKey(win:$0.key,tab:$0.value.activeTabID) })
        let warmExtra = tabs.filter { !activeKeys.contains($0.key) && $0.value.view != nil }
            .sorted { $0.value.lastUsed < $1.value.lastUsed }
        let totalViews = activeKeys.count + warmExtra.count
        if totalViews > Self.maxWarmViews {
            for (key,_) in warmExtra.prefix(totalViews - Self.maxWarmViews) {
                if let v = tabs[key]?.view {
                    v.configuration.userContentController.removeAllScriptMessageHandlers()
                    v.stopLoading(); v.removeFromSuperview()
                }
                tabs[key]?.view = nil
            }
        }
    }

    func has(_ winID:Int) -> Bool { surfaces[winID] != nil }
    func isLive(_ winID:Int) -> Bool { surfaces[winID]?.live ?? false }
    func activeTabID(_ winID:Int) -> Int? { surfaces[winID]?.activeTabID }
    func isDesktop(_ winID:Int) -> Bool {
        guard let surf = surfaces[winID] else { return true }
        return tabs[TabKey(win:winID,tab:surf.activeTabID)]?.desktop ?? true
    }
    func isMuted(_ winID:Int) -> Bool {
        guard let surf = surfaces[winID] else { return false }
        return tabs[TabKey(win:winID,tab:surf.activeTabID)]?.muted ?? false
    }
    func isFullscreen(_ winID:Int) -> Bool {
        guard let surf = surfaces[winID] else { return false }
        return tabs[TabKey(win:winID,tab:surf.activeTabID)]?.fullscreen ?? false
    }
    func canGoBack(_ winID:Int) -> Bool { activeView(winID)?.canGoBack ?? false }
    func title(_ winID:Int) -> String { activeTab(winID)?.title ?? "" }
    func tabTitle(_ winID:Int,tabID:Int) -> String { tabs[TabKey(win:winID,tab:tabID)]?.title ?? "Tab" }
    func site(_ winID:Int) -> Site? { activeTab(winID)?.site }
    func still(_ winID:Int) -> (CGImage,Int)? {
        guard let t = activeTab(winID), let img = t.still else { return nil }
        return (img,t.count)
    }

    private func activeKey(_ winID:Int) -> TabKey? { surfaces[winID].map { TabKey(win:winID,tab:$0.activeTabID) } }
    private func activeTab(_ winID:Int) -> Tab? { activeKey(winID).flatMap { tabs[$0] } }
    private func activeView(_ winID:Int) -> WKWebView? { activeTab(winID)?.view }

    func toggleDesktop(_ winID:Int) {
        guard let key = activeKey(winID), let old = tabs[key], let surf = surfaces[winID] else { return }
        let nextDesktop = !old.desktop
        let currentURL = old.view?.url ?? old.url
        if let v = old.view {
            v.configuration.userContentController.removeAllScriptMessageHandlers()
            v.stopLoading(); v.removeFromSuperview()
        }
        let nextView = makeView(desktop:nextDesktop,muted:old.muted)
        var updated = old
        updated.desktop = nextDesktop
        updated.view = nextView
        tabs[key] = updated
        surf.applySize(nextDesktop ? Self.desktopSize : Self.mobileSize)
        surf.sheet.addSubview(nextView)
        if let currentURL, let safe = inAppURL(currentURL,desktop:nextDesktop) {
            nextView.load(URLRequest(url:safe))
        } else {
            loadHome(key)
        }
        touchWindow(winID)
    }

    func toggleMute(_ winID:Int) {
        guard let key = activeKey(winID), var tab = tabs[key] else { return }
        tab.muted.toggle()
        tabs[key] = tab
        run(winID,"__cozzy.mute(\(tab.muted ? "true" : "false"))")
    }

    func setFullscreen(_ winID:Int,on:Bool) {
        guard let key = activeKey(winID), var tab = tabs[key] else { return }
        tab.fullscreen = on
        tabs[key] = tab
        run(winID,"__cozzy.fullscreen(\(on ? "true" : "false"))")
    }

    func home(_ winID:Int) { if let key = activeKey(winID) { loadHome(key) } }

    private func loadHome(_ key:TabKey) {
        guard let t = tabs[key], let v = t.view else { return }
        let ytHost = t.desktop ? "www.youtube.com" : "m.youtube.com"
        switch t.site {
        case .youtube:
            let u = URL(string:"https://\(ytHost)/")!
            tabs[key]?.url = u; tabs[key]?.title = "YouTube"
            v.load(URLRequest(url:u))
        case .anime:
            tabs[key]?.url = nil; tabs[key]?.title = "Anime"
            v.loadHTMLString(Self.shelf("Anime",[
                ("Crunchyroll","https://www.crunchyroll.com/"),
                ("Muse India","https://\(ytHost)/results?search_query=muse+india+anime"),
                ("Ani-One Asia","https://\(ytHost)/results?search_query=ani-one+asia+anime"),
                ("Muse Asia","https://\(ytHost)/results?search_query=muse+asia+anime"),
                ("Anime on Netflix","https://www.netflix.com/browse/genre/7424"),
                ("AniList","https://anilist.co/")]),baseURL:nil)
        case .movies:
            tabs[key]?.url = nil; tabs[key]?.title = "Movies"
            v.loadHTMLString(Self.shelf("Movies",[
                ("JioHotstar","https://www.hotstar.com/in"),
                ("Netflix","https://www.netflix.com/"),
                ("Prime Video","https://www.primevideo.com/"),
                ("Free films","https://archive.org/details/feature_films"),
                ("Full movies on YouTube","https://\(ytHost)/results?search_query=full+movie"),
                ("Trailers","https://\(ytHost)/results?search_query=new+movie+trailer")]),baseURL:nil)
        case .browser:
            let u = URL(string:"https://duckduckgo.com/")!
            tabs[key]?.url = u; tabs[key]?.title = "Browser"
            v.load(URLRequest(url:u))
        }
    }

    func back(_ winID:Int) {
        focus(winID)
        guard let v = activeView(winID) else { return }
        if v.canGoBack { v.goBack() } else { home(winID) }
    }
    func go(_ winID:Int,_ typed:String) {
        focus(winID)
        guard let key = activeKey(winID), let t = tabs[key], let v = t.view,
              let u = destination(typed,youtube:t.site == .youtube,desktop:t.desktop) else { return }
        tabs[key]?.url = u
        v.load(URLRequest(url:u))
    }

    private func run(_ winID:Int,_ js:String) { activeView(winID)?.evaluateJavaScript("window.__cozzy&&"+js) { _,_ in } }
    func click(_ winID:Int,_ p:V2) {
        focus(winID)
        guard let surf = surfaces[winID] else { return }
        run(winID,"__cozzy.tap(\(Float(surf.boundsSize.width)*p.x),\(Float(surf.boundsSize.height)*p.y))")
    }
    func dragDown(_ winID:Int,_ p:V2) {
        focus(winID)
        guard let surf = surfaces[winID] else { return }
        run(winID,"__cozzy.dragDown(\(Float(surf.boundsSize.width)*p.x),\(Float(surf.boundsSize.height)*p.y))")
    }
    func dragMove(_ winID:Int,_ p:V2) {
        guard let surf = surfaces[winID] else { return }
        run(winID,"__cozzy.dragMove(\(Float(surf.boundsSize.width)*p.x),\(Float(surf.boundsSize.height)*p.y))")
    }
    func dragUp(_ winID:Int,_ p:V2) {
        guard let surf = surfaces[winID] else { return }
        run(winID,"__cozzy.dragUp(\(Float(surf.boundsSize.width)*p.x),\(Float(surf.boundsSize.height)*p.y))")
    }
    func panDrag(_ winID:Int,_ dx:Float,_ dy:Float) {
        guard surfaces[winID] != nil else { return }
        run(winID,"__cozzy.panDrag(\(dx),\(dy))")
    }
    func panReset(_ winID:Int) {
        guard surfaces[winID] != nil else { return }
        run(winID,"__cozzy.panReset()")
    }
    func seek(_ winID:Int,by delta:Double) {
        guard surfaces[winID] != nil, delta.isFinite else { return }
        run(winID,"__cozzy.seek(\(delta))")
    }
    func vrStatus(_ winID:Int,completion:@escaping @MainActor ((is360:Bool,width:Int,height:Int,playing:Bool))->Void) {
        guard let view = activeView(winID) else { completion((false,0,0,false)); return }
        view.evaluateJavaScript("window.__cozzy&&window.__cozzy.vrStatus()") { val, _ in
            guard let json = val as? String,
                  let data = json.data(using:.utf8),
                  let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {
                completion((false,0,0,false)); return
            }
            completion((
                obj["is360"] as? Bool ?? false,
                obj["width"] as? Int ?? 0,
                obj["height"] as? Int ?? 0,
                obj["playing"] as? Bool ?? false
            ))
        }
    }
    func extractDirectMedia(_ winID:Int,completion:@escaping @MainActor ((url:URL,time:Double,paused:Bool)?)->Void) {
        guard let view = activeView(winID) else { completion(nil); return }
        view.evaluateJavaScript("window.__cozzy&&window.__cozzy.mediaSource()") { val, _ in
            guard let json = val as? String,
                  let data = json.data(using:.utf8),
                  let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
                  let src = obj["src"] as? String,
                  let url = URL(string:src) else {
                completion(nil); return
            }
            let t = obj["time"] as? Double ?? 0
            let paused = obj["paused"] as? Bool ?? false
            completion((url,t,paused))
        }
    }
    func pauseMedia(_ winID:Int) {
        activeView(winID)?.pauseAllMediaPlayback(completionHandler:nil)
    }
    func scroll(_ winID:Int,_ p:V2,_ d:V2) {
        guard let surf = surfaces[winID] else { return }
        let k = activeKey(winID).flatMap { tabs[$0] }?.view != nil
        if !k { focus(winID) }
        run(winID,"__cozzy.scroll(\(Float(surf.boundsSize.width)*p.x),\(Float(surf.boundsSize.height)*p.y),\(-d.x*Float(surf.boundsSize.width)*1.6),\(d.y*Float(surf.boundsSize.height)*1.6))")
    }
    func play(_ winID:Int) {
        focus(winID)
        run(winID,"__cozzy.play()")
    }
    func fill(_ winID:Int,_ text:String) {
        focus(winID)
        guard let d = try? JSONSerialization.data(withJSONObject:[text]), let s = String(data:d,encoding:.utf8) else { return }
        run(winID,"__cozzy.fill(\(s)[0])")
    }

    /// Synchronizes stereo PairView stack order (far -> near) and aligns each live window cleanly behind Metal glass cutouts.
    func placeAll(_ placements:[(winID:Int,quad:(left:[CGPoint],right:[CGPoint])?)],in bounds:CGRect) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if base.frame != bounds { base.frame = bounds }
        for (winID,_) in placements {
            if let surf = surfaces[winID] { base.bringSubviewToFront(surf.pair) }
        }
        let placedSet = Set(placements.map(\.winID))
        for (winID,surf) in surfaces where !placedSet.contains(winID) {
            surf.sheet.isHidden = true
        }
        for (winID,quad) in placements {
            guard let surf = surfaces[winID] else { continue }
            if surf.pair.frame != bounds {
                surf.pair.frame = bounds
                surf.clip.frame = CGRect(x:0,y:0,width:bounds.width/2,height:bounds.height)
            }
            guard surf.live, let quad else { surf.sheet.isHidden = true; continue }
            let sz = surf.boundsSize
            let from = Self.points.map { V2(Float(Self.edge+sz.width*CGFloat($0.x)),Float(Self.edge+sz.height*CGFloat($0.y))) }
            guard let h = homography(from,quad.left.map { V2(Float($0.x),Float($0.y)) }) else { surf.sheet.isHidden = true; continue }
            var t = CATransform3DIdentity
            t.m11 = h[0]; t.m21 = h[1]; t.m41 = h[2]; t.m12 = h[3]; t.m22 = h[4]; t.m42 = h[5]; t.m14 = h[6]; t.m24 = h[7]
            surf.sheet.layer.transform = t
            let n = CGFloat(quad.left.count)
            let dx = zip(quad.left,quad.right).map { $1.x-$0.x }.reduce(0,+)/n
            let dy = zip(quad.left,quad.right).map { $1.y-$0.y }.reduce(0,+)/n
            (surf.pair.layer as? CAReplicatorLayer)?.instanceTransform = CATransform3DMakeTranslation(dx,dy,0)
            surf.sheet.isHidden = false
        }
    }

    static let points:[V2] = [V2(0,0),V2(0.5,0),V2(1,0),V2(1,0.5),V2(1,1),V2(0.5,1),V2(0,1),V2(0,0.5)]

    // Navigation & In-App Policy.
    private func key(of v:WKWebView) -> TabKey? { tabs.first { $0.value.view === v }?.key }
    private func setTitle(_ v:WKWebView,_ t:String) { if let k = key(of:v) { tabs[k]?.title = t } }

    private static func isBlankWhite(_ image:CGImage) -> Bool {
        let w = 8, h = 6
        var px = [UInt8](repeating:0,count:w*h*4)
        guard let ctx = CGContext(data:&px,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        var sum = 0.0, sq = 0.0
        for i in stride(from:0,to:px.count,by:4) {
            let l = (0.299*Double(px[i])+0.587*Double(px[i+1])+0.114*Double(px[i+2]))/255
            sum += l; sq += l*l
        }
        let n = Double(w*h), mean = sum/n, variance = max(0,sq/n-mean*mean)
        return mean > 0.96 && variance < 0.002
    }

    func webView(_ v:WKWebView,didStartProvisionalNavigation n:WKNavigation!) {
        if let k = key(of:v) { tabs[k]?.loaded = false; tabs[k]?.title = "Loading" }
    }
    func webView(_ v:WKWebView,didFinish n:WKNavigation!) {
        if let k = key(of:v) {
            tabs[k]?.loaded = true
            if let u = v.url { tabs[k]?.url = u }
            if tabs[k]?.muted == true { v.evaluateJavaScript("window.__cozzy&&__cozzy.mute(true)") { _,_ in } }
            if tabs[k]?.fullscreen == true { v.evaluateJavaScript("window.__cozzy&&__cozzy.fullscreen(true)") { _,_ in } }
            v.evaluateJavaScript("if(window.__cozzy){__cozzy.setAdBlock(\(adBlockEnabled ? "true" : "false"));__cozzy.preferQuality();}") { _,_ in }
        }
        let name = v.url?.host?.replacingOccurrences(of:"www.",with:"").replacingOccurrences(of:"m.youtube",with:"youtube")
        let cleanTitle = (v.title?.trimmingCharacters(in:.whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : String($0.prefix(24)) }
        setTitle(v,name ?? cleanTitle ?? key(of:v).flatMap { tabs[$0]?.site.rawValue.capitalized } ?? "")
    }
    func webView(_ v:WKWebView,didFailProvisionalNavigation n:WKNavigation!,withError e:Error) {
        guard (e as NSError).code != NSURLErrorCancelled else { return }
        setTitle(v,"Could not open")
        Report.shared.note("page did not open, code \((e as NSError).code)")
    }
    func webViewWebContentProcessDidTerminate(_ v:WKWebView) {
        Report.shared.note("a page was reset by iOS to save memory")
        setTitle(v,"Reloading...")
        v.reload()
    }
    func webView(_ v:WKWebView,decidePolicyFor a:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        let isDesktop = key(of:v).flatMap { tabs[$0]?.desktop } ?? true
        guard let url = a.request.url else { decisionHandler(.cancel); return }
        if adBlockEnabled, let host = url.host?.lowercased(),
           Self.blockedNavHosts.contains(where:{ host == $0 || host.hasSuffix("."+$0) }) {
            decisionHandler(.cancel); return
        }
        guard let safe = inAppURL(url,desktop:isDesktop) else { decisionHandler(.cancel); return }
        if safe != url && a.targetFrame?.isMainFrame != false {
            v.load(URLRequest(url:safe))
            decisionHandler(.cancel)
            return
        }
        // Raw +2 (_WKNavigationActionPolicyAllowWithoutTryingAppLink) keeps Universal Links inside Cozzy AR instead of launching external YouTube/streaming apps.
        let stayInApp = WKNavigationActionPolicy(rawValue:WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
        decisionHandler(stayInApp)
    }
    func webView(_ v:WKWebView,createWebViewWith c:WKWebViewConfiguration,for a:WKNavigationAction,windowFeatures f:WKWindowFeatures) -> WKWebView? {
        let isDesktop = key(of:v).flatMap { tabs[$0]?.desktop } ?? true
        if let rawURL = a.request.url, let safe = inAppURL(rawURL,desktop:isDesktop) {
            v.load(URLRequest(url:safe))
        }
        return nil
    }

    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var to:Web?
        init(_ w:Web) { to = w }
        func userContentController(_ c:WKUserContentController,didReceive m:WKScriptMessage) { to?.userContentController(c,didReceive:m) }
    }
    func userContentController(_ c:WKUserContentController,didReceive m:WKScriptMessage) {
        guard let body = m.body as? String, let v = m.webView, let k = key(of:v) else { return }
        if body == "keys" { wantsKeys?(k.win) }
        else if body == "fullscreen" { wantsFullscreen?(k.win) }
    }

    private static func shelf(_ name:String,_ links:[(String,String)]) -> String {
        "<!doctype html><meta name=viewport content='width=device-width,initial-scale=1'><style>*{box-sizing:border-box}body{margin:0;padding:34px;background:radial-gradient(circle at 20% 0%,#23293a 0%,#12141a 70%);color:#fff;font:600 24px -apple-system}h1{font-size:40px;letter-spacing:-0.02em;margin:4px 8px 24px;color:#f5f7ff}div{display:grid;grid-template-columns:1fr 1fr;gap:20px}a{display:flex;align-items:center;justify-content:center;text-align:center;min-height:140px;padding:18px;border-radius:26px;background:linear-gradient(180deg,rgba(255,255,255,0.13),rgba(255,255,255,0.06));border:1px solid rgba(255,255,255,0.16);color:#fff;text-decoration:none}</style><h1>\(name)</h1><div>" + links.map { "<a href='\($0.1.replacingOccurrences(of:"&",with:"&amp;"))'>\($0.0)</a>" }.joined()+"</div>"
    }

    /// Translates reticle clicks, scrolls, text fill, mute, and external-app link neutralization inside web pages.
    private static let script = """
    (() => {
      if (window.__cozzy) return;
      const find = (x,y) => { let e = document.elementFromPoint(x,y);
        while (e && e.shadowRoot) { const i = e.shadowRoot.elementFromPoint(x,y); if (!i || i === e) break; e = i; } return e; };
      const into = (e,m,x,y) => {
        if (!e || !e.contentWindow || typeof e.contentWindow.postMessage !== 'function') return;
        try {
          const r = e.getBoundingClientRect ? e.getBoundingClientRect() : {left:0,top:0};
          m.__cozzy = 1; m.x = x-r.left; m.y = y-r.top;
          e.contentWindow.postMessage(m,'*');
        } catch (_) {}
      };
      const edits = e => e && (e.isContentEditable || e.tagName === 'TEXTAREA' ||
        (e.tagName === 'INPUT' && !/^(button|submit|checkbox|radio|range|file|color|image|reset)$/.test(e.type)));
      const keys = () => { try { webkit.messageHandlers.cozzy.postMessage('keys'); } catch (_) {} };
      const postFS = () => { try { webkit.messageHandlers.cozzy.postMessage('fullscreen'); } catch (_) {} };
      const bestInteractive = e => (e && e.closest && e.closest('a[href],button,[role="button"],[role="link"],[role="tab"],[role="menuitem"],input,textarea,select,summary,label')) || e;
      const isFSButton = e => {
        if (!e || !e.matches) return false;
        if (e.matches('.ytp-fullscreen-button')) return true;
        const lbl = ((e.getAttribute && (e.getAttribute('aria-label') || e.getAttribute('title'))) || '').toLowerCase();
        return lbl.includes('full screen') || lbl.includes('fullscreen');
      };
      let dragTarget = null, panState = null;
      const panBox = () => {
        const selectors = ['.ytp-webgl-canvas','.html5-video-player canvas','canvas','.html5-video-container','#movie_player','.html5-video-player','video'];
        let picked = null, bestArea = 0;
        for (const sel of selectors) {
          let list = [];
          if (document.querySelectorAll) list = [...document.querySelectorAll(sel)];
          else if (document.querySelector) { const one = document.querySelector(sel); if (one) list = [one]; }
          let localBest = null, localArea = 0;
          for (const el of list) {
            const r = el && el.getBoundingClientRect ? el.getBoundingClientRect() : {left:0,top:0,width:0,height:0};
            const area = (r.width || 0) * (r.height || 0);
            if ((r.width || 0) >= 100 && (r.height || 0) >= 100 && area > localArea) {
              localBest = el; localArea = area;
            }
          }
          if (localBest) { picked = localBest; bestArea = localArea; break; }
        }
        const el = picked || (document.querySelector && (document.querySelector('#movie_player') || document.querySelector('.html5-video-player'))) || document.body;
        const r = (el && el.getBoundingClientRect) ? el.getBoundingClientRect() : { left:0, top:0, width:1280, height:720 };
        return { el, r };
      };
      const focused = () => { let e = document.activeElement; while (e && e.shadowRoot && e.shadowRoot.activeElement) e = e.shadowRoot.activeElement; return e; };
      const frames = m => { for (const f of document.querySelectorAll('iframe')) into(f,Object.assign({},m),0,0); };
      const fillFrames = t => {
        for (const f of document.querySelectorAll('iframe')) {
          try {
            if (f.src && new URL(f.src,location.origin).origin === location.origin)
              f.contentWindow.postMessage({__cozzy:1,act:'fill',t},location.origin);
          } catch (_) {}
        }
      };
      const resolveExternal = href => {
        if (!href) return null;
        if (href.startsWith('intent://')) {
          const raw = href.slice(9).split('#')[0];
          return raw ? ('https://' + raw) : null;
        }
        if (href.startsWith('youtube://')) return 'https://www.youtube.com/' + href.slice(10);
        if (href.startsWith('vnd.youtube://')) return 'https://www.youtube.com/' + href.slice(14);
        return null;
      };
      let adOn = false, adTimer = null, adWasMuted = false, adWasRate = 1, adActive = false;
      const adCSS = 'ytd-ad-slot-renderer,ytd-banner-promo-renderer,ytd-promoted-sparkles-web-renderer,ytd-display-ad-renderer,ytd-companion-slot-renderer,.ytp-ad-overlay-container,.ytp-ad-image-overlay,#player-ads,ins.adsbygoogle,.adsbygoogle,[id^="div-gpt-ad"]{display:none!important}';
      const api = {
        setAdBlock(on) {
          adOn = !!on;
          const old = document.getElementById('__cozzy_adblock_style');
          if (!adOn) {
            if (old) old.remove();
            if (adTimer && typeof clearInterval === 'function') { clearInterval(adTimer); adTimer = null; }
            return;
          }
          if (!old && document.createElement) {
            const st = document.createElement('style');
            st.id = '__cozzy_adblock_style';
            st.textContent = adCSS;
            const root = document.head || document.documentElement;
            if (root && root.appendChild) root.appendChild(st);
          }
          if (!adTimer && typeof setInterval === 'function') {
            adTimer = setInterval(() => { if (adOn) api.adSweep(); }, 450);
          }
        },
        adSweep() {
          if (!adOn || !document.querySelector) return;
          const player = document.querySelector('#movie_player');
          if (!player) return;
          const skip = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern');
          if (skip && skip.click) { try { skip.click(); } catch (_) {} }
          const showing = !!(player.classList && player.classList.contains('ad-showing'));
          const v = document.querySelector('video');
          if (showing && v) {
            if (!adActive) {
              adActive = true;
              adWasMuted = !!v.muted;
              adWasRate = Number(v.playbackRate || 1) || 1;
            }
            v.muted = true;
            if (Number(v.playbackRate || 1) < 16) v.playbackRate = 16;
            if (isFinite(v.duration) && v.duration > 0.5 && v.currentTime < v.duration - 0.25) {
              try { v.currentTime = Math.max(v.currentTime, v.duration - 0.1); } catch (_) {}
            }
          } else if (adActive && v) {
            adActive = false;
            v.muted = adWasMuted;
            v.playbackRate = adWasRate || 1;
          }
        },
        preferQuality() {
          if (!document.querySelector) return;
          const player = document.querySelector('#movie_player');
          if (!player || typeof player.setPlaybackQualityRange !== 'function') return;
          const is360 = !!document.querySelector('.ytp-webgl-canvas');
          try {
            player.setPlaybackQualityRange(is360 ? 'hd1440' : 'hd1080', 'highres');
          } catch (_) {}
        },
        tap(x,y) {
          const raw = find(x,y); if (!raw) return;
          if (raw.tagName === 'IFRAME') { into(raw,{act:'tap'},x,y); return; }
          const e = bestInteractive(raw);
          if (isFSButton(e)) { postFS(); return; }
          const anchor = e.tagName === 'A' ? e : (e.closest && e.closest('a[href]'));
          if (anchor) {
            if (anchor.target === '_blank') anchor.target = '_self';
            const inApp = resolveExternal(anchor.href);
            if (inApp) { location.assign(inApp); return; }
          }
          const o = {bubbles:true,cancelable:true,composed:true,view:window,clientX:x,clientY:y,button:0};
          const p = Object.assign({pointerId:1,pointerType:'touch',isPrimary:true},o);
          e.dispatchEvent(new PointerEvent('pointerdown',p)); e.dispatchEvent(new MouseEvent('mousedown',o));
          const box = edits(e) ? e : (e.closest && e.closest('input,textarea,[contenteditable=true]'));
          if (edits(box)) box.focus();
          e.dispatchEvent(new PointerEvent('pointerup',p)); e.dispatchEvent(new MouseEvent('mouseup',o));
          e.dispatchEvent(new MouseEvent('click',o));
          setTimeout(() => { if (edits(focused()) && (edits(box) || focused() !== document.body)) keys(); },120);
        },
        dragDown(x,y) {
          const raw = find(x,y); if (!raw) return;
          if (raw.tagName === 'IFRAME') { into(raw,{act:'dragDown'},x,y); return; }
          dragTarget = bestInteractive(raw);
          const o = {bubbles:true,cancelable:true,composed:true,view:window,clientX:x,clientY:y,button:0,buttons:1};
          const p = Object.assign({pointerId:1,pointerType:'mouse',isPrimary:true},o);
          dragTarget.dispatchEvent(new PointerEvent('pointerdown',p));
          dragTarget.dispatchEvent(new MouseEvent('mousedown',o));
        },
        dragMove(x,y) {
          const t = dragTarget || find(x,y); if (!t) return;
          const o = {bubbles:true,cancelable:true,composed:true,view:window,clientX:x,clientY:y,button:0,buttons:1};
          const p = Object.assign({pointerId:1,pointerType:'mouse',isPrimary:true},o);
          t.dispatchEvent(new PointerEvent('pointermove',p));
          t.dispatchEvent(new MouseEvent('mousemove',o));
        },
        dragUp(x,y) {
          const t = dragTarget || find(x,y); dragTarget = null; if (!t) return;
          const o = {bubbles:true,cancelable:true,composed:true,view:window,clientX:x,clientY:y,button:0,buttons:0};
          const p = Object.assign({pointerId:1,pointerType:'mouse',isPrimary:true},o);
          t.dispatchEvent(new PointerEvent('pointerup',p));
          t.dispatchEvent(new MouseEvent('mouseup',o));
        },
        panDrag(dx,dy) {
          const { el, r } = panBox(); if (!el) return;
          const cx = r.left + r.width * 0.5, cy = r.top + r.height * 0.5;
          const send = (type, x, y, btns, mx, my) => {
            const o = {bubbles:true,cancelable:true,composed:true,view:window,clientX:x,clientY:y,button:0,buttons:btns,which:btns?1:0,movementX:mx,movementY:my};
            const pe = type.replace('mouse','pointer');
            el.dispatchEvent(new PointerEvent(pe,Object.assign({pointerId:1,pointerType:'mouse',isPrimary:true},o)));
            el.dispatchEvent(new MouseEvent(type,o));
          };
          if (!panState || panState.el !== el) {
            panState = { el, x: cx, y: cy };
            send('mousedown', cx, cy, 1, 0, 0);
          }
          let nx = panState.x + dx, ny = panState.y + dy;
          if (nx < r.left + 24 || nx > r.left + r.width - 24 || ny < r.top + 24 || ny > r.top + r.height - 24) {
            send('mouseup', panState.x, panState.y, 0, 0, 0);
            panState.x = cx; panState.y = cy;
            send('mousedown', cx, cy, 1, 0, 0);
            nx = cx + dx; ny = cy + dy;
          }
          panState.x = nx; panState.y = ny;
          send('mousemove', nx, ny, 1, dx, dy);
        },
        panReset() {
          if (!panState) return;
          const { el, x, y } = panState; panState = null;
          const o = {bubbles:true,cancelable:true,composed:true,view:window,clientX:x,clientY:y,button:0,buttons:0,which:0};
          el.dispatchEvent(new PointerEvent('pointerup',Object.assign({pointerId:1,pointerType:'mouse',isPrimary:true},o)));
          el.dispatchEvent(new MouseEvent('mouseup',o));
        },
        mediaSource() {
          const all = [];
          if (document.querySelectorAll) {
            for (const v of document.querySelectorAll('video')) all.push(v);
          }
          if (!all.length && document.querySelector) {
            const single = document.querySelector('video');
            if (single) all.push(single);
          }
          const score = v => {
            const area = (v.clientWidth || 0) * (v.clientHeight || 0);
            return (v.paused ? 0 : 1e12) + area;
          };
          all.sort((a,b) => score(b) - score(a));
          for (const v of all) {
            const sEl = v.querySelector && v.querySelector('source');
            const src = String(v.currentSrc || v.src || (sEl && sEl.src) || '');
            const lower = src.toLowerCase();
            if (!src || lower.startsWith('blob:')) continue;
            if (lower.startsWith('https://') || lower.startsWith('http://') || lower.startsWith('file:')) {
              return JSON.stringify({ src, time: Number(v.currentTime || 0), paused: !!v.paused });
            }
          }
          if (document.querySelectorAll) {
            for (const f of document.querySelectorAll('iframe')) {
              try {
                if (f.src && new URL(f.src,location.origin).origin === location.origin && f.contentWindow && f.contentWindow.__cozzy && f.contentWindow.__cozzy.mediaSource) {
                  const nested = f.contentWindow.__cozzy.mediaSource();
                  if (nested) return nested;
                }
              } catch (_) {}
            }
          }
          return null;
        },
        vrStatus() {
          let gl = null;
          if (document.querySelectorAll) {
            const cands = [...document.querySelectorAll('.ytp-webgl-canvas')];
            gl = cands.find(el => {
              const r = el.getBoundingClientRect ? el.getBoundingClientRect() : {width:0,height:0};
              return (r.width || 0) >= 100 && (r.height || 0) >= 100;
            }) || null;
          } else if (document.querySelector) {
            gl = document.querySelector('.ytp-webgl-canvas');
          }
          const vids = document.querySelectorAll ? [...document.querySelectorAll('video')] : [];
          if (!vids.length && document.querySelector) { const one = document.querySelector('video'); if (one) vids.push(one); }
          const active = vids.find(v => !v.paused && !v.ended) || vids[0] || null;
          const r = gl && gl.getBoundingClientRect ? gl.getBoundingClientRect() : (active ? {width:active.clientWidth||0,height:active.clientHeight||0} : {width:0,height:0});
          return JSON.stringify({
            is360: !!gl,
            width: Math.round(r.width || 0),
            height: Math.round(r.height || 0),
            playing: !!(active && !active.paused)
          });
        },
        seek(dt) {
          const delta = Number(dt || 0);
          if (!isFinite(delta) || delta === 0) return;
          const all = document.querySelectorAll ? [...document.querySelectorAll('video')] : [];
          if (!all.length && document.querySelector) { const one = document.querySelector('video'); if (one) all.push(one); }
          const active = all.find(a => !a.paused && !a.ended) || all.sort((a,b) => (b.clientWidth||0)*(b.clientHeight||0) - (a.clientWidth||0)*(a.clientHeight||0))[0];
          if (active) {
            const cur = Number(active.currentTime || 0);
            const dur = Number(active.duration || 0);
            const next = Math.max(0, (isFinite(cur) ? cur : 0) + delta);
            active.currentTime = (isFinite(dur) && dur > 0) ? Math.min(dur, next) : next;
            return;
          }
          frames({act:'seek',dt:delta});
        },
        fullscreen(on) {
          const old = document.getElementById('__cozzy_fs_style');
          if (!on) {
            if (old) old.remove();
            if (document.querySelectorAll) {
              for (const node of document.querySelectorAll('.__cozzy_fs_target')) {
                if (node.classList && node.classList.remove) node.classList.remove('__cozzy_fs_target');
              }
            }
            frames({act:'fullscreen',on:false});
            return;
          }
          const hasYT = !!(document.querySelector && (document.querySelector('#movie_player') || document.querySelector('.html5-video-player')));
          if (!hasYT && document.querySelectorAll) {
            const vids = [...document.querySelectorAll('video')].sort((a,b) => (b.clientWidth||0)*(b.clientHeight||0) - (a.clientWidth||0)*(a.clientHeight||0));
            const main = vids[0];
            if (main) {
              const wrap = (main.closest && main.closest('.vp-player-layout,.video-js,.plyr,.jwplayer,[data-player],.player,.html5-video-player'))
                || (main.parentElement && main.parentElement !== document.body && main.parentElement !== document.documentElement && main.parentElement.children && main.parentElement.children.length > 1 ? main.parentElement : main);
              if (wrap && wrap.classList && wrap.classList.add) wrap.classList.add('__cozzy_fs_target');
            }
          }
          if (!old) {
            const st = document.createElement('style');
            st.id = '__cozzy_fs_style';
            st.textContent = '#masthead-container,#secondary,#below,ytd-comments,#related,ytd-watch-next-secondary-results-renderer{display:none!important}body,html{overflow:hidden!important;background:#000!important}#movie_player,.html5-video-player,.__cozzy_fs_target{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;z-index:2147483647!important;background:#000!important;touch-action:none!important;user-select:none!important;-webkit-user-select:none!important}#movie_player .ytp-webgl-canvas,.html5-video-player .ytp-webgl-canvas{width:100%!important;height:100%!important;touch-action:none!important}.__cozzy_fs_target video,video.__cozzy_fs_target{width:100%!important;height:100%!important;object-fit:contain!important}';
            (document.head || document.documentElement).appendChild(st);
          }
          frames({act:'fullscreen',on:true});
        },
        scroll(x,y,dx,dy) {
          let e = find(x,y);
          if (e && e.tagName === 'IFRAME') { into(e,{act:'scroll',dx,dy},x,y); return; }
          while (e && e !== document.body && e !== document.documentElement) {
            const s = getComputedStyle(e);
            if (/(auto|scroll)/.test(s.overflowY) && e.scrollHeight > e.clientHeight+4) {
              const was = e.scrollTop; e.scrollTop += dy; if (e.scrollTop !== was) return; }
            if (Math.abs(dx) > Math.abs(dy) && /(auto|scroll)/.test(s.overflowX) && e.scrollWidth > e.clientWidth+4) { e.scrollLeft += dx; return; }
            e = e.parentElement;
          }
          window.scrollBy(0,dy);
        },
        play() {
          const v = [...document.querySelectorAll('video')];
          const now = v.find(a => !a.paused && !a.ended);
          if (now) { now.pause(); return; }
          v.sort((a,b) => b.clientWidth*b.clientHeight-a.clientWidth*a.clientHeight);
          if (v[0]) { v[0].playsInline = true; const p = v[0].play(); if (p) p.catch(() => {}); return; }
          frames({act:'play'});
        },
        mute(m) {
          for (const v of document.querySelectorAll('video,audio')) v.muted = !!m;
          frames({act:'mute',m:!!m});
        },
        fill(t) {
          const e = focused();
          if (!edits(e)) { fillFrames(t); return; }
          if (e.isContentEditable) { document.execCommand('selectAll'); document.execCommand('insertText',false,t); }
          else {
            const kind = e.tagName === 'TEXTAREA' ? HTMLTextAreaElement : HTMLInputElement;
            Object.getOwnPropertyDescriptor(kind.prototype,'value').set.call(e,t);
            e.dispatchEvent(new Event('input',{bubbles:true})); e.dispatchEvent(new Event('change',{bubbles:true}));
          }
          const k = {key:'Enter',code:'Enter',keyCode:13,which:13,bubbles:true,cancelable:true};
          const go = e.dispatchEvent(new KeyboardEvent('keydown',k)); e.dispatchEvent(new KeyboardEvent('keyup',k));
          const f = e.form, secret = f && f.querySelector('input[type=password]');
          if (go && f && !secret && f.requestSubmit) f.requestSubmit();
          e.blur();
        }
      };
      Object.defineProperty(window,'__cozzy',{value:api});
      addEventListener('message',e => { const m = e.data;
        if (!m || m.__cozzy !== 1 || e.source !== window.parent || window === window.top) return;
        e.stopImmediatePropagation();
        if (m.act === 'tap') api.tap(m.x,m.y); if (m.act === 'scroll') api.scroll(m.x,m.y,m.dx,m.dy);
        if (m.act === 'dragDown') api.dragDown(m.x,m.y); if (m.act === 'dragMove') api.dragMove(m.x,m.y); if (m.act === 'dragUp') api.dragUp(m.x,m.y);
        if (m.act === 'play') api.play(); if (m.act === 'mute') api.mute(m.m); if (m.act === 'fill') api.fill(m.t);
        if (m.act === 'fullscreen') api.fullscreen(m.on); if (m.act === 'seek') api.seek(m.dt); },true);
    })();
    """
}
