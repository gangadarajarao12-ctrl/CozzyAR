import UIKit
import simd

struct RemoteControl {
    var enabled = false, right = false, drag = false
    var down = false, cancelled = false
    var origin = Point2.zero, current = Point2.zero
    var lastSent = -10.0, lastSeen = -10.0
    var scroll = ScrollGesture()
}
extension Studio {
    var remoteEnabled:Bool { streaming && pc.control && remote.enabled }
    func pcTarget(_ hit:Point2) -> Point2? {
        guard hasTexture, ui.panelSize.x>0, ui.panelSize.y>0, panelAt(hit) == .movie else { return nil }
        let p = (hit-screen)/ui.panelSize * Point2(0.5,-0.5)+Point2(repeating:0.5)
        return (0...1).contains(p.x) && (0...1).contains(p.y) ? p:nil
    }
    func releaseRemote() {
        if remote.down && remote.drag { pc.command("release",at:remote.current) }
        remote.down = false
    }
    func endRemote() {
        releaseRemote()
        remote = RemoteControl()
    }
    func processRemote(_ hit:Point2, now:Double) {
        let target = pcTarget(hit)
        if !remote.down {
            guard ui.pendingPinch, focused == nil || !barShown, let point = target else { return }
            ui.pendingPinch = false
            guard now-lastInput > 0.15 else { return }
            lastInput = now
            remote.down = true
            remote.cancelled = false
            remote.origin = point
            remote.current = point
            remote.lastSeen = now
            remote.scroll = ScrollGesture()
            if remote.drag { pc.command("hold",at:point) }
            return
        }
        ui.pendingPinch = false
        guard ui.aimIsLive, now-tracking.lastHand < gestureTimeout, let point = target else {
            remote.cancelled = true
            releaseRemote()
            return
        }
        if !tracking.usablePinch {
            if !remote.cancelled && !remote.drag && now-tracking.lastHand < 0.095 &&
                (tracking.samples.first?.gap ?? 0) > tracking.threshold+0.16 &&
                simd_distance(remote.origin,point)<0.11 {
                pc.command(remote.right ? "right":"click",at:remote.origin)
                remote.right = false
            }
            releaseRemote()
            return
        }
        remote.current = point
        if remote.drag {
            if now-remote.lastSent>0.046 {
                pc.command("move",at:point)
                remote.lastSent = now
            }
        } else {
            if simd_distance(remote.origin,point)>0.07 { remote.cancelled = true }
            let delta = remote.scroll.update(Point2(point.x,-point.y),now)
            if delta != 0 {
                pc.command(delta>0 ? "down":"up",at:point)
                remote.cancelled = true
            }
        }
    }
}
