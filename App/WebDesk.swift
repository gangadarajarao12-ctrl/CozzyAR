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
        address.frame = CGRect(x:11,y:269,width:304,height:35)
        address.font = .systemFont(ofSize:14,weight:.semibold)
        address.textColor = .systemMint
        panel.addSubview(address)
        for i in 0...1 {
            let b = button(i==0 ? "↑" : "↓",CGRect(x:321+i*57,y:270,width:54,height:32))
            buttons.append(b)
            panel.addSubview(b)
        }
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
        panel.addSubview(cursor)
        switchTab(0)
    }
    private func resize() {
        let fit = min(layout.primary.width/size.width,layout.primary.height/size.height)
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
                web.loadHTMLString("""
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>body{background:#133047;color:white;font:18px system-ui;margin:24px}
                button{width:100%;height:140px;border:0;background:#144c60;border-radius:16px;color:white;font:20px system-ui}</style>
                <button onclick="this.textContent='Selection received'; this.style.background='#116054'">Test selection</button><p>Offline browser test</p>
                """,baseURL:nil)
            } else { web.load(URLRequest(url:home)) }
            #else
            web.load(URLRequest(url:home))
            #endif
        }
        panel.insertSubview(page,belowSubview:keyboard)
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
            activate(CGPoint(x:171,y:92))
            webView.evaluateJavaScript("document.querySelector('button').textContent") { value,_ in
                if value as? String == "Selection received" {
                    let docs = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
                    try? "PASS interactive web".write(to:docs.appendingPathComponent("web-check"),atomically:true,encoding:.utf8)
                }
            }
        }
        #endif
    }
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
        if (error as NSError).code != NSURLErrorCancelled { message("Page unavailable  ·  Try Back") }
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
        case "Apps": dismiss()
        case "Back": if !keyboard.isHidden { keyboard.isHidden = true } else { page.goBack() }
        case "Home": keyboard.isHidden = true; page.load(URLRequest(url:home))
        case "Tab": switchTab(1-tab)
        case "Find": typed = ""; showKeyboard()
        case "−","+": scale = min(1,max(0.70,scale+(key == "+" ? 0.075 : -0.075))); resize()
        case "↑","↓": scroll(key == "↑" ? -1:1)
        case "Play":
            page.evaluateJavaScript("""
            (()=>{const v=document.querySelector('video'); if(!v)return false;
              if(v.paused)v.play();else v.pause(); return true})()
            """) { [weak self] value,_ in
                if value as? Bool != true { self?.message("Try the page’s own player") }
            }
        case "123","ABC": digits.toggle(); showKeyboard()
        case "Cancel": keyboard.isHidden = true
        case "Go":
            guard let url = searchDestination(typed,site:start.rawValue) else { message("Enter search words or HTTPS"); return }
            keyboard.isHidden = true
            page.load(URLRequest(url:url))
        default:
            if key == "Erase" { if !typed.isEmpty { typed.removeLast() } }
            else if typed.count < 140 { typed += key == "Space" ? " " : key }
            prompt.text = typed
        }
    }
    func scroll(_ direction:Int) {
        let v = page.scrollView
        let bottom = max(0,v.contentSize.height-v.bounds.height)
        v.setContentOffset(CGPoint(x:0,y:min(bottom,max(0,v.contentOffset.y+CGFloat(direction)*160))),animated:true)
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
            if ok as? Bool != true { self?.message("Use Find for search · Handheld for forms") }
        }
    }
    func select() {
        lastPress = CACurrentMediaTime()
        if let hover { tapped(hover) }
        else if keyboard.isHidden { activate(CGPoint(x:point.x,y:point.y-40)) }
    }
    func update(_ studio:Studio, now:Double) {
        if studio.ui.isRing || !studio.dock { dismiss(); return }
        if toastUntil > 0 && now > toastUntil { toastUntil = -10; label() }
        var p = studio.pointer
        if studio.ui.handPoint == nil && now > studio.ui.controllerUntil && !studio.lens.viewer.still {
            let dir = studio.tracking.transform.columns.2
            p = Point2(-dir.x,-dir.y)
        }
        let x = min(437,max(0,219+CGFloat(p.x)*505))
        let y = min(305,max(0,153-CGFloat(p.y)*540))
        point = CGPoint(x:x,y:y)
        cursor.center = point
        cursor.layer.borderColor = studio.ui.aimIsLive ? UIColor.white.cgColor : UIColor.systemOrange.cgColor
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
            if keyboard.isHidden { down = point; swiping = false }
        }
        if let anchor = down {
            let tracking = studio.tracking
            if now-tracking.lastHand > 0.14 || !studio.ui.aimIsLive { down = nil; return }
            if !tracking.usablePinch {
                down = nil
                if !swiping, let gap = tracking.samples.first?.gap, gap > tracking.threshold+0.16 {
                    activate(CGPoint(x:anchor.x,y:anchor.y-40))
                    lastPress = now
                }
            } else if abs(y-anchor.y)>22 {
                scroll(y < anchor.y ? 1:-1)
                swiping = true
                down = point
            }
        }
    }
    func dismiss() {
        studio?.closeWeb()
        studio?.show(.ring)
    }
    func stop() {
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
