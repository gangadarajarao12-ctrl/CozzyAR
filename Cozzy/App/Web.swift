import UIKit
import WebKit

private final class PairView: UIView { override class var layerClass:AnyClass { CAReplicatorLayer.self } }

/// Websites on the glass. One page is live at a time and is shown to both eyes by the system,
/// underneath the 3D picture, which leaves an opening for it. Nothing is copied or recorded.
@MainActor final class Web: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Site: String { case youtube, anime, movies, browser }
    static let size = CGSize(width:512,height:288)
    private static let edge:CGFloat = 10
    private struct Page { let view:WKWebView, site:Site; var title:String; var loaded = false; var still:CGImage? = nil; var count = 0 }
    let base = UIView()
    private let pair = PairView(), clip = UIView(), sheet = UIView()
    private var pages:[Int:Page] = [:]
    private(set) var live:Int?
    /// Called when a text box on the page is selected.
    var wantsKeys:((Int)->Void)?

    override init() {
        super.init()
        base.backgroundColor = .black
        base.addSubview(pair); pair.addSubview(clip); clip.addSubview(sheet)
        clip.clipsToBounds = true
        sheet.backgroundColor = UIColor(white:0.05,alpha:1)
        sheet.layer.anchorPoint = .zero
        sheet.bounds = CGRect(x:0,y:0,width:Self.size.width+Self.edge*2,height:Self.size.height+Self.edge*2)
        sheet.layer.position = .zero
        sheet.isHidden = true
        (pair.layer as? CAReplicatorLayer)?.instanceCount = 2
    }

    static func configuration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.allowsPictureInPictureMediaPlayback = false
        c.mediaTypesRequiringUserActionForPlayback = []
        c.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"
        return c
    }
    func open(_ id:Int,_ site:Site) {
        let c = Self.configuration()
        c.userContentController.addUserScript(WKUserScript(source:Self.script,injectionTime:.atDocumentStart,forMainFrameOnly:false))
        c.userContentController.add(Relay(self),name:"cozzy")
        let v = WKWebView(frame:CGRect(origin:CGPoint(x:Self.edge,y:Self.edge),size:Self.size),configuration:c)
        v.navigationDelegate = self; v.uiDelegate = self
        v.isOpaque = false
        v.backgroundColor = UIColor(white:0.07,alpha:1)
        v.scrollView.backgroundColor = UIColor(white:0.07,alpha:1)
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.isUserInteractionEnabled = false
        pages[id] = Page(view:v,site:site,title:"Loading")
        home(id)
        activate(id)
    }
    func close(_ id:Int) {
        guard let p = pages.removeValue(forKey:id) else { return }
        p.view.configuration.userContentController.removeAllScriptMessageHandlers()
        p.view.stopLoading(); p.view.removeFromSuperview()
        if live == id { live = nil; sheet.isHidden = true }
    }
    func closeAll() { for id in Array(pages.keys) { close(id) } }
    /// Only the page in use runs. The others pause and show their last picture.
    func activate(_ id:Int) {
        guard live != id, let p = pages[id] else { return }
        if let old = live, let q = pages[old] {
            q.view.pauseAllMediaPlayback(completionHandler:nil)
            if q.loaded {
                q.view.takeSnapshot(with:nil) { [weak self] image,_ in
                    guard let self, self.live != old else { return }
                    if let cg = image?.cgImage, !Self.isBlankWhite(cg) {
                        self.pages[old]?.still = cg; self.pages[old]?.count += 1
                    }
                    q.view.removeFromSuperview()
                }
                sheet.sendSubviewToBack(q.view)
            } else {
                q.view.removeFromSuperview()
            }
        }
        live = id
        sheet.addSubview(p.view)
    }
    func has(_ id:Int) -> Bool { pages[id] != nil }
    func title(_ id:Int) -> String { pages[id]?.title ?? "" }
    func site(_ id:Int) -> Site? { pages[id]?.site }
    func still(_ id:Int) -> (CGImage,Int)? { pages[id].flatMap { p in p.still.map { ($0,p.count) } } }

    func home(_ id:Int) {
        guard let p = pages[id] else { return }
        switch p.site {
        case .youtube: p.view.load(URLRequest(url:URL(string:"https://m.youtube.com/")!))
        case .anime: p.view.loadHTMLString(Self.shelf("Anime",[
            ("Crunchyroll","https://www.crunchyroll.com/"),("Muse India","https://m.youtube.com/results?search_query=muse+india+anime"),
            ("Ani-One Asia","https://m.youtube.com/results?search_query=ani-one+asia+anime"),("Anime on Netflix","https://www.netflix.com/browse/genre/7424")]),baseURL:nil)
        case .movies: p.view.loadHTMLString(Self.shelf("Movies",[
            ("JioHotstar","https://www.hotstar.com/in"),("Netflix","https://www.netflix.com/"),("Prime Video","https://www.primevideo.com/"),
            ("Free films","https://archive.org/details/feature_films"),("Full movies on YouTube","https://m.youtube.com/results?search_query=full+movie"),
            ("Trailers","https://m.youtube.com/results?search_query=new+movie+trailer")]),baseURL:nil)
        case .browser: p.view.load(URLRequest(url:URL(string:"https://duckduckgo.com/")!))
        }
    }
    func back(_ id:Int) { guard let v = pages[id]?.view else { return }; if v.canGoBack { v.goBack() } else { home(id) } }
    func canGoBack(_ id:Int) -> Bool { pages[id]?.view.canGoBack ?? false }
    func go(_ id:Int,_ typed:String) {
        guard let p = pages[id], let u = destination(typed,youtube:p.site == .youtube) else { return }
        p.view.load(URLRequest(url:u))
    }
    private func run(_ id:Int,_ js:String) { pages[id]?.view.evaluateJavaScript("window.__cozzy&&"+js) { _,_ in } }
    func click(_ id:Int,_ p:V2) { run(id,"__cozzy.tap(\(Float(Self.size.width)*p.x),\(Float(Self.size.height)*p.y))") }
    func scroll(_ id:Int,_ p:V2,_ d:V2) {
        run(id,"__cozzy.scroll(\(Float(Self.size.width)*p.x),\(Float(Self.size.height)*p.y),\(-d.x*Float(Self.size.width)*1.6),\(d.y*Float(Self.size.height)*1.6))")
    }
    func play(_ id:Int) { run(id,"__cozzy.play()") }
    func fill(_ id:Int,_ text:String) {
        guard let d = try? JSONSerialization.data(withJSONObject:[text]), let s = String(data:d,encoding:.utf8) else { return }
        run(id,"__cozzy.fill(\(s)[0])")
    }

    /// Lays the live page exactly under its window, once per eye.
    func place(_ quad:(left:[CGPoint],right:[CGPoint])?,in bounds:CGRect) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if base.frame != bounds {
            base.frame = bounds; pair.frame = bounds
            clip.frame = CGRect(x:0,y:0,width:bounds.width/2,height:bounds.height)
        }
        guard live != nil, let quad else { sheet.isHidden = true; return }
        let from = Self.points.map { V2(Float(Self.edge+Self.size.width*CGFloat($0.x)),Float(Self.edge+Self.size.height*CGFloat($0.y))) }
        guard let h = homography(from,quad.left.map { V2(Float($0.x),Float($0.y)) }) else { sheet.isHidden = true; return }
        var t = CATransform3DIdentity
        t.m11 = h[0]; t.m21 = h[1]; t.m41 = h[2]; t.m12 = h[3]; t.m22 = h[4]; t.m42 = h[5]; t.m14 = h[6]; t.m24 = h[7]
        sheet.layer.transform = t
        let n = CGFloat(quad.left.count)
        let dx = zip(quad.left,quad.right).map { $1.x-$0.x }.reduce(0,+)/n, dy = zip(quad.left,quad.right).map { $1.y-$0.y }.reduce(0,+)/n
        (pair.layer as? CAReplicatorLayer)?.instanceTransform = CATransform3DMakeTranslation(dx,dy,0)
        sheet.isHidden = false
    }
    /// Corners and edge middles, 0...1 from the top left.
    static let points:[V2] = [V2(0,0),V2(0.5,0),V2(1,0),V2(1,0.5),V2(1,1),V2(0.5,1),V2(0,1),V2(0,0.5)]

    // Navigation.
    private func id(of v:WKWebView) -> Int? { pages.first { $0.value.view === v }?.key }
    private func title(_ v:WKWebView,_ t:String) { if let i = id(of:v) { pages[i]?.title = t } }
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
        if let i = id(of:v) { pages[i]?.loaded = false; pages[i]?.title = "Loading" }
    }
    func webView(_ v:WKWebView,didFinish n:WKNavigation!) {
        if let i = id(of:v) { pages[i]?.loaded = true }
        let name = v.url?.host?.replacingOccurrences(of:"www.",with:"").replacingOccurrences(of:"m.youtube",with:"youtube")
        title(v,name ?? id(of:v).flatMap { site($0)?.rawValue.capitalized } ?? "")
    }
    func webView(_ v:WKWebView,didFailProvisionalNavigation n:WKNavigation!,withError e:Error) {
        guard (e as NSError).code != NSURLErrorCancelled else { return }
        title(v,"Could not open. Check the internet"); Report.shared.note("page did not open, code \((e as NSError).code)")
    }
    func webViewWebContentProcessDidTerminate(_ v:WKWebView) { Report.shared.note("a page was closed by iOS to save memory"); title(v,"Page stopped. Press home") }
    func webView(_ v:WKWebView,decidePolicyFor a:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        let scheme = a.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["https","http","about","blob","data"].contains(scheme) ? .allow : .cancel)
    }
    // Links that ask for a new window open here. Pop-ups without a tap are ignored.
    func webView(_ v:WKWebView,createWebViewWith c:WKWebViewConfiguration,for a:WKNavigationAction,windowFeatures f:WKWindowFeatures) -> WKWebView? {
        if a.navigationType == .linkActivated, a.request.url?.scheme == "https" { v.load(a.request) }
        return nil
    }
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var to:Web?
        init(_ w:Web) { to = w }
        func userContentController(_ c:WKUserContentController,didReceive m:WKScriptMessage) { to?.userContentController(c,didReceive:m) }
    }
    func userContentController(_ c:WKUserContentController,didReceive m:WKScriptMessage) {
        guard m.body as? String == "keys", let v = m.webView, let i = id(of:v), i == live else { return }
        wantsKeys?(i)
    }

    private static func shelf(_ name:String,_ links:[(String,String)]) -> String {
        "<!doctype html><meta name=viewport content='width=device-width,initial-scale=1'><style>*{box-sizing:border-box}body{margin:0;padding:20px;background:radial-gradient(circle at 20% 0%,#23293a 0%,#12141a 70%);color:#fff;font:600 18px -apple-system}h1{font-size:28px;letter-spacing:-0.02em;margin:2px 4px 14px;color:#f5f7ff}div{display:grid;grid-template-columns:1fr 1fr;gap:12px}a{display:flex;align-items:center;justify-content:center;text-align:center;min-height:78px;padding:10px;border-radius:18px;background:linear-gradient(180deg,rgba(255,255,255,0.13),rgba(255,255,255,0.06));border:1px solid rgba(255,255,255,0.16);color:#fff;text-decoration:none}</style><h1>\(name)</h1><div>" + links.map { "<a href='\($0.1.replacingOccurrences(of:"&",with:"&amp;"))'>\($0.0)</a>" }.joined()+"</div>"
    }
    /// Turns hand clicks into page clicks, also inside embedded players.
    private static let script = """
    (() => {
      if (window.__cozzy) return;
      const find = (x,y) => { let e = document.elementFromPoint(x,y);
        while (e && e.shadowRoot) { const i = e.shadowRoot.elementFromPoint(x,y); if (!i || i === e) break; e = i; } return e; };
      const into = (e,m,x,y) => { const r = e.getBoundingClientRect(); m.__cozzy = 1; m.x = x-r.left; m.y = y-r.top; e.contentWindow.postMessage(m,'*'); };
      const edits = e => e && (e.isContentEditable || e.tagName === 'TEXTAREA' ||
        (e.tagName === 'INPUT' && !/^(button|submit|checkbox|radio|range|file|color|image|reset)$/.test(e.type)));
      const keys = () => { try { webkit.messageHandlers.cozzy.postMessage('keys'); } catch (_) {} };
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
      const api = {
        tap(x,y) {
          const e = find(x,y); if (!e) return;
          if (e.tagName === 'IFRAME') { into(e,{act:'tap'},x,y); return; }
          const o = {bubbles:true,cancelable:true,composed:true,view:window,clientX:x,clientY:y,button:0};
          const p = Object.assign({pointerId:1,pointerType:'touch',isPrimary:true},o);
          e.dispatchEvent(new PointerEvent('pointerdown',p)); e.dispatchEvent(new MouseEvent('mousedown',o));
          const box = edits(e) ? e : (e.closest && e.closest('input,textarea,[contenteditable=true]'));
          if (edits(box)) box.focus();
          e.dispatchEvent(new PointerEvent('pointerup',p)); e.dispatchEvent(new MouseEvent('mouseup',o));
          e.dispatchEvent(new MouseEvent('click',o));
          setTimeout(() => { if (edits(focused()) && (edits(box) || focused() !== document.body)) keys(); },120);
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
          if (v[0]) { v[0].playsInline = true; v[0].muted = false; const p = v[0].play(); if (p) p.catch(() => {}); return; }
          frames({act:'play'});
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
        if (m.act === 'play') api.play(); if (m.act === 'fill') api.fill(m.t); },true);
    })();
    """
}
