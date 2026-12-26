import UIKit

/// The layout and drawing of every window. Positions are metres from the middle, y up.
@MainActor enum Faces {
    struct App { let id:String, name:String, icon:String, top:UIColor, bottom:UIColor }
    static func rgb(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) -> UIColor { UIColor(red:r/255,green:g/255,blue:b/255,alpha:1) }
    static let apps:[App] = [
        App(id:"youtube",name:"YouTube",icon:"play.rectangle.fill",top:rgb(255,92,84),bottom:rgb(214,24,32)),
        App(id:"anime",name:"Anime",icon:"sparkles.tv.fill",top:rgb(190,130,255),bottom:rgb(112,62,214)),
        App(id:"movies",name:"Movies",icon:"film.fill",top:rgb(255,184,92),bottom:rgb(232,112,28)),
        App(id:"games",name:"Games",icon:"gamecontroller.fill",top:rgb(112,226,160),bottom:rgb(24,154,98)),
        App(id:"browser",name:"Browser",icon:"globe",top:rgb(112,196,255),bottom:rgb(26,112,230)),
        App(id:"pc",name:"My PC",icon:"desktopcomputer",top:rgb(150,164,190),bottom:rgb(72,86,116)),
        App(id:"here",name:"Bring here",icon:"arrow.down.forward.and.arrow.up.backward",top:rgb(118,122,132),bottom:rgb(66,70,80)),
        App(id:"dim",name:"Dim room",icon:"moon.fill",top:rgb(92,98,160),bottom:rgb(38,42,92))]
    static let dock:Win = {
        let spots = apps.enumerated().map { i,a in Spot(id:a.id,c:V2(-0.225+0.15*Float(i%4),i < 4 ? 0.098 : -0.066),h:V2(0.052,0.052)) }
        return Win(id:Desk.dockID,kind:.launcher,half:V2(0.32,0.20),spots:spots,view:nil)
    }()

    static let screenHalf = V2(0.38,0.272), screenView = Area(c:V2(0,-0.044),h:V2(0.36,0.2025))
    private static func tabSpot(_ id:String,_ x:Float,_ hx:Float = 0.020) -> Spot { Spot(id:id,c:V2(x,0.244),h:V2(hx,0.017)) }
    private static func ctlSpot(_ id:String,_ x:Float,_ hx:Float = 0.019) -> Spot { Spot(id:id,c:V2(x,0.196),h:V2(hx,0.018)) }
    private static func pcSpot(_ id:String,_ x:Float,_ hx:Float = 0.020) -> Spot { Spot(id:id,c:V2(x,0.220),h:V2(hx,0.021)) }

    static let web:[Spot] = [
        tabSpot("tabprev",-0.340,0.018),
        tabSpot("tab0",-0.232,0.082),
        tabSpot("tab1",-0.058,0.082),
        tabSpot("tab2",0.116,0.082),
        tabSpot("newtab",0.228,0.020),
        tabSpot("newwin",0.280,0.020),
        tabSpot("close",0.338,0.020),
        ctlSpot("apps",-0.342,0.018),
        ctlSpot("back",-0.298,0.018),
        ctlSpot("home",-0.254,0.018),
        ctlSpot("address",-0.104,0.122),
        ctlSpot("desktop",0.048,0.018),
        ctlSpot("mute",0.092,0.018),
        ctlSpot("play",0.136,0.018),
        ctlSpot("type",0.180,0.018),
        ctlSpot("vr360",0.228,0.021),
        ctlSpot("closetab",0.282,0.024),
        ctlSpot("cinema",0.338,0.021),
    ]
    static let pc:[Spot] = [
        pcSpot("apps",-0.342,0.018),
        pcSpot("gamepad",-0.020,0.056),
        pcSpot("up",0.062),
        pcSpot("down",0.110),
        pcSpot("right",0.158),
        pcSpot("type",0.208,0.018),
        pcSpot("vr360",0.256,0.021),
        pcSpot("cinema",0.300,0.017),
        pcSpot("close",0.344,0.018),
    ]

    static let memoryHalf = V2(0.25,0.20)
    static let memory:[Spot] = (0..<12).map { Spot(id:"card\($0)",c:V2(-0.165+0.11*Float($0%4),0.085-0.100*Float($0/4)),h:V2(0.049,0.045)) } + [
        Spot(id:"new",c:V2(-0.205,0.166),h:V2(0.022,0.022)),Spot(id:"close",c:V2(0.205,0.166),h:V2(0.022,0.022))]
    static let gamesHalf = V2(0.25,0.15)
    static let games:[Spot] = [
        Spot(id:"bubbles",c:V2(-0.154,-0.088),h:V2(0.072,0.034)),
        Spot(id:"world",c:V2(0.0,-0.088),h:V2(0.072,0.034)),
        Spot(id:"memory",c:V2(0.154,-0.088),h:V2(0.072,0.034)),
        Spot(id:"close",c:V2(0.212,0.112),h:V2(0.022,0.022))]

    static let keyHalf = V2(0.295,0.172)
    static let keys:[Spot] = {
        var out:[Spot] = []
        for (r,line) in ["1234567890","qwertyuiop","asdfghjkl","zxcvbnm"].enumerated() {
            let n = Float(line.count)
            for (i,k) in line.enumerated() { out.append(Spot(id:String(k),c:V2((Float(i)-(n-1)/2)*0.054-(r == 3 ? 0.026 : 0),0.072-0.048*Float(r)),h:V2(0.0245,0.0215))) }
        }
        out.append(Spot(id:"erase",c:V2(0.212,-0.072),h:V2(0.048,0.0215)))
        out.append(Spot(id:"shift",c:V2(-0.244,-0.122),h:V2(0.034,0.0215)))
        out.append(Spot(id:"Esc",c:V2(-0.176,-0.122),h:V2(0.026,0.0215)))
        for (i,k) in [".","/","-"].enumerated() { out.append(Spot(id:k,c:V2(-0.120+0.052*Float(i),-0.122),h:V2(0.023,0.0215))) }
        out.append(Spot(id:"space",c:V2(0.068,-0.122),h:V2(0.056,0.0215)))
        out.append(Spot(id:"go",c:V2(0.160,-0.122),h:V2(0.032,0.0215)))
        out.append(Spot(id:"fn",c:V2(0.218,-0.122),h:V2(0.022,0.0215)))
        out.append(Spot(id:"close",c:V2(0.268,-0.122),h:V2(0.022,0.0215)))
        out.append(Spot(id:"clear",c:V2(0.240,0.126),h:V2(0.040,0.019)))
        return out
    }()

    static let pcKeys:[Spot] = {
        func row(_ ids:[String],y:Float,hx:Float) -> [Spot] {
            let n = Float(ids.count)
            let pitch = min(0.078,0.52/max(1,n-1))
            return ids.enumerated().map { i,id in Spot(id:id,c:V2((Float(i)-(n-1)/2)*pitch,y),h:V2(hx,0.0215)) }
        }
        var out:[Spot] = []
        out += row(["Esc","Tab","Win","WinTab","AltTab","AltEnter","Del"],y:0.072,hx:0.035)
        out += row(["F1","F2","F3","F4","F5","F6","Home","End"],y:0.024,hx:0.030)
        out += row(["F7","F8","F9","F10","F11","F12","PgUp","PgDn"],y:-0.024,hx:0.030)
        out += row(["CtrlA","CtrlC","CtrlV","CtrlZ","AltF4","Left","Up","Down","Right"],y:-0.072,hx:0.026)
        out += row(["VolDown","Mute","VolUp","PlayPause","space","go","fn","close"],y:-0.122,hx:0.030)
        out.append(Spot(id:"clear",c:V2(0.240,0.126),h:V2(0.040,0.019)))
        return out
    }()

    // Drawing.
    struct Brush {
        let half:V2, scale:CGFloat, ctx:CGContext
        func at(_ p:V2) -> CGPoint { CGPoint(x:CGFloat(p.x+half.x)*scale,y:CGFloat(half.y-p.y)*scale) }
        func box(_ s:Spot) -> CGRect {
            let c = at(s.c); return CGRect(x:c.x-CGFloat(s.h.x)*scale,y:c.y-CGFloat(s.h.y)*scale,width:CGFloat(s.h.x*2)*scale,height:CGFloat(s.h.y*2)*scale)
        }
        func text(_ t:String,_ height:Float,_ weight:UIFont.Weight,_ alpha:CGFloat,in r:CGRect,_ align:NSTextAlignment = .center) {
            let style = NSMutableParagraphStyle(); style.alignment = align; style.lineBreakMode = .byTruncatingTail
            let font = UIFont.systemFont(ofSize:CGFloat(height)*scale,weight:weight)
            let s = NSAttributedString(string:t,attributes:[.font:font,.foregroundColor:UIColor(white:1,alpha:alpha),.paragraphStyle:style])
            s.draw(in:CGRect(x:r.minX,y:r.midY-font.lineHeight/2,width:r.width,height:font.lineHeight*1.1))
        }
        func text(_ t:String,_ height:Float,_ weight:UIFont.Weight,_ alpha:CGFloat,y:Float) {
            let c = at(V2(0,y)); text(t,height,weight,alpha,in:CGRect(x:20,y:c.y-10,width:CGFloat(half.x*2)*scale-40,height:20))
        }
        func pill(_ s:Spot,_ alpha:CGFloat,round:CGFloat = 1) {
            let r = box(s); UIColor(white:1,alpha:alpha).setFill()
            UIBezierPath(roundedRect:r,cornerRadius:min(r.width,r.height)/2*round).fill()
        }
        func pill(_ s:Spot,color:UIColor,round:CGFloat = 1) {
            let r = box(s); color.setFill()
            UIBezierPath(roundedRect:r,cornerRadius:min(r.width,r.height)/2*round).fill()
        }
        func icon(_ name:String,_ height:Float,at c:CGPoint,_ alpha:CGFloat = 1) {
            let config = UIImage.SymbolConfiguration(pointSize:CGFloat(height)*scale,weight:.semibold)
            guard let i = UIImage(systemName:name,withConfiguration:config)?.withTintColor(UIColor(white:1,alpha:alpha),renderingMode:.alwaysOriginal) else { return }
            i.draw(in:CGRect(x:c.x-i.size.width/2,y:c.y-i.size.height/2,width:i.size.width,height:i.size.height))
        }
        func button(_ s:Spot,_ name:String,on:Bool = false) { pill(s,on ? 0.42 : 0.13); let r = box(s); icon(name,s.h.y*0.95,at:CGPoint(x:r.midX,y:r.midY)) }
    }
    static func paint(_ half:V2,_ draw:(Brush)->Void) -> CGContext? {
        let scale = CGFloat(1900)
        guard let ctx = Renderer.canvas(Int(CGFloat(half.x*2)*scale),Int(CGFloat(half.y*2)*scale)) else { return nil }
        ctx.translateBy(x:0,y:CGFloat(ctx.height)); ctx.scaleBy(x:1,y:-1)
        UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
        draw(Brush(half:half,scale:scale,ctx:ctx))
        return ctx
    }

    static func drawDock(hint:String,mood:Float,clock:String = "") -> CGContext? {
        paint(dock.half) { b in
            let tray = CGRect(x:18,y:16,width:CGFloat(b.ctx.width)-36,height:CGFloat(b.ctx.height)-110)
            UIColor(red:0.05,green:0.06,blue:0.09,alpha:0.56).setFill()
            UIBezierPath(roundedRect:tray,cornerRadius:76).fill()
            UIColor(white:1,alpha:0.16).setStroke()
            let trayBorder = UIBezierPath(roundedRect:tray.insetBy(dx:1.5,dy:1.5),cornerRadius:74.5)
            trayBorder.lineWidth = 3; trayBorder.stroke()
            let moodName = mood < 0.25 ? "Room mood" : (mood < 0.72 ? "Twilight" : "Cinema dark")
            let moodIcon = mood < 0.25 ? "moon.stars.fill" : (mood < 0.72 ? "sparkles" : "sun.max.fill")
            for (s,a) in zip(dock.spots,apps) {
                let r = b.box(s)
                b.ctx.saveGState()
                b.ctx.setShadow(offset:CGSize(width:0,height:8),blur:22,color:UIColor(white:0,alpha:0.45).cgColor)
                a.bottom.setFill(); UIBezierPath(ovalIn:r).fill()
                b.ctx.restoreGState()
                b.ctx.saveGState()
                UIBezierPath(ovalIn:r).addClip()
                if let g = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:[a.top.cgColor,a.bottom.cgColor] as CFArray,locations:[0,1]) {
                    b.ctx.drawLinearGradient(g,start:CGPoint(x:r.midX,y:r.minY),end:CGPoint(x:r.midX,y:r.maxY),options:[])
                }
                b.ctx.restoreGState()
                UIColor(white:1,alpha:0.42).setStroke()
                let edge = UIBezierPath(ovalIn:r.insetBy(dx:2,dy:2)); edge.lineWidth = 3; edge.stroke()
                b.icon(a.id == "dim" ? moodIcon : a.icon,0.046,at:CGPoint(x:r.midX,y:r.midY))
                b.ctx.setShadow(offset:.zero,blur:10,color:UIColor(white:0,alpha:0.9).cgColor)
                b.text(a.id == "dim" ? moodName : a.name,0.0225,.semibold,1,in:CGRect(x:r.midX-140,y:r.maxY+12,width:280,height:44))
                b.ctx.setShadow(offset:.zero,blur:0,color:nil)
            }
            let c = b.at(V2(0,-0.177)), wide = CGFloat(0.58)*b.scale, tall = CGFloat(0.040)*b.scale
            let r = CGRect(x:c.x-wide/2,y:c.y-tall/2,width:wide,height:tall)
            UIColor(white:0.08,alpha:0.68).setFill(); UIBezierPath(roundedRect:r,cornerRadius:tall/2).fill()
            let line = clock.isEmpty ? hint : "\(clock)  ·  \(hint)"
            b.text(line,0.0205,.medium,0.95,in:r.insetBy(dx:16,dy:0))
        }
    }

    static func drawWeb(_ title:String,tabs:TabDeck?,tabTitles:[Int:String],cinema:Bool,vr360:Bool = false,desktop:Bool,muted:Bool,paused:Bool = false) -> CGContext? {
        paint(screenHalf) { b in
            let visible = tabs?.visible(maxVisible:3) ?? []
            let total = tabs?.count ?? 1
            for s in web {
                if s.id == "tabprev" {
                    let on = (tabs?.hasPrevScroll ?? false) || total > 1
                    b.pill(s,on ? 0.16 : 0.06)
                    if total > 3 { b.text("\(total)",0.0155,.bold,0.95,in:b.box(s)) }
                    else { let r = b.box(s); b.icon("chevron.left.2",0.014,at:CGPoint(x:r.midX,y:r.midY),on ? 0.92 : 0.35) }
                    continue
                }
                if s.id.hasPrefix("tab"), let slot = Int(s.id.dropFirst(3)) {
                    if let item = visible.first(where:{ $0.slot == slot }) {
                        let label = tabTitles[item.tab.id] ?? item.tab.title
                        b.pill(s,color:item.active ? UIColor(red:0.22,green:0.46,blue:0.86,alpha:0.78) : UIColor(white:1,alpha:0.10))
                        b.text(label,0.0165,item.active ? .semibold : .medium,item.active ? 1 : 0.72,in:b.box(s).insetBy(dx:16,dy:0))
                    } else {
                        b.pill(s,0.04)
                    }
                    continue
                }
                switch s.id {
                case "newtab": b.button(s,"plus",on:false)
                case "newwin": b.button(s,"macwindow.badge.plus",on:false)
                case "close": b.button(s,"xmark",on:false)
                case "apps": b.button(s,"square.grid.2x2.fill",on:false)
                case "back": b.button(s,"chevron.left",on:false)
                case "home": b.button(s,"house.fill",on:false)
                case "address":
                    b.pill(s,0.13)
                    let prefix = desktop ? "Desktop · " : "Mobile · "
                    b.text(prefix+title,0.0175,.medium,0.95,in:b.box(s).insetBy(dx:16,dy:0))
                case "desktop": b.button(s,desktop ? "desktopcomputer" : "iphone",on:desktop)
                case "mute": b.button(s,muted ? "speaker.slash.fill" : "speaker.wave.2.fill",on:muted)
                case "play": b.button(s,"playpause.fill",on:false)
                case "type": b.button(s,"keyboard",on:false)
                case "vr360":
                    b.pill(s,color:vr360 ? UIColor(red:0.18,green:0.56,blue:0.96,alpha:0.90) : UIColor(white:1,alpha:0.13))
                    b.text("360°",0.0155,.bold,vr360 ? 1 : 0.88,in:b.box(s))
                case "closetab":
                    b.pill(s,total > 1 ? 0.16 : 0.06)
                    b.text("Tab ×",0.0155,.semibold,total > 1 ? 0.95 : 0.35,in:b.box(s))
                case "cinema": b.button(s,cinema ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",on:cinema)
                default: break
                }
            }
            if paused {
                let c = b.at(screenView.c), w = CGFloat(screenView.h.x*2)*b.scale, h = CGFloat(screenView.h.y*2)*b.scale
                let card = CGRect(x:c.x-w/2,y:c.y-h/2,width:w,height:h)
                UIColor(red:0.08,green:0.09,blue:0.12,alpha:0.96).setFill()
                UIBezierPath(roundedRect:card,cornerRadius:20).fill()
                b.icon("pause.circle.fill",0.068,at:b.at(screenView.c+V2(0,0.036)),0.82)
                b.text("Sleeping tab (memory saver)",0.028,.semibold,0.94,y:screenView.c.y-0.028)
                b.text("Press ✕ or Touchpad to wake",0.020,.medium,0.68,y:screenView.c.y-0.068)
            }
        }
    }

    static let toastHalf = V2(0.30,0.032)
    static func drawToast(_ text:String) -> CGContext? {
        paint(toastHalf) { b in
            let r = CGRect(x:6,y:6,width:CGFloat(b.ctx.width)-12,height:CGFloat(b.ctx.height)-12)
            UIColor(red:0.06,green:0.08,blue:0.12,alpha:0.86).setFill()
            UIBezierPath(roundedRect:r,cornerRadius:r.height/2).fill()
            UIColor(white:1,alpha:0.22).setStroke()
            let edge = UIBezierPath(roundedRect:r.insetBy(dx:1.5,dy:1.5),cornerRadius:r.height/2)
            edge.lineWidth = 2.5; edge.stroke()
            b.text(text,0.022,.semibold,0.98,in:r.insetBy(dx:24,dy:0))
        }
    }

    static func drawPc(_ title:String,cinema:Bool,gameMode:Bool,vrMode:Bool = false,vrDim:VRDimension = .off) -> CGContext? {
        paint(screenHalf) { b in
            let icons = ["apps":"square.grid.2x2.fill","up":"chevron.up","down":"chevron.down","right":"contextualmenu.and.cursorarrow","type":"keyboard","cinema":vrMode ? "view.3d" : "tv","close":"xmark"]
            for s in pc {
                if s.id == "gamepad" {
                    b.pill(s,color:gameMode ? UIColor(red:0.12,green:0.65,blue:0.38,alpha:0.92) : UIColor(white:1,alpha:0.14))
                    b.text(gameMode ? "Gamepad ON" : "Gamepad",0.017,.bold,1,in:b.box(s))
                } else if s.id == "vr360" {
                    let active = vrMode || vrDim != .off
                    b.pill(s,color:active ? UIColor(red:0.18,green:0.56,blue:0.96,alpha:0.90) : UIColor(white:1,alpha:0.13))
                    b.text(vrDim != .off ? vrDim.label : (vrMode ? "360° VR" : "360°"),0.0145,.bold,active ? 1 : 0.88,in:b.box(s))
                } else if let i = icons[s.id] {
                    b.button(s,i,on:(s.id == "cinema" && (cinema || vrMode)))
                }
            }
            let l = b.at(V2(-0.312,0.241))
            b.text(title,0.019,.semibold,0.95,in:CGRect(x:l.x,y:l.y,width:CGFloat(0.220)*b.scale,height:CGFloat(0.042)*b.scale),.left)
        }
    }

    static func drawPcHelp(_ lines:[String]) -> CGContext? {
        paint(screenView.h) { b in
            UIColor(red:0.05,green:0.07,blue:0.11,alpha:1).setFill(); b.ctx.fill(CGRect(x:0,y:0,width:b.ctx.width,height:b.ctx.height))
            b.icon("qrcode.viewfinder",0.078,at:b.at(V2(0,0.105)))
            for (i,l) in lines.enumerated() { b.text(l,i == 0 ? 0.032 : 0.023,i == 0 ? .bold : .medium,i == 0 ? 1 : 0.86,y:0.018-0.046*Float(i)) }
        }
    }

    static func drawKeyboard(_ typed:String,hint:String,layer:Int = 0,shifted:Bool = false) -> CGContext? {
        paint(keyHalf) { b in
            let at = b.at(V2(-0.040,0.126))
            b.text(typed.isEmpty ? hint : typed+"|",0.026,.medium,typed.isEmpty ? 0.62 : 1,in:CGRect(x:24,y:at.y-30,width:CGFloat(0.46)*b.scale,height:60),.left)
            let layout = layer == 1 ? pcKeys : keys
            let shortNames:[String:String] = [
                "WinTab":"Win+Tab","AltTab":"Alt+Tab","AltEnter":"Alt+Ent","AltF4":"Alt+F4",
                "CtrlA":"^A","CtrlC":"^C","CtrlV":"^V","CtrlZ":"^Z",
                "Left":"◀","Right":"▶","Up":"▲","Down":"▼",
                "VolDown":"Vol-","VolUp":"Vol+","PlayPause":"▶/❚❚","clear":"Clear"
            ]
            for s in layout {
                if s.id == "clear" {
                    b.pill(s,typed.isEmpty ? 0.08 : 0.24,round:0.7)
                    b.text("Clear",0.016,.semibold,typed.isEmpty ? 0.4 : 0.95,in:b.box(s))
                    continue
                }
                let isAccent = s.id == "go" || (s.id == "shift" && shifted) || (s.id == "fn" && layer == 1)
                b.pill(s,color:isAccent ? UIColor(red:0.22,green:0.50,blue:0.92,alpha:0.62) : UIColor(white:1,alpha:0.15),round:0.55)
                let r = b.box(s)
                switch s.id {
                case "erase": b.icon("delete.left.fill",0.022,at:CGPoint(x:r.midX,y:r.midY))
                case "close": b.icon("xmark",0.019,at:CGPoint(x:r.midX,y:r.midY))
                case "shift": b.icon(shifted ? "shift.fill" : "shift",0.021,at:CGPoint(x:r.midX,y:r.midY))
                case "go": b.text(layer == 1 ? "Enter" : "Go",0.020,.semibold,0.98,in:r)
                case "fn": b.text(layer == 1 ? "ABC" : "PC",0.018,.bold,0.98,in:r)
                case "space": b.text("space",0.019,.semibold,0.95,in:r)
                default:
                    let raw = shortNames[s.id] ?? (shifted && s.id.count == 1 ? s.id.uppercased() : s.id)
                    b.text(raw,raw.count > 2 ? 0.0155 : 0.025,.semibold,1,in:r)
                }
            }
        }
    }

    static func drawGames(playing:Bool,score:Int,left:Int,best:Int,streak:Int = 0,bestStreak:Int = 0) -> CGContext? {
        paint(gamesHalf) { b in
            b.text(playing ? "\(left)" : "Games",0.050,.bold,1,y:0.095)
            let mid = playing ? (streak >= 2 ? "Popped \(score)  ·  \(streak)× streak!" : "Popped \(score)") : "Bubble Pop: aim reticle & press ✕ or R2"
            let sub = best > 0 ? (bestStreak >= 2 ? "Best \(best)  ·  Best streak \(bestStreak)×" : "Best \(best)") : "You have one minute"
            b.text(mid,0.024,.medium,0.92,y:0.030)
            b.text(sub,0.021,.medium,0.72,y:-0.012)
            for s in games {
                if s.id == "close" { b.button(s,"xmark") } else if s.id == "world" {
                    b.pill(s,color:UIColor(red:0.14,green:0.56,blue:0.88,alpha:0.82))
                    b.text("360° World",0.021,.bold,1,in:b.box(s))
                } else {
                    b.pill(s,0.18)
                    b.text(s.id == "bubbles" ? (playing ? "Stop" : "Bubble Pop") : "Memory",0.022,.semibold,1,in:b.box(s))
                }
            }
        }
    }

    static let pictures = ["heart.fill","star.fill","moon.fill","bolt.fill","leaf.fill","flame.fill"]
    static let tints = [rgb(255,92,120),rgb(255,200,70),rgb(150,140,255),rgb(80,190,255),rgb(90,214,130),rgb(255,140,66)]
    static func drawMemory(_ m:Memory) -> CGContext? {
        paint(memoryHalf) { b in
            b.text(m.won ? "Done in \(m.moves) moves" : "Memory",0.034,.bold,1,y:0.166)
            for s in memory {
                if s.id == "close" { b.button(s,"xmark"); continue }
                if s.id == "new" { b.button(s,"arrow.clockwise"); continue }
                guard let i = Int(s.id.dropFirst(4)) else { continue }
                let r = b.box(s), up = m.open.contains(i) || m.done.contains(i)
                (up ? tints[m.cards[i]].withAlphaComponent(m.done.contains(i) ? 0.55 : 0.95) : UIColor(white:1,alpha:0.15)).setFill()
                UIBezierPath(roundedRect:r,cornerRadius:26).fill()
                if up { b.icon(pictures[m.cards[i]],0.044,at:CGPoint(x:r.midX,y:r.midY)) }
            }
        }
    }
}
