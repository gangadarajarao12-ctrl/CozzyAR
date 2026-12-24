import Foundation
import QuartzCore

/// A short private test report. Numbers only: no pictures, names, places or device identifiers.
final class Report: @unchecked Sendable {
    static let shared = Report()
    private let lock = NSLock()
    private let queue = DispatchQueue(label:"cozzy.report",qos:.utility)
    private let file = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("last-test.txt")
    private var lines:[String] = []
    private var stage = "idle", beat = CACurrentMediaTime(), watching = false, stalled = false
    private var timer:DispatchSourceTimer?
    private var frames = 0, slowest = 0.0, lastFrame = 0.0
    private var scans = 0, found = 0, oldest = 0.0, longest = 0.0, skipped = 0
    private var from = CACurrentMediaTime(), opened = CACurrentMediaTime()

    func begin(_ title:String) {
        lock.lock()
        lines = [title]; frames = 0; slowest = 0; lastFrame = 0; scans = 0; found = 0; oldest = 0; longest = 0; skipped = 0
        opened = CACurrentMediaTime(); from = opened; beat = opened; watching = true; stalled = false
        lock.unlock()
        // Notices a stuck screen even while the screen itself cannot respond.
        let t = DispatchSource.makeTimerSource(queue:queue)
        t.schedule(deadline:.now()+1,repeating:0.5)
        t.setEventHandler { [weak self] in self?.watch() }
        timer?.cancel(); timer = t; t.resume()
    }
    func end() {
        note("closed")
        lock.lock(); watching = false; lock.unlock()
        timer?.cancel(); timer = nil
        save()
    }
    func note(_ text:String) {
        lock.lock()
        lines.append(String(format:"%6.1f  ",CACurrentMediaTime()-opened)+text)
        if lines.count > 240 { lines.remove(at:1) }
        lock.unlock()
    }
    /// Names the work about to happen, so a stall can say where it was.
    func doing(_ name:String) { lock.lock(); stage = name; lock.unlock() }
    func skip() { lock.lock(); skipped += 1; lock.unlock() }
    func scan(found n:Int,took:Double,age:Double) {
        lock.lock(); scans += 1; found += n > 0 ? 1 : 0; longest = max(longest,took); oldest = max(oldest,age); lock.unlock()
    }
    /// Called once per drawn picture. Adds a summary line every three seconds.
    func frame(_ status:@autoclosure ()->String) {
        let now = CACurrentMediaTime()
        lock.lock()
        frames += 1; beat = now; stage = "waiting"
        if lastFrame > 0 { slowest = max(slowest,now-lastFrame) }
        lastFrame = now
        if stalled { stalled = false; lines.append(String(format:"%6.1f  moving again",now-opened)) }
        guard now-from >= 3 else { lock.unlock(); return }
        let span = now-from
        let text = String(format:"%.0f pictures/s, slowest %.0f ms, hands %.0f/s seen %d%%, scan %.0f ms, delay %.0f ms, skipped %d, ",
                          Double(frames)/span,slowest*1000,Double(scans)/span,scans > 0 ? found*100/scans : 0,longest*1000,oldest*1000,skipped)
        from = now; frames = 0; slowest = 0; scans = 0; found = 0; longest = 0; oldest = 0; skipped = 0
        lock.unlock()
        note(text+status())
        queue.async { self.save() }
    }
    private func watch() {
        lock.lock()
        let quiet = CACurrentMediaTime()-beat
        let new = watching && !stalled && quiet > 1
        if new { stalled = true; lines.append(String(format:"%6.1f  STUCK for over 1 s during: %@",CACurrentMediaTime()-opened,stage)) }
        lock.unlock()
        if new { save() }
    }
    private func save() {
        lock.lock(); let text = lines.joined(separator:"\n"); lock.unlock()
        try? FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try? text.write(to:file,atomically:true,encoding:.utf8)
    }
    var last:String? { try? String(contentsOf:file,encoding:.utf8) }
}
