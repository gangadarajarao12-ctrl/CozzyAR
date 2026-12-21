import UIKit
import AVFoundation
import CryptoKit
import Security
import simd

// The PC explicitly opts into input or VR for one session. Trust only the ephemeral host certificate paired out of band.
final class DesktopLink: NSObject, URLSessionDelegate, @unchecked Sendable {
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var pin = ""
    private var pending: CVPixelBuffer?
    var decodeTimes = Timings()
    var skips = 0
    static func decodeJPEG(_ data:Data) -> CVPixelBuffer? {
        guard let cg = UIImage(data:data)?.cgImage else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, w <= 8192, h <= 4320, w*h <= 12000000 else { return nil }
        var pixels:CVPixelBuffer?
        let attrs:[String:Any] = [kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any],
                                  kCVPixelBufferMetalCompatibilityKey as String:true]
        guard CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,attrs as CFDictionary,&pixels) == kCVReturnSuccess,
              let pixels, CVPixelBufferLockBaseAddress(pixels,[]) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels,[]) }
        let layout = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let base = CVPixelBufferGetBaseAddress(pixels),
              let context = CGContext(data:base,width:w,height:h,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(pixels),
                                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:layout) else { return nil }
        context.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
        return pixels
    }
    private var audio: DesktopAudio?
    var audioPlaying: Bool { audio?.engine.isRunning == true }
    private var soundError = false
    var aspect:Float = 16.0/9
    var last = 0.0
    private(set) var control = false, vr = false
    private var previousPose = -10.0
    private var sending = false
    func key(_ label:String) {
        guard control else { return }
        task?.send(.string("key:"+label)) { _ in }
    }
    func command(_ name:String,at p:SIMD2<Float>) {
        guard control, (0...1).contains(p.x), (0...1).contains(p.y) else { return }
        task?.send(.string("\(name):\(Int(p.x*65535)):\(Int(p.y*65535))")) { _ in }
    }
    func sendPose(_ m:simd_float4x4,now:Double) {
        guard vr, let ws = task, !sending, now-previousPose > 0.011 else { return }
        let q = simd_quatf(m).vector, p = m.columns.3
        let data = [q.w,q.x,q.y,q.z,p.x,p.y,p.z].map { String($0) }.joined(separator:",")
        previousPose = now
        sending = true
        ws.send(.string("pose:"+data)) { [weak self] _ in
            DispatchQueue.main.async { self?.sending = false }
        }
    }
    private let decode = DispatchQueue(label:"cozzy.desktop.decode",qos:.userInitiated)
    private var decoding = false
    private var failure: ((String) -> Void)?

    func connect(_ code:String, failed:@escaping (String)->Void) throws {
        stop()
        let parts = code.trimmingCharacters(in:.whitespacesAndNewlines).components(separatedBy:"|")
        guard parts.count == 3, parts[1].count == 64, parts[1].allSatisfy({ $0.isHexDigit }),
              parts[2].count >= 20, parts[2].count < 90, parts[2].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { throw RenderError(message:"Paste the complete pairing line from the PC.") }
        let bytes = parts[0].split(separator:".",omittingEmptySubsequences:false).compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map({String($0)}).joined(separator:".") == parts[0],
              bytes[0] == 10 || (bytes[0] == 192 && bytes[1] == 168) || (bytes[0] == 172 && (16...31).contains(bytes[1])),
              let url = URL(string:"wss://\(parts[0]):8765/") else { throw RenderError(message:"Use the private IPv4 address shown by the companion.") }
        pin = parts[1].lowercased()
        let conf = URLSessionConfiguration.ephemeral
        conf.timeoutIntervalForRequest = 5
        conf.urlCache = nil
        conf.connectionProxyDictionary = [:]
        let s = URLSession(configuration:conf,delegate:self,delegateQueue:.main)
        session = s
        let ws = s.webSocketTask(with:url)
        task = ws
        failure = failed
        last = CACurrentMediaTime()
        ws.maximumMessageSize = 4_000_000
        ws.resume()
        ws.send(.string(parts[2])) { [weak self,weak ws] error in
            DispatchQueue.main.async {
                guard let self, let ws, self.task === ws else { return }
                if error != nil { self.failure?("Could not connect to the paired PC.") }
                else { self.receive(ws) }
            }
        }
    }
    func urlSession(_ session:URLSession,didReceive challenge:URLAuthenticationChallenge,
                    completionHandler:@escaping (URLSession.AuthChallengeDisposition, URLCredential?)->Void) {
        guard self.session === session,challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { completionHandler(.cancelAuthenticationChallenge,nil); return }
        let hash = SHA256.hash(data:SecCertificateCopyData(leaf) as Data).map { String(format:"%02x",$0) }.joined()
        guard hash == pin else { completionHandler(.cancelAuthenticationChallenge,nil); return }
        completionHandler(.useCredential,URLCredential(trust:trust))
    }
    private func receive(_ ws:URLSessionWebSocketTask) {
        ws.receive { [weak self,weak ws] result in
            DispatchQueue.main.async {
                guard let self,let ws,self.task === ws else { return }
                if case .success(.string(let mode)) = result, mode == "CONTROL5" || mode == "VR5" {
                    self.control = mode == "CONTROL5"
                    self.vr = mode == "VR5"
                    self.last = CACurrentMediaTime()
                    self.receive(ws)
                    return
                }
                if case .success(.data(let packet)) = result, let frames = AudioPacket.frames(packet) {
                    if !self.soundError {
                        do {
                            if self.audio == nil {
                                self.audio = try DesktopAudio(rate:packet.starts(with:AudioPacket.cd) ? 44100 : 48000)
                            }
                            self.audio?.enqueue(packet,frames:frames)
                        } catch { self.soundError = true }
                    }
                    self.receive(ws)
                    return
                }
                guard case .success(.data(let d)) = result, d.starts(with:[0xff,0xd8]) else {
                    self.failure?("PC stream closed. Check the pairing line and restart the companion.")
                    return
                }
                if !self.decoding && self.pending == nil {
                    self.decoding = true
                    self.decode.async { [weak self,weak ws] in
                        let start = CACurrentMediaTime()
                        let image = Self.decodeJPEG(d)
                        let elapsed = CACurrentMediaTime()-start
                        DispatchQueue.main.async {
                            guard let self, let ws, self.task === ws else { return }
                            self.decoding = false
                            guard let image else { return }
                            self.decodeTimes.add(elapsed)
                            self.aspect = Float(CVPixelBufferGetWidth(image))/Float(CVPixelBufferGetHeight(image))
                            self.pending = image
                            self.last = CACurrentMediaTime()
                        }
                    }
                } else { self.skips += 1 }
                self.receive(ws)
            }
        }
    }
    func consume() -> CVPixelBuffer? { defer { pending = nil }; return pending }
    func stop() {
        task?.cancel(with:.goingAway,reason:nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        failure = nil
        pin = ""
        pending = nil
        decodeTimes = Timings()
        skips = 0
        audio?.stop()
        audio = nil
        soundError = false
        decoding = false
        previousPose = -10
        sending = false
        control = false
        vr = false
    }
}

private final class DesktopAudio {
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let format: AVAudioFormat
    var queued = 0
    init(rate:Double) throws {
        guard let f = AVAudioFormat(standardFormatWithSampleRate:rate,channels:2) else {
            throw RenderError(message:"Audio format unavailable.")
        }
        format = f
        engine.attach(node)
        engine.connect(node,to:engine.mainMixerNode,format:f)
        try engine.start()
    }
    func enqueue(_ packet:Data, frames:Int) {
        guard queued < 6, let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        packet.withUnsafeBytes { (data:UnsafeRawBufferPointer) in
            for i in 0..<frames {
                let j = 4+i*4
                channels[0][i] = Float(data.loadUnaligned(fromByteOffset:j,as:Int16.self))/32768
                channels[1][i] = Float(data.loadUnaligned(fromByteOffset:j+2,as:Int16.self))/32768
            }
        }
        queued += 1
        node.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.queued -= 1 }
        }
        if !node.isPlaying && queued >= 2 { node.play() }
    }
    func stop() { node.stop(); engine.stop() }
}
