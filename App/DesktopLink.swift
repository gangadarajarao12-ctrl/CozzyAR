import UIKit
import CryptoKit
import Security

// Read-only desktop viewer. Trust only the ephemeral host certificate paired out of band.
final class DesktopLink: NSObject, URLSessionDelegate, @unchecked Sendable {
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var pin = ""
    private var pending: UIImage?
    var aspect:Float = 16.0/9
    var last = 0.0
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
                guard case .success(.data(let d)) = result, let image = UIImage(data:d) else {
                    self.failure?("PC stream closed. Check the pairing line and restart the companion.")
                    return
                }
                self.aspect = Float(image.size.width/max(1,image.size.height))
                self.pending = image
                self.last = CACurrentMediaTime()
                self.receive(ws)
            }
        }
    }
    func consume() -> UIImage? { defer { pending = nil }; return pending }
    func stop() {
        task?.cancel(with:.goingAway,reason:nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        failure = nil
        pin = ""
        pending = nil
    }
}
