import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Hardware-accelerated VR video decoder providing zero-copy Metal pixel buffers for 360/180 spheres.
@MainActor final class VRVideoPlayer {
    private var player:AVPlayer?
    private var output:AVPlayerItemVideoOutput?
    private var endObserver:Any?
    private var failObserver:Any?
    private var scopedURL:URL?
    private var lastFrame:CVPixelBuffer?
    private(set) var errorMessage:String?

    var hasVideo:Bool { player != nil }
    var isPlaying:Bool { (player?.rate ?? 0) > 0.01 }

    func open(url:URL,at seconds:Double = 0,securityScoped:Bool = false,play:Bool = true) {
        stop()
        if securityScoped, url.startAccessingSecurityScopedResource() {
            scopedURL = url
        }
        let attrs:[String:Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String:Any],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes:attrs)
        out.suppressesPlayerRendering = false
        let item = AVPlayerItem(url:url)
        item.add(out)
        let p = AVPlayer(playerItem:item)
        p.actionAtItemEnd = .none
        endObserver = NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main) { [weak self] _ in
            Task { @MainActor in
                self?.player?.seek(to:.zero)
                self?.player?.play()
            }
        }
        failObserver = NotificationCenter.default.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:item,queue:.main) { [weak self] note in
            let desc = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError)?.localizedDescription ?? "Playback failed"
            Task { @MainActor in self?.errorMessage = desc }
        }
        if seconds > 0.25 {
            p.seek(to:CMTime(seconds:seconds,preferredTimescale:600))
        }
        player = p
        output = out
        if play { p.play() }
    }

    func copyFrame() -> CVPixelBuffer? {
        guard let player, let output, let item = player.currentItem else { return nil }
        if item.status == .failed {
            errorMessage = item.error?.localizedDescription ?? "Video could not be loaded"
            return nil
        }
        let hostTime = output.itemTime(forHostTime:CACurrentMediaTime())
        let t = (isPlaying && hostTime.isValid && hostTime.isNumeric) ? hostTime : item.currentTime()
        if t.isValid, output.hasNewPixelBuffer(forItemTime:t),
           let buf = output.copyPixelBuffer(forItemTime:t,itemTimeForDisplay:nil) {
            lastFrame = buf
        }
        return lastFrame
    }

    func togglePlay() {
        guard let player else { return }
        if isPlaying { player.pause() } else { player.play() }
    }

    func seek(by delta:Double) {
        guard let player, let item = player.currentItem else { return }
        let cur = CMTimeGetSeconds(item.currentTime())
        let next = max(0,(cur.isFinite ? cur : 0) + delta)
        player.seek(to:CMTime(seconds:next,preferredTimescale:600))
    }

    func stop() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver); self.failObserver = nil }
        player?.pause()
        player = nil
        output = nil
        lastFrame = nil
        errorMessage = nil
        if let scopedURL { scopedURL.stopAccessingSecurityScopedResource(); self.scopedURL = nil }
    }
}

/// Native iOS Files picker for 360-degree and 180-degree SBS/TB VR video files.
struct VRFilePicker: UIViewControllerRepresentable {
    let onPick:(URL)->Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coord { Coord(self) }
    func makeUIViewController(context:Context) -> UIDocumentPickerViewController {
        let types:[UTType] = [.movie,.mpeg4Movie,.quickTimeMovie,.audiovisualContent]
        let vc = UIDocumentPickerViewController(forOpeningContentTypes:types,asCopy:false)
        vc.allowsMultipleSelection = false
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ uiViewController:UIDocumentPickerViewController,context:Context) {}

    final class Coord: NSObject, UIDocumentPickerDelegate {
        let parent:VRFilePicker
        init(_ p:VRFilePicker) { parent = p }
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
            if let u = urls.first { parent.onPick(u) }
            parent.dismiss()
        }
        func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}
