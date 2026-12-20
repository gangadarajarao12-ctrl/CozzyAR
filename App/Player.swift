import AVFoundation
import UIKit
import UniformTypeIdentifiers

final class Cinema {
    let player = AVPlayer()
    var video: AVPlayerItemVideoOutput?
    var file: URL?
    var cues: [Cue] = []
    var label = ""
    var srcKey = ""
    var aspect: Float = 16.0/9
    var rate: Float = 1
    var still: UIImage?
    var subtitle = ""
    var loaded: Bool { player.currentItem != nil || still != nil }
    var elapsed: Double { player.currentTime().seconds }
    var duration: Double { player.currentItem?.duration.seconds ?? .nan }
    func persist() {
        if elapsed.isFinite, !srcKey.isEmpty {
            UserDefaults.standard.set(duration.isFinite && elapsed >= duration-3 ? 0 : elapsed,forKey:srcKey)
        }
    }
    func close() {
        persist()
        player.pause()
        player.replaceCurrentItem(with:nil)
        file?.stopAccessingSecurityScopedResource()
        file = nil
        srcKey = ""
        video = nil
        still = nil
        cues = []
        subtitle = ""
        label = ""
    }
    func picture(_ image: UIImage, name:String) {
        close()
        still = image
        aspect = Float(image.size.width/max(1,image.size.height))
        label = name
    }
    func load(_ url:URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        var keep = false
        defer { if scoped && !keep { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        if ext == "srt" {
            let sheet = Cue.parse(try String(contentsOf:url,encoding:.utf8))
            guard !sheet.isEmpty else { throw RenderError(message:"No readable cues. Use UTF-8 SubRip subtitles.") }
            cues = sheet
            subtitle = url.lastPathComponent
            return
        }
        if UTType(filenameExtension:ext)?.conforms(to:.image) == true {
            guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
                let cg = CGImageSourceCreateThumbnailAtIndex(src,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:4096] as CFDictionary) else { throw RenderError(message:"This image could not be read.") }
            picture(UIImage(cgImage:cg),name:url.lastPathComponent)
            return
        }
        close()
        if scoped { file = url; keep = true }
        label = url.lastPathComponent
        srcKey = "play."+label
        let item = AVPlayerItem(url:url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String:true,
            kCVPixelBufferIOSurfacePropertiesKey as String:[String:Any]()
        ])
        item.add(output)
        video = output
        player.replaceCurrentItem(with:item)
        let mark = UserDefaults.standard.double(forKey:srcKey)
        if mark > 0 { player.seek(to:CMTime(seconds:mark,preferredTimescale:600)) }
    }
    func tick(renderer:Renderer) -> Bool {
        guard let video else { return false }
        let time = video.itemTime(forHostTime:CACurrentMediaTime())
        guard time.isValid, video.hasNewPixelBuffer(forItemTime:time),
            let pix = video.copyPixelBuffer(forItemTime:time,itemTimeForDisplay:nil) else { return false }
        aspect = Float(CVPixelBufferGetWidth(pix))/Float(CVPixelBufferGetHeight(pix))
        return renderer.use(pix,1,.bgra8Unorm)
    }
    func play() {
        if duration.isFinite && elapsed >= duration - 0.25 { player.seek(to:.zero) }
        player.playImmediately(atRate:rate)
    }
    func skip(_ seconds:Double) {
        guard elapsed.isFinite else { return }
        player.seek(to:CMTime(seconds:max(0, min(elapsed+seconds,duration.isFinite ? duration : 1e8)),preferredTimescale:600))
    }
    func words() -> String {
        let time = elapsed
        guard !cues.isEmpty, time.isFinite else { return "" }
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = (lo+hi)/2
            if cues[mid].start <= time { lo = mid+1 } else { hi = mid }
        }
        if lo > 0, cues[lo-1].end > time { return cues[lo-1].text }
        return ""
    }
}
