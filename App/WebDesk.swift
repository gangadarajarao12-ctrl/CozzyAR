import UIKit
import WebKit
import MetalKit

// Use a single live site per tab. Replicating its layer keeps page state in
// sync and avoids capturing page snapshots or copying decoded video frames.
private final class WebPair:UIView {
    override class var layerClass:AnyClass { CAReplicatorLayer.self }
}

final class WebDesk:NSObject, WKNavigationDelegate {
    private let base = UIView()
    private let pair = WebPair()
    private let panel = UIView()
    private let cursor = UIView()
    private let trace = CAShapeLayer()
    private var scrollStart:CGFloat = 0
    private var scrollDelta:CGFloat = 0
    private var scrolling = false
    private var scrollVersion = 0
    private(set) var phone = false
    private var phoneButton = UIButton(type:.custom)
    func contains(_ view:UIView?) -> Bool { view?.isDescendant(of:panel) == true }
    func cancelGesture() {
        scrollDelta = 0
        scrolling = false
        scrollVersion += 1
        down = nil
        swiping = false
        if let hover { style(hover,false) }
        hover = nil
    }
    private func swapDisplay() {
        cancelGesture()
        phone.toggle()
        studio?.ui.pendingPinch = false
        (pair.layer as? CAReplicatorLayer)?.instanceCount = phone ? 1 : 2
        panel.center = phone ? CGPoint(x:base.bounds.midX,y:base.bounds.midY) : CGPoint(x:layout.primary.midX,y:layout.primary.midY)
        phoneButton.setTitle(phone ? "VR" : "Phone",for:.normal)
        cursor.isHidden = phone
        trace.path = nil
        UIView.performWithoutAnimation { resize() }
        message(phone ? "Touch mode  ·  VR to return" : "Check both views before use")
    }
    private func showHand(_ studio:Studio) {
        let hand = studio.tracking.primary
        guard studio.handOn, studio.ui.bones, hand.alpha > 0 else { trace.path = nil; return }
        func at(_ p:Point2) -> CGPoint { CGPoint(x:219+CGFloat(p.x)*505,y:153-CGFloat(p.y)*540) }
        let path = UIBezierPath()
        for digit in 0..<5 {
            var prev = hand.rendered[0]
            for j in 1...4 {
                let joint = hand.rendered[digit*4+j]
                if let a = prev,let b = joint { path.move(to:at(a)); path.addLine(to:at(b)) }
                prev = joint
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trace.path = path.cgPath
        trace.opacity = hand.alpha * (studio.tracking.pinched ? 0.86 : 0.48)
        CATransaction.commit()
    }
    private let keyboard = UIView()
    private let prompt = UILabel()
    private let address = UILabel()
    private var buttons = [UIButton]()
    private var letters = [UIButton]()
    private var tabs = [WKWebView]()
    private var tab = 0
    private var page:WKWebView { tabs[tab] }
    private var typed = "", digits = false
    private var hover:UIButton?
    private var point = CGPoint.zero, down:CGPoint?
    private var swiping = false
    private var lastPress = -10.0, toastUntil = -10.0
    private let start:Menu
    private let size = CGSize(width:438,height:306)
    private weak var studio:Studio?
    private var scale:CGFloat = 1
    private var layout:PreviewGeometry
    private var home:URL {
        URL(string:start == .youtube ? "https://m.youtube.com/" : (start == .anime ? "https://www.crunchyroll.com/" : "https://duckduckgo.com/"))!
    }

    init?(studio:Studio,view:MTKView,entry:Menu) {
        guard let frame = PreviewGeometry(view.bounds.size,viewer:studio.lens.viewer) else { return nil }
        self.studio = studio
        layout = frame
        start = entry
        super.init()
        base.frame = view.bounds
        base.backgroundColor = .black
        view.addSubview(base)
        pair.frame = base.bounds
        base.addSubview(pair)
        panel.bounds = CGRect(origin:.zero,size:size)
        panel.center = CGPoint(x:layout.primary.midX,y:layout.primary.midY)
        panel.backgroundColor = UIColor(red:0.05,green:0.10,blue:0.16,alpha:1)
        panel.layer.cornerRadius = 13
        panel.clipsToBounds = true
        pair.addSubview(panel)
        if let layer = pair.layer as? CAReplicatorLayer {
            layer.instanceCount = 2
            layer.instanceDelay = 0
            layer.instanceTransform = CATransform3DMakeTranslation(layout.offset.x,layout.offset.y,0)
        }
        UIView.performWithoutAnimation { resize() }
        for (i,name) in ["Apps","Back","Home","Find","Tab","−","+","Play"].enumerated() {
            let b = button(name,CGRect(x:5+CGFloat(i)*53.6,y:4,width:51,height:33))
            buttons.append(b)
            panel.addSubview(b)
        }
        address.frame = CGRect(x:11,y:269,width:240,height:35)
        address.font = .systemFont(ofSize:14,weight:.semibold)
        address.textColor = .systemMint
        panel.addSubview(address)
        for i in 0...1 {
            let b = button(i==0 ? "↑" : "↓",CGRect(x:321+i*57,y:270,width:54,height:32))
            buttons.append(b)
            panel.addSubview(b)
        }
        phoneButton = button("Phone",CGRect(x:254,y:270,width:63,height:32))
        buttons.append(phoneButton)
        panel.addSubview(phoneButton)
        keyboard.frame = CGRect(x:0,y:40,width:438,height:226)
        keyboard.backgroundColor = panel.backgroundColor
        prompt.frame = CGRect(x:10,y:1,width:415,height:39)
        prompt.font = .systemFont(ofSize:16,weight:.medium)
        prompt.textColor = .white
        prompt.lineBreakMode = .byTruncatingHead
        keyboard.addSubview(prompt)
        keyboard.isHidden = true
        panel.addSubview(keyboard)
        cursor.bounds = CGRect(x:0,y:0,width:19,height:19)
        cursor.layer.borderWidth = 2.5
        cursor.layer.cornerRadius = 9.5
        cursor.layer.borderColor = UIColor.white.cgColor
        cursor.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.65)
        cursor.layer.shadowOpacity = 0.95
        cursor.layer.shadowRadius = 2
        cursor.isUserInteractionEnabled = false
        trace.frame = panel.bounds
        trace.strokeColor = UIColor.systemMint.cgColor
        trace.lineWidth = 2
        trace.lineCap = .round
        trace.fillColor = nil
        panel.layer.addSublayer(trace)
        panel.addSubview(cursor)
        switchTab(0)
    }
    private func resize() {
        let area = phone ? base.bounds.insetBy(dx:14,dy:10) : layout.primary
        let fit = min(area.width/size.width,area.height/size.height)
        UIView.animate(withDuration:0.16,delay:0,options:[.beginFromCurrentState,.allowUserInteraction]) {
            self.panel.transform = CGAffineTransform(scaleX:fit*self.scale,y:fit*self.scale)
        }
    }
    private func button(_ name:String,_ rect:CGRect) -> UIButton {
        let b = UIButton(type:.custom)
        b.frame = rect
        b.layer.cornerRadius = 8
        b.setTitle(name,for:.normal)
        b.titleLabel?.font = .systemFont(ofSize:15,weight:.bold)
        style(b,false)
        b.addTarget(self,action:#selector(tapped(_:)),for:.touchUpInside)
        return b
    }
    private func style(_ b:UIButton,_ selected:Bool) {
        b.backgroundColor = selected ? .systemMint : UIColor(white:1,alpha:0.12)
        b.setTitleColor(selected ? .black:.white,for:.normal)
    }
    private func switchTab(_ i:Int) {
        playRequest += 1
        cancelGesture()
        keyboard.isHidden = true
        if !tabs.isEmpty {
            page.pauseAllMediaPlayback(completionHandler:nil)
            page.removeFromSuperview()
        }
        tab = i
        if tabs.count <= i {
            let config = WKWebViewConfiguration()
            config.allowsInlineMediaPlayback = true
            config.allowsPictureInPictureMediaPlayback = false
            config.mediaTypesRequiringUserActionForPlayback = []
            let web = WKWebView(frame:CGRect(x:0,y:40,width:438,height:226),configuration:config)
            web.navigationDelegate = self
            web.scrollView.contentInsetAdjustmentBehavior = .never
            tabs.append(web)
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--webtest") {
                let docs = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
                let media = (try? Data(contentsOf:docs.appendingPathComponent("stereo.mp4")))?.base64EncodedString() ?? ""
                web.loadHTMLString("""
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>body{background:#133047;color:white;font:18px system-ui;margin:24px}
                button{width:100%;height:140px;border:0;background:#144c60;border-radius:16px;color:white;font:20px system-ui}</style>
                <button onclick="window.count=(window.count||0)+1;this.textContent='Selection received'; this.style.background='#116054'">Test selection</button><p>Offline browser test</p>
                <video playsinline muted loop preload="auto" width="320" src="data:video/mp4;base64,\(media)"></video>
                <div style="height:900px"></div>
                """,baseURL:nil)
            } else { web.load(URLRequest(url:home)) }
            #else
            web.load(URLRequest(url:home))
            #endif
        }
        panel.insertSubview(page,belowSubview:keyboard)
        panel.layer.insertSublayer(trace,below:cursor.layer)
        label()
    }
    private func label() {
        address.text = "Tab \(tab+1) of 2   ·   "+(page.url?.host ?? "Loading…")
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        guard !tabs.isEmpty, page === webView else { return }
        label()
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--webtest") {
            guard tab == 0 else { return }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self] in
                self?.testBrowser(webView)
            }
        }
        #endif
    }
    #if targetEnvironment(simulator)
    private var destination:URL?
    private func testBrowser(_ webView:WKWebView) {
        guard tab == 0, let studio else { return }
        func key(_ text:String) {
            let choices = keyboard.isHidden ? buttons : buttons+letters
            tapped(choices.first { $0.currentTitle == text }!)
        }
        key("Find"); key("a"); key("b"); key("Erase")
        precondition(typed == "a")
        key("Go")
        precondition(destination?.host == "m.youtube.com" && destination?.query == "search_query=a")
        key("Find")
        key("Back")
        precondition(keyboard.isHidden)
        key("Tab"); precondition(tab == 1); key("Tab")
        key("Phone"); precondition(phone); key("VR")
        precondition(!phone && page === webView)
        self.webView(webView,didFailProvisionalNavigation:nil,withError:URLError(.notConnectedToInternet))
        precondition(address.text?.contains("Load failed") == true)
        // Drive the actual grip recognizer with open, close, close and release.
        let t = CACurrentMediaTime()
        studio.ui.controllerUntil = t+0.5
        func feed(_ gap:Float, _ seconds:Double) {
            var joints = [Point2?](repeating:nil,count:21)
            joints[0] = Point2(0,-0.16)
            joints[5] = .zero
            joints[8] = .zero
            let sample = HandSample(joints:joints,gap:gap)
            studio.tracking.observe([sample],pair:nil,at:t+seconds)
            update(studio,now:t+seconds)
        }
        // A drag must scroll without also activating the button on release.
        feed(1,-0.24); feed(0.1,-0.21); feed(0.1,-0.18)
        studio.pointer.y = 0.08
        feed(0.1,-0.15)
        let dragged = swiping
        feed(1,-0.12)
        webView.evaluateJavaScript("(() => { const y=window.scrollY; window.scrollTo(0,0); return y; })()") { [weak self] value,_ in
            guard let self else { return }
            let offset = (value as? NSNumber)?.doubleValue ?? 0
            self.testClick(webView,studio:studio,dragged:dragged,offset:offset)
        }
    }
    private func testClick(_ webView:WKWebView,studio:Studio,dragged:Bool,offset:Double) {
        let t = CACurrentMediaTime()
        studio.ui.controllerUntil = t+0.5
        func feed(_ gap:Float, _ seconds:Double) {
            var joints = [Point2?](repeating:nil,count:21)
            joints[0] = Point2(0,-0.16)
            joints[5] = .zero
            joints[8] = .zero
            studio.tracking.observe([HandSample(joints:joints,gap:gap)],pair:nil,at:t+seconds)
            update(studio,now:t+seconds)
        }
        studio.pointer = .zero
        feed(1,-0.10); feed(0.1,-0.07); feed(0.1,-0.04)
        precondition(down != nil)
        feed(1,-0.01)
        webView.evaluateJavaScript("window.count") { [weak self] value,_ in
            guard let self, value as? Int == 1 else { return }
            let docs = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            let check = docs.appendingPathComponent("web-check")
            let result = "PASS interactive web, single pinch click, Find, Go URL, Back, tabs, Phone, error feedback | scroll "+String(dragged && offset > 20)+" drag "+String(dragged)+" px "+String(offset)
            try? result.write(to:check,atomically:true,encoding:.utf8)
            self.toggleVideo { play in
                self.toggleVideo { pause in
                    let report = result+" | Local media: "+play+" / "+pause
                    try? report.write(to:check,atomically:true,encoding:.utf8)
                }
            }
        }
    }
    #endif
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        let url = action.request.url
        if action.targetFrame?.isMainFrame != false, url?.scheme != "https", url?.absoluteString != "about:blank" {
            decisionHandler(.cancel)
        } else if action.targetFrame == nil {
            decisionHandler(.cancel)
            if url?.scheme == "https" { webView.load(action.request) }
        } else { decisionHandler(.allow) }
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        if webView === page && (error as NSError).code != NSURLErrorCancelled {
            cancelGesture()
            message("Load failed  ·  Back or Home")
        }
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
        self.webView(webView,didFailProvisionalNavigation:navigation,withError:error)
    }
    func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!) {
        if webView === page { cancelGesture(); message("Loading…") }
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {
        if webView === page { cancelGesture(); message("Page stopped  ·  Use Home") }
    }
    func message(_ value:String) {
        address.text = value
        toastUntil = CACurrentMediaTime()+2
    }
    private func showKeyboard() {
        keyboard.isHidden = false
        prompt.text = typed.isEmpty ? "Search or enter a website" : typed
        for b in letters { b.removeFromSuperview() }
        letters.removeAll()
        let lines = digits ? ["1234567890","-/:;()&@","?!.,+_#"] : ["qwertyuiop","asdfghjkl","zxcvbnm"]
        var rows = lines.map { line in line.map { String($0) } }
        rows.append([digits ? "ABC":"123","Space","Erase","Go","Cancel"])
        for (row,keys) in rows.enumerated() {
            let width = 427/CGFloat(keys.count)
            for (i,key) in keys.enumerated() {
                let b = button(key,CGRect(x:6+CGFloat(i)*width,y:42+CGFloat(row)*45,width:width-3,height:41))
                keyboard.addSubview(b)
                letters.append(b)
            }
        }
    }
    @objc func tapped(_ button:UIButton) {
        guard let key = button.currentTitle else { return }
        switch key {
        case "Phone","VR": swapDisplay()
        case "Apps": dismiss()
        case "Back": if !keyboard.isHidden { keyboard.isHidden = true } else if page.canGoBack { page.goBack() } else { message("First page in this tab") }
        case "Home": keyboard.isHidden = true; page.load(URLRequest(url:home))
        case "Tab": switchTab(1-tab)
        case "Find": typed = ""; showKeyboard()
        case "−","+": scale = min(1,max(0.70,scale+(key == "+" ? 0.075 : -0.075))); resize()
        case "↑","↓": scroll(key == "↑" ? -1:1)
        case "Play":
            toggleVideo()
        case "123","ABC": digits.toggle(); showKeyboard()
        case "Cancel": keyboard.isHidden = true
        case "Go":
            guard let url = searchDestination(typed,site:start.rawValue) else { message("Enter search words or HTTPS"); return }
            keyboard.isHidden = true
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--webtest") { destination = url; return }
            #endif
            page.load(URLRequest(url:url))
        default:
            if key == "Erase" { if !typed.isEmpty { typed.removeLast() } }
            else if typed.count < 140 { typed += key == "Space" ? " " : key }
            prompt.text = typed
        }
    }
    private var playRequest = 0
    private func toggleVideo(_ done:((String)->Void)? = nil) {
        let web = page
        playRequest += 1
        let request = playRequest
        // Keep the same WebKit entry point used for page selection. A play
        // request can be refused asynchronously, so check actual video state.
        web.evaluateJavaScript("""
        (() => {
            const videos = Array.from(document.querySelectorAll('video'));
            const v = videos.find(x => !x.paused) || videos.sort((a,b)=>b.clientWidth-a.clientWidth)[0];
            if (!v) return "Use Phone for this player";
            try {
                if(!v.paused) {v.pause();return "Paused";}
                v.playsInline=true;
                v.play().catch(()=>{});
                return "Starting…";
            } catch {return "Play blocked · Try Phone";}
        })()
        """) { [weak self,weak web] value,_ in
            guard let self, let web, web === self.page, self.playRequest == request else { return }
            let status = value as? String ?? "Use Phone for this player"
            self.message(status)
            guard status == "Starting…" else { done?(status); return }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.85) { [weak self,weak web] in
                guard let self, let web, web === self.page, self.playRequest == request else { return }
                web.evaluateJavaScript("Array.from(document.querySelectorAll('video')).some(v=>!v.paused&&!v.ended)") { [weak self,weak web] value,_ in
                    guard let self, web === self.page, self.playRequest == request else { return }
                    let result = value as? Bool == true ? "Playing" : "No playback · Try Phone"
                    self.message(result)
                    done?(result)
                }
            }
        }
    }
    func scroll(_ direction:Int) {
        queueScroll(CGFloat(direction)*160)
    }
    // A site can put its entire feed in an inner scrolling element. Resolve
    // that target in the document and coalesce motion while WebKit is busy.
    private func queueScroll(_ delta:CGFloat) {
        guard delta.isFinite else { return }
        scrollDelta = min(640,max(-640,scrollDelta+delta))
        guard !scrolling, abs(scrollDelta) >= 1 else { return }
        let dy = Int(scrollDelta.rounded())
        scrollDelta -= CGFloat(dy)
        let version = scrollVersion
        let origin = down ?? CGPoint(x:219,y:153)
        let x = Int(origin.x), y = Int(origin.y-40)
        scrolling = true
        page.evaluateJavaScript("""
        (() => {
            const k=window.visualViewport?.scale||1;
            let node=document.elementFromPoint(\(x)/k,\(y)/k);
            const amount=\(dy)/k;
            while (node && node!==document.body && node!==document.documentElement) {
                if (node.scrollHeight > node.clientHeight+1 &&
                    /auto|scroll|overlay/.test(getComputedStyle(node).overflowY)) {
                    const prior=node.scrollTop;
                    node.scrollBy({top:amount,behavior:'instant'});
                    if (node.scrollTop!==prior) return true;
                }
                node=node.parentElement;
            }
            window.scrollBy({top:amount,behavior:'instant'});
            return true;
        })()
        """) { [weak self] _,error in
            guard let self, self.scrollVersion == version else { return }
            self.scrolling = false
            if error != nil {
                let v = self.page.scrollView
                let limit = max(0,v.contentSize.height-v.bounds.height)
                v.contentOffset.y = min(limit,max(0,v.contentOffset.y+CGFloat(dy)))
            }
            self.queueScroll(0)
        }
    }
    private func activate(_ location:CGPoint) {
        let x = Int(location.x), y = Int(location.y)
        guard (0..<438).contains(x),(0..<226).contains(y) else { return }
        page.evaluateJavaScript("""
        (()=>{let k=window.visualViewport?.scale||1;
        let a=document.elementFromPoint(\(x)/k,\(y)/k);
        if(!a)return false;
        if(a.closest('input,textarea,[contenteditable=true]'))return false;
        a=a.closest('a,button,[role=button],video')||a;
        if(typeof a.click!=='function')return false;
        a.click();return true})()
        """) { [weak self] ok,_ in
            if ok as? Bool != true { self?.message("Find for search · Phone for forms") }
        }
    }
    func select() {
        guard !phone else { return }
        lastPress = CACurrentMediaTime()
        if let hover { tapped(hover) }
        else if keyboard.isHidden { activate(CGPoint(x:point.x,y:point.y-40)) }
    }
    func update(_ studio:Studio, now:Double) {
        if studio.ui.isRing || !studio.dock { dismiss(); return }
        if toastUntil > 0 && now > toastUntil { toastUntil = -10; label() }
        if phone { studio.ui.pendingPinch = false; return }
        showHand(studio)
        var p = studio.pointer
        if studio.ui.handPoint == nil && now > studio.ui.controllerUntil && !studio.lens.viewer.still {
            let dir = studio.tracking.transform.columns.2
            p = Point2(-dir.x,-dir.y)
        }
        let x = min(437,max(0,219+CGFloat(p.x)*505))
        let y = min(305,max(0,153-CGFloat(p.y)*540))
        point = CGPoint(x:x,y:y)
        cursor.center = point
        let color:UIColor = studio.ui.aimIsLive ? (studio.tracking.canPinch ? .systemMint : .white) : .systemOrange
        cursor.layer.borderColor = color.cgColor
        let b = buttons.first { $0.frame.contains(point) } ?? letters.first {
            !keyboard.isHidden && $0.frame.contains(CGPoint(x:x,y:y-40))
        }
        if b !== hover {
            if let hover { style(hover,false) }
            hover = b
            if let b { style(b,true) }
        }
        let k:CGFloat = studio.tracking.pinched ? 0.70 : 1+max(0,CGFloat(1-(now-lastPress)*6))*0.35
        cursor.transform = CGAffineTransform(scaleX:k,y:k)
        if studio.ui.pendingPinch {
            studio.ui.pendingPinch = false
            if hover != nil { select(); return }
            if keyboard.isHidden { down = point; scrollStart = point.y; swiping = false }
        }
        if let anchor = down {
            let tracking = studio.tracking
            if now-tracking.lastHand >= gestureTimeout || !studio.ui.aimIsLive { down = nil; return }
            if !tracking.usablePinch {
                down = nil
                if !swiping, let gap = tracking.samples.first?.gap, gap > tracking.threshold+0.16 {
                    activate(CGPoint(x:anchor.x,y:anchor.y-40))
                    lastPress = now
                }
            } else if swiping || abs(y-anchor.y)>14 {
                swiping = true
                let delta = (scrollStart-y)*1.65
                scrollStart = y
                queueScroll(delta)
            }
        }
    }
    func dismiss() {
        studio?.closeWeb()
        studio?.show(.ring)
    }
    func stop() {
        cancelGesture()
        playRequest += 1
        for web in tabs {
            web.pauseAllMediaPlayback(completionHandler:nil)
            web.navigationDelegate = nil
            web.stopLoading()
        }
        base.removeFromSuperview()
    }
}

extension Studio {
    func openWeb(_ entry:Menu) {
        guard let stage else { ui.tell("Try opening Apps again"); return }
        if streaming { ui.tell("Exit PC first to browse on iPhone"); return }
        show(.none)
        cinema.player.pause()
        browser = WebDesk(studio:self,view:stage,entry:entry)
        if browser == nil { ui.tell("Preview does not fit · Use handheld web") }
    }
    func closeWeb() {
        browser?.stop()
        browser = nil
    }
}
