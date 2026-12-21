import MetalKit
import simd

// Render tapered bones and the palm as lit, overlapping capsule impostors.
// Depth is inferred from the projected finger lengths, never measured or used
// to decide what a hand selected. Both eyes use the existing calibrated rays.
final class HandRenderer {
    let pipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let color: MTLTexture
    let z: MTLTexture
    var segments = [SIMD4<Float>]()
    init(_ gpu:MTLDevice,_ lib:MTLLibrary) throws {
        let spec = MTLRenderPipelineDescriptor()
        spec.vertexFunction = lib.makeFunction(name:"handVertex")
        spec.fragmentFunction = lib.makeFunction(name:"handPixel")
        spec.colorAttachments[0].pixelFormat = .bgra8Unorm
        spec.depthAttachmentPixelFormat = .depth32Float
        pipeline = try gpu.makeRenderPipelineState(descriptor:spec)
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .greater
        test.isDepthWriteEnabled = true
        func target(_ format:MTLPixelFormat) -> MTLTexture? {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:672,height:672,mipmapped:false)
            t.storageMode = .private
            t.usage = [.shaderRead,.renderTarget]
            return gpu.makeTexture(descriptor:t)
        }
        guard let state = gpu.makeDepthStencilState(descriptor:test),
              let image = target(.bgra8Unorm),let buffer = target(.depth32Float) else {
            throw RenderError(message:"Could not allocate hand surfaces.")
        }
        depth = state
        color = image
        z = buffer
        segments.reserveCapacity(200)
    }
    func add(_ pose:HandMotion, _ pinch:Bool, _ amount:Float, _ wire:Bool) {
        let alpha = pose.alpha*amount
        let points = pose.rendered
        guard alpha > 0, let w = points[0], let m = points[9] ?? points[5] ?? points[13] ?? points[17] else { return }
        let span = min(Float(0.36),max(Float(0.045),simd_distance(w,m)))
        let side = (points[17] ?? m)-(points[5] ?? m)
        let wrist = w + (m-w)*0.13
        func bone(_ a:Point2, _ b:Point2, _ radius:Float, _ taper:Float, _ lift:Float,_ kind:Float) {
            segments.append(SIMD4(a.x,a.y,b.x,b.y))
            segments.append(SIMD4(wire ? 0.0036 : radius*span,taper,lift,alpha))
            segments.append(SIMD4(kind,pinch ? 1:0,wire ? 1:0,span))
        }
        for digit in 0...4 {
            let base = 1+digit*4
            if let root = points[base] {
                let from = wrist+side*(Float(digit)-2.5)*0.155
                bone(from,root,digit == 0 ? 0.16 : 0.176,0.77,0,0)
            }
            var bend:Float = 0
            for j in 1...3 {
                guard let a = points[base+j-1],let b = points[base+j] else { continue }
                let ratio = simd_distance(a,b)/span
                bend += max(0,0.25-ratio)*0.12
                let width:Float = (digit == 0 ? 0.141 : (digit == 4 ? 0.087 : 0.11))-Float(j-1)*0.012
                bone(a,b,width,0.88,bend+0.012, j == 3 ? Float(digit+1) : 0)
            }
        }
        if !wire {
            bone(wrist,m-(m-w)*0.29,0.306,1.13,0.007,0)
            if let i = points[5], let p = points[17] { bone(i,p,0.132,0.88,0,0) }
        }
    }
    func encode(_ buffer:MTLCommandBuffer) {
        guard !segments.isEmpty else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = z
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 0
        pass.depthAttachment.storeAction = .dontCare
        guard let e = buffer.makeRenderCommandEncoder(descriptor:pass) else { return }
        e.setRenderPipelineState(pipeline)
        e.setDepthStencilState(depth)
        segments.withUnsafeBufferPointer { b in
            if let ptr = b.baseAddress {
                e.setVertexBytes(ptr,length:b.count*MemoryLayout<SIMD4<Float>>.stride,index:0)
            }
        }
        e.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:segments.count/3)
        e.endEncoding()
    }
}
