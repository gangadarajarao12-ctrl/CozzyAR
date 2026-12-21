import UIKit
import MetalKit
import CoreVideo
import ARKit

struct RenderError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
final class Renderer {
    static let backdrop: UIImage? = Bundle.main.path(forResource:"Orbit",ofType:"png").flatMap { UIImage(contentsOfFile:$0) }
    let gpu: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let hands:HandRenderer
    var textures: [MTLTexture]
    var cache: CVMetalTextureCache?
    private let slots = DispatchSemaphore(value:2)
    private var filmRef: CVMetalTexture?
    private var refs: [CVMetalTexture] = []
    private var didRender = false

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let url = Bundle.main.url(forResource:"Scene.metal",withExtension:"txt"),
              let image = Self.backdrop?.cgImage else {
            throw RenderError(message:"Metal or the orbital environment is unavailable.")
        }
        self.queue = queue
        gpu = device
        let compile = MTLCompileOptions()
        compile.fastMathEnabled = false
        let library = try device.makeLibrary(source: String(contentsOf:url,encoding:.utf8),options:compile)
        hands = try HandRenderer(device,library)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name:"orbitVertex")
        desc.fragmentFunction = library.makeFunction(name:"orbitPixel")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor:desc)
        let sky = try MTKTextureLoader(device:device).newTexture(cgImage:image,options:[.SRGB:false])
        textures = Array(repeating:sky,count:13)
        guard CVMetalTextureCacheCreate(nil,nil,device,nil,&cache) == kCVReturnSuccess else {
            throw RenderError(message:"Video texture cache unavailable.")
        }
        if let photo = Self.backdrop {
            setImage(photo,0)
            reset()
        }
    }
    var presented:((Double)->Void)?
    var skipped = 0
    private var menus = [Surface:MTLTexture]()
    func setPanel(_ ui:Workspace) {
        let key = ui.surface
        if let cached = menus[key] { textures[9] = cached; return }
        let old = textures[9]
        setImage(Glass.panel(ui),9)
        if (key == .ring || key == .more) && old !== textures[9] { menus[key] = textures[9] }
    }
    func reset() {
        menus.removeAll()
        presented = nil
        skipped = 0
        for i in 1...12 { textures[i] = textures[0] }
        filmRef = nil
        refs.removeAll()
        if let cache { CVMetalTextureCacheFlush(cache,0) }
    }
    func setImage(_ image: UIImage, _ slot: Int) {
        guard let cg = image.cgImage else { return }
        let w = cg.width, h = cg.height
        let settings = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:w,height:h,mipmapped:false)
        settings.usage = .shaderRead
        guard let t = gpu.makeTexture(descriptor:settings),
              let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
        if let bytes = ctx.data {
            t.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:bytes,bytesPerRow:w*4)
            textures[slot] = t
        }
    }
    @discardableResult
    func use(_ pixel: CVPixelBuffer, _ slot: Int, _ format: MTLPixelFormat, _ plane: Int = 0) -> Bool {
        guard let cache else { return false }
        let flat = !CVPixelBufferIsPlanar(pixel)
        let w = flat ? CVPixelBufferGetWidth(pixel) : CVPixelBufferGetWidthOfPlane(pixel,plane)
        let h = flat ? CVPixelBufferGetHeight(pixel) : CVPixelBufferGetHeightOfPlane(pixel,plane)
        var bridge: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(nil,cache,pixel,nil,format,w,h,plane,&bridge)
        guard status == kCVReturnSuccess, let cv = bridge, let tex = CVMetalTextureGetTexture(cv) else { return false }
        if slot == 1 { filmRef = cv } else { refs.append(cv) }
        textures[slot] = tex
        return true
    }
    func setCamera(_ pixel: CVPixelBuffer) -> Bool {
        // Drop the draw if either plane fails. Never show a mismatched pair.
        guard CVPixelBufferGetPlaneCount(pixel) == 2,
              use(pixel,4,.r8Unorm), use(pixel,5,.rg8Unorm,1) else {
            refs.removeAll(keepingCapacity:true)
            return false
        }
        return true
    }
    func draw(_ view: MTKView, _ values: [SIMD4<Float>]) {
        defer { refs.removeAll(keepingCapacity:true) }
        guard slots.wait(timeout:.now()) == .success else { skipped += 1; return }
        guard let buffer = queue.makeCommandBuffer() else { slots.signal(); return }
        if !hands.segments.isEmpty {
            hands.encode(buffer)
            textures[11] = hands.color
        }
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,let encoder = buffer.makeRenderCommandEncoder(descriptor:pass) else {
            slots.signal()
            return
        }
        encoder.setRenderPipelineState(pipeline)
        values.withUnsafeBufferPointer { v in
            if let ptr = v.baseAddress {
                encoder.setFragmentBytes(ptr,length:v.count*MemoryLayout<SIMD4<Float>>.stride,index:0)
            }
        }
        for (i,t) in textures.enumerated() { encoder.setFragmentTexture(t,index:i) }
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        encoder.endEncoding()
        let hold = refs + [filmRef].compactMap { $0 }
        #if targetEnvironment(simulator)
        if !didRender {
            didRender = true
            let w = drawable.texture.width, h = drawable.texture.height
            let stride = ((w*4+255)/256)*256
            let pixels = gpu.makeBuffer(length:stride*h,options:.storageModeShared)
            if let pixels, let blit = buffer.makeBlitCommandEncoder() {
                blit.copy(from:drawable.texture,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),sourceSize:MTLSize(width:w,height:h,depth:1),to:pixels,destinationOffset:0,destinationBytesPerRow:stride,destinationBytesPerImage:stride*h)
                blit.endEncoding()
            }
            buffer.addCompletedHandler { result in
                let url = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("render-state")
                var message = result.status == .completed ? "rendered" : (result.error?.localizedDescription ?? "failed")
                message += "\n\(w)x\(h) " + String(describing:values)
                if let pixels {
                    let bytes = pixels.contents().assumingMemoryBound(to:UInt8.self)
                    var colored = 0
                    for y in 0..<h {
                        for x in 0..<w {
                            let i = y*stride+4*x
                            if abs(Int(bytes[i])-Int(bytes[i+2])) > 15 { colored += 1 }
                        }
                    }
                    message += "\ncolored=\(colored)"
                    if colored > w*h/20 { message += " verified" }
                    if let ctx = CGContext(data:pixels.contents(),width:w,height:h,bitsPerComponent:8,bytesPerRow:stride,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),let cg = ctx.makeImage() {
                        try? UIImage(cgImage:cg).pngData()?.write(to:url.deletingLastPathComponent().appendingPathComponent("raw.png"))
                    }
                }
                try? message.write(to:url,atomically:true,encoding:.utf8)
            }
        }
        #else
        // The simulator SDK has no presentation timestamp callback.
        if let callback = presented {
            drawable.addPresentedHandler { shown in
                let time = shown.presentedTime
                DispatchQueue.main.async { callback(time) }
            }
        }
        #endif
        buffer.present(drawable)
        buffer.addCompletedHandler { [slots,hold] _ in
            withExtendedLifetime(hold) { _ = slots.signal() }
        }
        buffer.commit()
    }
}

enum Glass {
    static func draw(_ size: CGSize, _ body: () -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size:size,format:format).image { _ in body() }
    }
    static func plate(_ rect: CGRect, _ radius: CGFloat, _ fill: UIColor) {
        let path = UIBezierPath(roundedRect:rect.insetBy(dx:2,dy:2),cornerRadius:radius)
        fill.setFill()
        path.fill()
        UIColor.white.withAlphaComponent(0.28).setStroke()
        path.lineWidth = 2
        path.stroke()
    }
    static func text(_ text: String, _ rect: CGRect, _ size: CGFloat, _ color: UIColor = .white) {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(with:rect,options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine],
            attributes:[.font:UIFont.systemFont(ofSize:size,weight:.semibold),.foregroundColor:color,.paragraphStyle:p],context:nil)
    }
    static let ink = UIColor(red:0.026,green:0.061,blue:0.13,alpha:0.88)
    static func dock(_ actions:[Action], _ selected:Int?) -> UIImage {
        let size = CGSize(width:CGFloat(actions.count)*164,height:192)
        return draw(size) {
            plate(CGRect(origin:.zero,size:size),65,ink)
            for (idx,item) in actions.enumerated() {
                let x = CGFloat(idx*164)
                let on = idx == selected
                let tint: UIColor = on ? ink : .white
                if on { plate(CGRect(x:x+6,y:10,width:152,height:172),53,.white) }
                let glyph = UIImage(systemName:item.icon,withConfiguration:UIImage.SymbolConfiguration(pointSize:53,weight:.medium))
                if let icon = glyph?.withTintColor(tint,renderingMode:.alwaysOriginal) {
                    icon.draw(at:CGPoint(x:x+82-icon.size.width/2,y:74-icon.size.height/2))
                }
                text(item.rawValue,CGRect(x:x+3,y:119,width:158,height:46),26,tint)
            }
        }
    }
    static func status(_ message:String) -> UIImage {
        draw(CGSize(width:900,height:112)) {
            plate(CGRect(x:0,y:0,width:900,height:112),55,ink)
            text(message,CGRect(x:20,y:27,width:860,height:66),47,.systemMint)
        }
    }
    static func tile(_ title:String,_ line:String,_ detail:String) -> UIImage {
        draw(CGSize(width:686,height:426)) {
            plate(CGRect(x:0,y:0,width:686,height:426),43,ink)
            text(title.uppercased(),CGRect(x:25,y:62,width:636,height:62),31,.systemMint)
            text(line,CGRect(x:20,y:148,width:646,height:119),75)
            text(detail,CGRect(x:30,y:293,width:626,height:100),30)
        }
    }
    static func captions(_ phrase:String) -> UIImage {
        draw(CGSize(width:1260,height:184)) {
            plate(CGRect(x:0,y:0,width:1260,height:184),22,UIColor.black.withAlphaComponent(0.78))
            text(phrase,CGRect(x:22,y:20,width:1216,height:151),48)
        }
    }
    static func memo(_ note:String) -> UIImage {
        draw(CGSize(width:760,height:580)) {
            plate(CGRect(x:0,y:0,width:760,height:580),48,ink)
            text("NOTES   /   COZZY AR",CGRect(x:25,y:47,width:710,height:55),32,.systemMint)
            text(note,CGRect(x:45,y:130,width:670,height:405),40)
        }
    }
}

