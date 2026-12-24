import CoreVideo
import MetalKit
import UIKit

/// Same order as `Uniforms` in Shaders.metal.
struct Uniforms {
    var display = SIMD4<Float>(), centers = SIMD4<Float>(), warp = SIMD4<Float>(), cam = SIMD4<Float>(0.7,0.95,0.5,0.5)
    var flags = SIMD4<Float>(), mood = SIMD4<Float>(0,1,0,0)
    var pc = SIMD4<Float>(), px = SIMD4<Float>(), py = SIMD4<Float>(), pn = SIMD4<Float>()
    var button = SIMD4<Float>(), bar = SIMD4<Float>(), state = SIMD4<Float>(), cursor = SIMD4<Float>()
    var handA = SIMD4<Float>(), handB = SIMD4<Float>(), tipsA = SIMD4<Float>(), tipsB = SIMD4<Float>(), palm = SIMD4<Float>()
}
struct Bone { var ab:SIMD4<Float>, r:SIMD4<Float> }

/// Where the picture of the room comes from: the live camera, or a test photo.
enum RoomPicture {
    case none
    case camera(CVPixelBuffer,depth:CVPixelBuffer?)
    case still(MTLTexture,MTLTexture)
}

final class Renderer {
    let device:MTLDevice
    private let queue:MTLCommandQueue
    private let draw:MTLRenderPipelineState
    private let shrink:MTLComputePipelineState, soften:MTLComputePipelineState, shape:MTLComputePipelineState
    private var cache:CVMetalTextureCache?
    private let slots = DispatchSemaphore(value:2)
    private let small:[MTLTexture], field:MTLTexture, blank:MTLTexture
    private var label:MTLTexture?, labelKey = ""

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let v = library.makeFunction(name:"fullVertex"), let f = library.makeFunction(name:"headset"),
              let a = library.makeFunction(name:"shrink"), let b = library.makeFunction(name:"soften"),
              let c = library.makeFunction(name:"handShape") else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = v; d.fragmentFunction = f
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        func texture(_ format:MTLPixelFormat,_ w:Int,_ h:Int) -> MTLTexture? {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            t.usage = [.shaderRead,.shaderWrite]
            t.storageMode = .private
            return device.makeTexture(descriptor:t)
        }
        guard let draw = try? device.makeRenderPipelineState(descriptor:d),
              let shrink = try? device.makeComputePipelineState(function:a),
              let soften = try? device.makeComputePipelineState(function:b),
              let shape = try? device.makeComputePipelineState(function:c),
              let one = texture(.rgba8Unorm,160,120), let two = texture(.rgba8Unorm,160,120),
              let field = texture(.rg16Float,384,288), let blank = texture(.r32Float,4,4) else { return nil }
        self.device = device; self.queue = queue; self.draw = draw
        self.shrink = shrink; self.soften = soften; self.shape = shape
        small = [one,two]; self.field = field; self.blank = blank
        CVMetalTextureCacheCreate(nil,nil,device,nil,&cache)
    }

    /// Text on the glass. Redrawn only when the words change.
    func write(title:String,line:String,status:String,button:String,half:V2) {
        let key = [title,line,status,button].joined(separator:"|")
        guard key != labelKey else { return }
        labelKey = key
        let scale = CGFloat(2000)                      // points per metre
        let w = Int(CGFloat(half.x*2)*scale), h = Int(CGFloat(half.y*2)*scale)
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.premultipliedFirst.rawValue) else { return }
        ctx.translateBy(x:0,y:CGFloat(h)); ctx.scaleBy(x:1,y:-1)
        UIGraphicsPushContext(ctx)
        func put(_ text:String,_ size:CGFloat,_ weight:UIFont.Weight,_ alpha:CGFloat,_ y:Float) {
            let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byTruncatingTail
            let font = UIFont.systemFont(ofSize:size,weight:weight)
            let s = NSAttributedString(string:text,attributes:[.font:font,.foregroundColor:UIColor(white:1,alpha:alpha),.paragraphStyle:style])
            let middle = CGFloat(half.y-y)*scale
            s.draw(in:CGRect(x:40,y:middle-font.lineHeight/2,width:CGFloat(w)-80,height:font.lineHeight*1.1))
        }
        put(title,104,.bold,1,0.108)
        put(line,62,.medium,0.92,0.040)
        put(status,54,.medium,0.80,-0.014)
        put(button,68,.semibold,1,Panel.button.center.y)
        UIGraphicsPopContext()
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:true)
        d.usage = .shaderRead
        guard let data = ctx.data, let texture = device.makeTexture(descriptor:d) else { return }
        texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:data,bytesPerRow:w*4)
        if let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() {
            blit.generateMipmaps(for:texture); blit.endEncoding(); command.commit()
        }
        label = texture
    }

    private func wrap(_ image:CVPixelBuffer,_ format:MTLPixelFormat,_ plane:Int,_ keep:inout [CVMetalTexture]) -> MTLTexture? {
        guard let cache else { return nil }
        let planar = CVPixelBufferIsPlanar(image)
        let w = planar ? CVPixelBufferGetWidthOfPlane(image,plane) : CVPixelBufferGetWidth(image)
        let h = planar ? CVPixelBufferGetHeightOfPlane(image,plane) : CVPixelBufferGetHeight(image)
        var out:CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil,cache,image,nil,format,w,h,plane,&out) == kCVReturnSuccess,
              let out else { return nil }
        keep.append(out)
        return CVMetalTextureGetTexture(out)
    }

    /// Never waits. When the graphics chip is still busy this picture is skipped.
    func render(_ view:MTKView,_ u:Uniforms,_ picture:RoomPicture,_ bones:[[Bone]]) -> Bool {
        guard slots.wait(timeout:.now()) == .success else { return false }
        var sent = false
        defer { if !sent { slots.signal() } }
        var u = u, keep:[CVMetalTexture] = []
        var y:MTLTexture?, c:MTLTexture?, z:MTLTexture?
        switch picture {
        case .none: break
        case let .still(a,b): y = a; c = b
        case let .camera(image,depth):
            y = wrap(image,.r8Unorm,0,&keep); c = wrap(image,.rg8Unorm,1,&keep)
            if let depth { z = wrap(depth,.r32Float,0,&keep) }
        }
        u.flags.y = y != nil && c != nil ? 1 : 0
        u.flags.z = z != nil ? 1 : 0
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let command = queue.makeCommandBuffer() else { return false }

        if let e = command.makeComputeCommandEncoder() {
            func run(_ state:MTLComputePipelineState,_ t:MTLTexture) {
                e.setComputePipelineState(state)
                // Every size used here divides by eight, so whole groups always fit.
                e.dispatchThreadgroups(MTLSize(width:t.width/8,height:t.height/8,depth:1),
                                       threadsPerThreadgroup:MTLSize(width:8,height:8,depth:1))
            }
            if let y, let c {
                e.setTexture(y,index:0); e.setTexture(c,index:1); e.setTexture(small[0],index:2)
                run(shrink,small[0])
                for i in 0..<4 {
                    var way:SIMD2<Float> = i%2 == 0 ? SIMD2(1,0) : SIMD2(0,1)
                    e.setTexture(small[i%2],index:0); e.setTexture(small[1-i%2],index:1)
                    e.setBytes(&way,length:MemoryLayout<SIMD2<Float>>.stride,index:0)
                    run(soften,small[1-i%2])
                }
            }
            let all = bones.flatMap { $0 }
            if !all.isEmpty {
                var count = SIMD4<UInt32>(UInt32(bones[0].count),UInt32(bones.count > 1 ? bones[1].count : 0),0,0)
                e.setBytes(all,length:MemoryLayout<Bone>.stride*all.count,index:0)
                e.setBytes(&count,length:MemoryLayout<SIMD4<UInt32>>.stride,index:1)
                e.setTexture(field,index:0)
                run(shape,field)
            }
            e.endEncoding()
        }
        guard let e = command.makeRenderCommandEncoder(descriptor:pass) else { command.commit(); return false }
        e.setRenderPipelineState(draw)
        e.setFragmentBytes(&u,length:MemoryLayout<Uniforms>.stride,index:0)
        e.setFragmentTexture(y ?? blank,index:0); e.setFragmentTexture(c ?? blank,index:1)
        e.setFragmentTexture(small[0],index:2); e.setFragmentTexture(label ?? blank,index:3)
        e.setFragmentTexture(field,index:4); e.setFragmentTexture(z ?? blank,index:5)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        e.endEncoding()
        command.present(drawable)
        let slots = slots
        command.addCompletedHandler { _ in _ = keep; slots.signal() }
        sent = true
        command.commit()
        return true
    }

    /// Splits a test photo into the same two planes the camera delivers.
    func still(_ image:CGImage) -> RoomPicture {
        let w = image.width/2*2, h = image.height/2*2
        var px = [UInt8](repeating:0,count:w*h*4)
        guard let ctx = CGContext(data:&px,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return .none }
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        var luma = [UInt8](repeating:0,count:w*h), chroma = [UInt8](repeating:0,count:w*h/2)
        for y in 0..<h { for x in 0..<w {
            let i = (y*w+x)*4, r = Float(px[i]), g = Float(px[i+1]), b = Float(px[i+2])
            let l = 0.299*r+0.587*g+0.114*b
            luma[y*w+x] = UInt8(max(0,min(255,l)))
            if x%2 == 0 && y%2 == 0 {
                chroma[y/2*w+x] = UInt8(max(0,min(255,(b-l)/1.772+128)))
                chroma[y/2*w+x+1] = UInt8(max(0,min(255,(r-l)/1.402+128)))
            }
        } }
        func make(_ f:MTLPixelFormat,_ w:Int,_ h:Int,_ d:[UInt8],_ row:Int) -> MTLTexture? {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:f,width:w,height:h,mipmapped:false)
            let out = device.makeTexture(descriptor:t)
            out?.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:d,bytesPerRow:row)
            return out
        }
        guard let a = make(.r8Unorm,w,h,luma,w), let b = make(.rg8Unorm,w/2,h/2,chroma,w) else { return .none }
        return .still(a,b)
    }
}
