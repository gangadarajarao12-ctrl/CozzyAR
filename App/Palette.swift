import UIKit
import simd

extension Glass {
    static let hues: [UIColor] = [
        .systemMint,.systemOrange,.systemPink,.systemCyan,.systemYellow,.systemIndigo,
        .systemRed,.systemOrange,.systemTeal,.systemPurple
    ]
    // One texture for both eyes. Positive Y points up in the lounge.
    static func canvas(_ point:Point2, _ side:CGFloat, _ span:CGFloat) -> CGPoint {
        CGPoint(x:side*(0.5+CGFloat(point.x)/span),y:side*(0.5-CGFloat(point.y)/span))
    }
    static func skeleton(_ samples:[HandSample]) -> UIImage {
        draw(CGSize(width:768,height:768)) {
            for (i,hand) in samples.enumerated() {
                let color:UIColor = i == 0 ? .systemMint : .systemOrange
                let joints = hand.joints.map { $0.map { canvas($0,768,1.8) } }
                let path = UIBezierPath()
                for j in 1..<21 {
                    let parent = (j-1)%4 == 0 ? 0 : j-1
                    if let a = joints[parent], let b = joints[j] {
                        path.move(to:a)
                        path.addLine(to:b)
                    }
                }
                for j in [5,9,13] {
                    if let a = joints[j], let b = joints[j+4] { path.move(to:a); path.addLine(to:b) }
                }
                path.lineCapStyle = .round
                UIColor.black.withAlphaComponent(0.42).setStroke()
                path.lineWidth = 5
                path.stroke()
                color.withAlphaComponent(0.8).setStroke()
                path.lineWidth = 2.3
                path.stroke()
                UIColor.white.setFill()
                for p in joints.compactMap({$0}) {
                    UIBezierPath(ovalIn:CGRect(x:p.x-2.5,y:p.y-2.5,width:5,height:5)).fill()
                }
            }
        }
    }
    static func sketch(_ lines:[Stroke]) -> UIImage {
        draw(CGSize(width:1024,height:1024)) {
            for line in lines {
                guard let start = line.path.first else { continue }
                let path = UIBezierPath()
                let p = canvas(start,1024,1.8)
                path.move(to:p)
                path.addLine(to:CGPoint(x:p.x+0.1,y:p.y))
                for v in line.path.dropFirst() { path.addLine(to:canvas(v,1024,1.8)) }
                path.lineWidth = 6
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                hues[line.color].setStroke()
                path.stroke()
            }
        }
    }
    static func panel(_ ui:Workspace) -> UIImage {
        let size = CGSize(width:1200,height:1200)
        return draw(size) {
            let dim = UIColor(red:0.023,green:0.051,blue:0.11,alpha:0.96)
            func heading(_ s:String,_ y:CGFloat,_ font:CGFloat = 36) {
                text(s,CGRect(x:110,y:y,width:980,height:font*1.5),font,.white)
            }
            switch ui.surface {
            case .ring,.more:
                let outline = UIBezierPath(ovalIn:CGRect(x:274,y:274,width:652,height:652))
                UIColor.white.withAlphaComponent(0.25).setStroke()
                outline.lineWidth = 2
                outline.stroke()
                plate(CGRect(x:469,y:425,width:262,height:63),31,dim)
                heading(ui.surface == .ring ? "COZZY   /   APPS" : "MORE",438,28)
            case .keyboard:
                plate(CGRect(x:75,y:235,width:1050,height:690),65,dim)
                heading("QUICK NOTE    /    \(ui.note.count) OF 180",263,27)
                heading(ui.note.isEmpty ? "Point and pinch to type" : String(ui.note.suffix(32)),334,45)
            case .theater:
                plate(CGRect(x:107,y:220,width:986,height:735),72,dim)
                heading("CINEMA    /    \(ui.sceneName.uppercased())",275)
                heading("Sunset \(Int(ui.layout.immersive * 100))%     ·     Auto dim \(ui.layout.dim ? "on" : "off")",527,35)
                heading("Less and More blend the sunset into the scene",732,28)
            case .game,.ink,.solid:
                plate(CGRect(x:199,y:190,width:802,height:86),42,dim)
                let g = ui.round
                let score = g.remaining > 0 ? "\(g.remaining)s" : "Complete"
                let title = g.beat ? "PINCH RUSH" : "STAR POP"
                if ui.surface == .game { heading("\(title)    /    \(g.points) hits    ·    \(score)",210,36) }
                if ui.surface == .ink { heading("AIR INK    /    Pinch and draw",210,36) }
                if ui.surface == .solid { heading("OBJECTS    /    Drag to rotate",210,36) }
            case .gallery:
                let count = ui.photos.count
                let first = max(0,min(ui.photoIndex-2,count-5))
                let shown = min(5,count)
                for i in 0..<shown {
                    let x = 600 + (CGFloat(i)-CGFloat(shown-1)*0.5)*123
                    let r = CGRect(x:x-57,y:827,width:114,height:68)
                    plate(r,14,first+i == ui.photoIndex ? .systemMint : dim)
                    ui.photos[first+i].draw(in:r.insetBy(dx:6,dy:6))
                }
            case .none: break
            }
            for (i,key) in ui.keys.enumerated() {
                let at = canvas(key.center,1200,1.2)
                let dx = CGFloat(key.half.x)*1000, dy = CGFloat(key.half.y)*1000
                let rect = CGRect(x:at.x-dx,y:at.y-dy,width:2*dx,height:2*dy)
                let hover = ui.highlight == i
                let foreground: UIColor = hover ? dim : .white
                let accent = key.label == "Color" ? hues[ui.pen] : hues[i % hues.count]
                if key.round {
                    let circle = UIBezierPath(ovalIn:rect)
                    (hover ? UIColor.white : dim).setFill()
                    circle.fill()
                    (hover ? UIColor.white : accent.withAlphaComponent(0.85)).setStroke()
                    circle.lineWidth = hover ? 6 : 3
                    circle.stroke()
                    let config = UIImage.SymbolConfiguration(pointSize:52,weight:.semibold)
                    if let icon = UIImage(systemName:key.icon,withConfiguration:config)?.withTintColor(hover ? dim : accent,renderingMode:.alwaysOriginal) {
                        icon.draw(at:CGPoint(x:at.x-icon.size.width/2,y:at.y-15-icon.size.height/2))
                    }
                    text(key.label,CGRect(x:rect.minX,y:at.y+24,width:rect.width,height:44),30,foreground)
                } else {
                    let fill = UIColor(red:0.09,green:0.15,blue:0.24,alpha:0.97)
                    plate(rect,24,hover ? .white : fill)
                    let font:CGFloat = key.label.count == 1 ? 45 : (key.label.count >= 6 ? 31 : 35)
                    text(key.label,CGRect(x:rect.minX,y:at.y-font*0.62,width:rect.width,height:font*1.4),font,key.label == "Color" && !hover ? accent : foreground)
                }
            }
        }
    }
}
