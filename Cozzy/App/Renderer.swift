import CoreVideo
import MetalKit
import UIKit

/// Same order as Shaders.metal.
struct PanelData {
    var pc = SIMD4<Float>(), px = SIMD4<Float>(), py = SIMD4<Float>(), pn = SIMD4<Float>(), spot = SIMD4<Float>()
    var state = SIMD4<Float>(), cursor = SIMD4<Float>(), look = SIMD4<Float>(), view = SIMD4<Float>(), bar = SIMD4<Float>()
}
struct OrbData { var at = SIMD4<Float>(), tint = SIMD4<Float>() }
struct Uniforms {
    var display = SIMD4<Float>(), centers = SIMD4<Float>(), warp = SIMD4<Float>(), cam = SIMD4<Float>(0.7,0.95,0.5,0.5)
    var flags = SIMD4<Float>(), mood = SIMD4<Float>(0,1,0,0)
    var handA = SIMD4<Float>(), handB = SIMD4<Float>(), tipsA = SIMD4<Float>(), tipsB = SIMD4<Float>(), palm = SIMD4<Float>()
}
struct Bone { var ab:SIMD4<Float>, r:SIMD4<Float> }
/// One window ready to draw.
struct Sheet { var data:PanelData, label:MTLTexture?, media:MTLTexture? }

/// Where the picture of the room comes from: the live camera, or a test photo.
enum RoomPicture {
    case none
    case camera(CVPixelBuffer,depth:CVPixelBuffer?)
    case still(MTLTexture,MTLTexture)
}

private final class KeptTextures: @unchecked Sendable {
    let items:[CVMetalTexture]
    init(_ items:[CVMetalTexture]) { self.items = items }
}

@MainActor final class Renderer {
    let device:MTLDevice
    private let queue:MTLCommandQueue
    private let draw:MTLRenderPipelineState
    private let shrink:MTLComputePipelineState, soften:MTLComputePipelineState, shape:MTLComputePipelineState
    private var cache:CVMetalTextureCache?
    private var held:[CVMetalTexture] = []
    private let slots = DispatchSemaphore(value:2)
    private let small:[MTLTexture], field:MTLTexture, blank:MTLTexture, empty:MTLTexture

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
        func zero(_ format:MTLPixelFormat,_ w:Int,_ h:Int,_ bpp:Int) -> MTLTexture? {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            t.usage = .shaderRead
            guard let tex = device.makeTexture(descriptor:t) else { return nil }
            let zeros = [UInt8](repeating:0,count:w*h*bpp)
            tex.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:zeros,bytesPerRow:w*bpp)
            return tex
        }
        guard let draw = try? device.makeRenderPipelineState(descriptor:d),
              let shrink = try? device.makeComputePipelineState(function:a),
              let soften = try? device.makeComputePipelineState(function:b),
              let shape = try? device.makeComputePipelineState(function:c),
              let one = texture(.rgba8Unorm,160,120), let two = texture(.rgba8Unorm,160,120),
              let field = texture(.rg16Float,384,288), let blank = zero(.r32Float,4,4,4),
              let empty = zero(.rgba8Unorm,4,4,4) else { return nil }
        self.device = device; self.queue = queue; self.draw = draw
        self.shrink = shrink; self.soften = soften; self.shape = shape
        small = [one,two]; self.field = field; self.blank = blank; self.empty = empty
        CVMetalTextureCacheCreate(nil,nil,device,nil,&cache)
    }

    /// Uploads a finished drawing with smaller copies for distance.
    func upload(_ image:CGContext) -> MTLTexture? {
        let w = image.width, h = image.height
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:true)
        d.usage = .shaderRead
        guard let data = image.data, let texture = device.makeTexture(descriptor:d) else { return nil }
        texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:data,bytesPerRow:image.bytesPerRow)
        if let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() {
            blit.generateMipmaps(for:texture); blit.endEncoding(); command.commit()
        }
        return texture
    }
    static func canvas(_ w:Int,_ h:Int) -> CGContext? {
        CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.premultipliedFirst.rawValue)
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

    /// A PC picture. Kept until the graphics chip has finished with it.
    func wrap(_ image:CVPixelBuffer) -> MTLTexture? { wrap(image,.bgra8Unorm,0,&held) }

    /// Never waits. When the graphics chip is still busy this picture is skipped.
    func render(_ view:MTKView,_ u:Uniforms,_ sheets:[Sheet],_ orbs:[OrbData],_ picture:RoomPicture,_ bones:[[Bone]],together:Bool) -> Bool {
        guard slots.wait(timeout:.now()) == .success else { held = []; return false }
        var sent = false
        defer { if !sent { slots.signal() } }
        var u = u, keep = held
        held = []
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
        u.mood.z = Float(sheets.count); u.mood.w = Float(orbs.count)
        var bytes = Data(bytes:&u,count:MemoryLayout<Uniforms>.stride)
        var panels = sheets.map(\.data)+Array(repeating:PanelData(),count:max(0,10-sheets.count))
        var balls = orbs+Array(repeating:OrbData(),count:max(0,8-orbs.count))
        bytes.append(Data(bytes:&panels,count:MemoryLayout<PanelData>.stride*10))
        bytes.append(Data(bytes:&balls,count:MemoryLayout<OrbData>.stride*8))
        bytes.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!,length:$0.count,index:0) }
        e.setFragmentTexture(y ?? empty,index:0); e.setFragmentTexture(c ?? empty,index:1)
        e.setFragmentTexture(small[0],index:2)
        for i in 0..<10 {
            e.setFragmentTexture((i < sheets.count ? sheets[i].label : nil) ?? empty,index:6+i)
            e.setFragmentTexture((i < sheets.count ? sheets[i].media : nil) ?? empty,index:16+i)
        }
        e.setFragmentTexture(field,index:4); e.setFragmentTexture(z ?? blank,index:5)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        e.endEncoding()
        if !together { command.present(drawable) }
        let slots = slots
        let kept = KeptTextures(keep)
        command.addCompletedHandler { @Sendable _ in _ = kept; slots.signal() }
        sent = true
        command.commit()
        // Shows this picture in the same instant as the live website moves underneath it.
        if together { command.waitUntilScheduled(); drawable.present() }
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
