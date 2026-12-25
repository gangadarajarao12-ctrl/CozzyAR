import ARKit
import Vision

extension Pose {
    init(_ m:simd_float4x4) {
        func v(_ c:SIMD4<Float>) -> V3 { V3(c.x,c.y,c.z) }
        self.init(x:v(m.columns.0),y:v(m.columns.1),z:v(m.columns.2),p:v(m.columns.3))
    }
    var matrix:simd_float4x4 { simd_float4x4(SIMD4(x,0),SIMD4(y,0),SIMD4(z,0),SIMD4(p,1)) }
}

/// Focal lengths and centre relative to the picture size.
func calibration(_ camera:ARCamera) -> SIMD4<Float> {
    let k = camera.intrinsics, w = Float(camera.imageResolution.width), h = Float(camera.imageResolution.height)
    return SIMD4(k.columns.0.x/w,k.columns.1.y/h,k.columns.2.x/w,k.columns.2.y/h)
}

private struct QRFrame: @unchecked Sendable { let image:CVPixelBuffer }

/// Lightweight QR-only scanner, strictly idle except when My PC is unpaired.
final class QREye: @unchecked Sendable {
    private let queue = DispatchQueue(label:"cozzy.qr",qos:.utility)
    private let lock = NSLock()
    private var busy = false, last = 0.0
    private var seen:((String)->Void)?

    var code:((String)->Void)? {
        get { lock.lock(); defer { lock.unlock() }; return seen }
        set { lock.lock(); seen = newValue; lock.unlock() }
    }

    func reset() { lock.lock(); last = 0; lock.unlock() }

    func offer(_ frame:ARFrame) {
        lock.lock()
        let callback = seen
        let t = frame.timestamp
        guard let callback, !busy, t - last >= 0.25 else { lock.unlock(); return }
        busy = true
        last = t
        lock.unlock()

        let pic = QRFrame(image:frame.capturedImage)
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            autoreleasepool {
                do {
                    let req = VNDetectBarcodesRequest()
                    req.symbologies = [.qr]
                    try VNImageRequestHandler(cvPixelBuffer:pic.image,orientation:.up,options:[:]).perform([req])
                    if let text = req.results?.compactMap(\.payloadStringValue).first(where:{ $0.split(separator:"|").count == 3 }) {
                        DispatchQueue.main.async { callback(text) }
                    }
                } catch {}
            }
        }
    }
}
