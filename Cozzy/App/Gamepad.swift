import Foundation

/// Pure-Swift gamepad snapshot (populated from iOS GameController or PC USB DualShock 4 relay).
struct PadInput: Equatable {
    var connected = false
    var name = ""
    var isDualShock = false
    var leftStick = V2(0,0)       // [-1...1], +y up
    var rightStick = V2(0,0)      // [-1...1], +y up
    var dpad = V2(0,0)            // x: -1 left/+1 right, y: +1 up/-1 down
    var touchpad1 = V2(0,0)       // normalized [-1...1], (0,0) on release when touchpad1Down is unset
    var touchpad1Down = false
    var touchpad2 = V2(0,0)
    var touchpad2Down = false
    var touchpadClick = false
    var a = false                 // Cross
    var b = false                 // Circle
    var x = false                 // Square
    var y = false                 // Triangle
    var l1 = false
    var r1 = false
    var l2:Float = 0
    var r2:Float = 0
    var menu = false              // Options
    var options = false           // Share / Create
    var home = false              // PS button
    var l3 = false
    var r3 = false

    /// Encodes live DualShock 4 state for ViGEmBus Xbox 360 virtualization on the connected PC.
    func encodeForPC() -> String {
        var bits:UInt32 = 0
        if a { bits |= 1 }
        if b { bits |= 2 }
        if x { bits |= 4 }
        if y { bits |= 8 }
        if l1 { bits |= 16 }
        if r1 { bits |= 32 }
        if menu { bits |= 64 }
        if options { bits |= 128 }
        if touchpadClick { bits |= 256 }
        if home { bits |= 2048 }
        if l3 { bits |= 4096 }
        if r3 { bits |= 8192 }
        if dpad.y > 0.5 { bits |= 16384 }
        if dpad.y < -0.5 { bits |= 32768 }
        if dpad.x < -0.5 { bits |= 65536 }
        if dpad.x > 0.5 { bits |= 131072 }
        return String(format:"pad:%.3f,%.3f,%.3f,%.3f,%.2f,%.2f,%u",
                      leftStick.x,leftStick.y,rightStick.x,rightStick.y,l2,r2,bits)
    }

    /// Decodes a compact PC-forwarded USB/Bluetooth DualShock 4 state packet ("PAD:...").
    static func decode(_ line:String) -> PadInput? {
        guard line.hasPrefix("PAD:") else { return nil }
        let p = line.dropFirst(4).split(separator:",",omittingEmptySubsequences:false)
        guard p.count == 13,
              let lx = Float(p[0]), let ly = Float(p[1]),
              let rx = Float(p[2]), let ry = Float(p[3]),
              let dx = Float(p[4]), let dy = Float(p[5]),
              let l2v = Float(p[6]), let r2v = Float(p[7]),
              let t1x = Float(p[8]), let t1y = Float(p[9]),
              let t2x = Float(p[10]), let t2y = Float(p[11]),
              let bits = UInt32(p[12]) else { return nil }
        return PadInput(
            connected:true, name:"DualShock 4 (PC)", isDualShock:true,
            leftStick:V2(lx,ly), rightStick:V2(rx,ry), dpad:V2(dx,dy),
            touchpad1:V2(t1x,t1y), touchpad1Down:(bits & 512) != 0,
            touchpad2:V2(t2x,t2y), touchpad2Down:(bits & 1024) != 0,
            touchpadClick:(bits & 256) != 0,
            a:(bits & 1) != 0, b:(bits & 2) != 0, x:(bits & 4) != 0, y:(bits & 8) != 0,
            l1:(bits & 16) != 0, r1:(bits & 32) != 0,
            l2:l2v, r2:r2v,
            menu:(bits & 64) != 0, options:(bits & 128) != 0, home:(bits & 2048) != 0,
            l3:(bits & 4096) != 0, r3:(bits & 8192) != 0
        )
    }
}

/// Visual state for the global 3D stereo Vision Pro reticle & exit hold ring.
struct ReticleState: Equatable {
    enum Mode: Float { case air = 0, button = 1, content = 2, move = 3 }
    var ray = V3(0,0,-1)
    var depth:Float = 1.25
    var alpha:Float = 1
    var press:Float = 0
    var mode = Mode.air
    var exitProgress:Float = 0
}

/// Pure, deterministic DualShock 4 + Vision Pro spatial controller engine.
struct PadEngine {
    enum Action: Equatable {
        case tap(Int,String)
        case click(Int,V2)
        case webDragBegan(Int,V2)
        case webDrag(Int,V2)
        case webDragEnded(Int,V2)
        case rightClick(Int,V2)
        case pcHover(Int,V2)
        case dragBegan(Int,V2)
        case drag(Int,V2,V2)
        case dragEnded(Int,V2)
        case scroll(Int,V2,V2)
        case pcScroll(Int,V2,String)
        case grabbed(Int)
        case placed(Int)
        case shoot(V3)
        case playPause
        case back
        case bringAll
        case toggleDock
        case cycleMood
        case vrCycleMode
        case vrSeek(Double)
        case togglePCGameMode
        case pcPad(PadInput)
        case pcPadReset
        case exit
    }

    private struct Grab {
        let id:Int
        var grip:V2
        var reach:Float
    }
    private struct Press {
        let winID:Int
        let part:Win.Part
        let spotID:String
        let aimAtDown:V2
        var uv:V2
    }

    var aim = V2(0,0)
    var pointerSpeed:Float = 1
    var scrollSpeed:Float = 1
    var invertScroll = false
    var precisionActive = false
    var pcGameMode = false
    var isScrolling:Bool { scrolling }
    var reticle = ReticleState()
    var grabbingID:Int? { grab?.id }

    private var lastTime = -1.0
    private var prevTouch1:V2?, prevTouch2:V2?
    private var touch1FreezeUntil = -10.0, twoFingerUntil = -10.0
    private var prevSelect = false, prevTouchClick = false
    private var prevB = false, prevX = false, prevY = false, prevL2 = false, prevR1 = false
    private var prevDpad = V2(0,0), dpadRepeatAt = 0.0
    private var pcScrollAt = -10.0, pcDragAt = -10.0, pcHoverAt = -10.0, webDragAt = -10.0
    private var lastPCHoverID = -1, lastPCHoverUV = V2(-1,-1)
    private var scrollVel = V2(0,0), scrollWinID = -1, scrollAt = -10.0
    private var lastHoverScrollID = -1, lastHoverScrollUV = V2(0.5,0.5)
    private var grab:Grab?
    private var press:Press?
    private var pcDragging = false, webDragging = false
    private var resizingID:Int?
    private var holdKey = 0 // 0 none, 1 options(menu), 2 share(options), 3 Share+Options PC Gamepad chord
    private var holdSince = 0.0, holdFired = false, chordWaitRelease = false
    private var activeUntil = 4.0, scrolling = false

    mutating func resetAim() { aim = V2(0,0) }

    mutating func step(_ t:Double,input:PadInput,head:Pose,steady:Bool,desk:inout Desk,bubblesPlaying:Bool,vrImmersive:Bool = false) -> [Action] {
        var actions:[Action] = []
        let dt = Float(lastTime < 0 ? 1.0/60 : min(0.05,max(0.002,t-lastTime)))
        lastTime = t

        let hasPC = desk.apps.contains { $0.kind == .pc && $0.shown }
        if pcGameMode && !hasPC {
            pcGameMode = false
            actions.append(.pcPadReset)
        }

        // Handle Share + Options (0.8s hold) FIRST so it toggles PC Gamepad Mode cleanly without single-button leak.
        var holdRing:Float = 0
        if input.menu && input.options {
            activeUntil = t + 4.0
            if !chordWaitRelease {
                if holdKey != 3 { holdKey = 3; holdSince = t; holdFired = false }
                if !holdFired {
                    let held = Float(t - holdSince)
                    holdRing = min(1,max(0,(held - 0.12) / 0.68))
                    if held >= 0.80 {
                        holdFired = true
                        chordWaitRelease = true
                        if hasPC {
                            pcGameMode.toggle()
                            actions.append(.togglePCGameMode)
                            if !pcGameMode { actions.append(.pcPadReset) }
                        }
                    }
                }
            }
        } else {
            if holdKey == 3 {
                holdKey = 0; holdFired = false
                if input.menu || input.options { chordWaitRelease = true }
            }
            if chordWaitRelease && !input.menu && !input.options {
                chordWaitRelease = false
            }
        }

        // When PC Gamepad Mode or full-FOV immersive SteamVR is active, bypass AR window clicks/resizes while preserving Options/Circle/Hold-Exit.
        if pcGameMode || vrImmersive {
            let docked = desk.step(
                t,head:head,steady:steady,
                hoverWin:-1,hoverPoint:V2(0,0),hoverPart:.nothing,
                pressedWin:-1,movingWin:-1,resizing:false,
                cursorOn:0,cursorCharge:0
            )
            if docked { actions.append(.placed(Desk.dockID)) }
            if pcGameMode {
                if !chordWaitRelease && !(input.menu && input.options) {
                    actions.append(.pcPad(input))
                } else {
                    // Keep buttons clean during the 0.8s exit chord hold so toggling out never sticks in-game.
                    var clean = PadInput(connected:input.connected,name:input.name,isDualShock:input.isDualShock)
                    clean.leftStick = input.leftStick; clean.rightStick = input.rightStick
                    clean.l2 = input.l2; clean.r2 = input.r2
                    actions.append(.pcPad(clean))
                }
                prevB = false; prevX = false; prevY = false; prevR1 = false
            } else {
                if input.a && !prevSelect { actions.append(.playPause) }
                if input.x && !prevX { actions.append(.playPause) }
                if input.b && !prevB { actions.append(.back) }
                if input.y && !prevY { actions.append(.bringAll) }
                if input.r1 && !prevR1 { actions.append(.vrCycleMode) }
                if abs(input.dpad.x) > 0.5 && abs(prevDpad.x) <= 0.5 { actions.append(.vrSeek(input.dpad.x > 0 ? 10 : -10)) }
                prevSelect = input.a; prevX = input.x; prevB = input.b; prevY = input.y; prevR1 = input.r1; prevDpad = input.dpad
                var ring:Float = holdRing
                if holdKey != 3 && !chordWaitRelease {
                    let activeKey = input.menu ? 1 : (input.options ? 2 : 0)
                    if activeKey != 0 {
                        if holdKey != activeKey { holdKey = activeKey; holdSince = t; holdFired = false }
                        if !holdFired {
                            ring = max(ring,min(1,max(0,(Float(t - holdSince) - 0.18) / 0.92)))
                            if ring >= 1 { holdFired = true; actions.append(.exit) }
                        }
                    } else if holdKey != 0 {
                        if !holdFired { actions.append(holdKey == 1 ? .toggleDock : .cycleMood) }
                        holdKey = 0; holdFired = false
                    }
                }
                holdRing = ring
            }
            reticle = ReticleState(
                ray:head.local(unit(head.world(V3(aim.x,aim.y,-1)))),
                depth:1.25, alpha:0, press:0, mode:.content, exitProgress:holdRing
            )
            if pcGameMode {
                prevSelect = false; prevTouchClick = false; prevL2 = false; prevDpad = V2(0,0)
            } else {
                prevTouchClick = false; prevL2 = false
            }
            prevTouch1 = nil; prevTouch2 = nil; grab = nil; press = nil; pcDragging = false; webDragging = false; resizingID = nil
            return actions
        }

        // 1. Touchpad 2-finger state & 1-finger relative aiming with jump/lift/click guards.
        let t1On = input.touchpad1Down || abs(input.touchpad1.x) > 0.002 || abs(input.touchpad1.y) > 0.002
        let t2On = input.touchpad2Down || abs(input.touchpad2.x) > 0.002 || abs(input.touchpad2.y) > 0.002
        if input.touchpadClick != prevTouchClick {
            prevTouchClick = input.touchpadClick
            touch1FreezeUntil = t + 0.13
        }
        if t2On { twoFingerUntil = t + 0.13 }

        var t2Delta = V2(0,0)
        if t2On {
            if let p2 = prevTouch2 {
                let d2 = input.touchpad2 - p2
                prevTouch2 = input.touchpad2
                if len(d2) <= 0.40 { t2Delta = d2 }
            } else {
                prevTouch2 = input.touchpad2
            }
        } else {
            prevTouch2 = nil
        }

        // Aim sensitivity slows cleanly when L2 is held outside PC views.
        let preRay = unit(head.world(V3(aim.x,aim.y,-1)))
        let preHit = desk.best(head.p,preRay)
        let overPCView = preHit.map { desk.wins[$0.index].kind == .pc && $0.part == .view } ?? false
        precisionActive = input.l2 > 0.45 && !overPCView
        let spd = min(2.0,max(0.5,pointerSpeed))
        let precMul:Float = (precisionActive ? 0.42 : 1.0) * spd

        var movedPointer = false
        if t1On {
            if let p1 = prevTouch1 {
                let d1 = input.touchpad1 - p1
                prevTouch1 = input.touchpad1
                if !t2On && t >= twoFingerUntil && t >= touch1FreezeUntil && len(d1) <= 0.42 && len(d1) > 0.0005 {
                    let speed = len(d1) / max(0.004,dt)
                    let gain = (0.56 + 0.52 * ramp(0.35,2.4,speed)) * precMul
                    aim += d1 * gain
                    movedPointer = true
                }
            } else {
                prevTouch1 = input.touchpad1
                movedPointer = true
            }
        } else {
            prevTouch1 = nil
        }

        // Left Stick wide-reach aiming with radial deadzone.
        let lsLen = len(input.leftStick)
        if lsLen > 0.15 {
            let mag = min(1,(lsLen - 0.15) / 0.85)
            let curve = mag * (0.42 + 0.58 * mag)
            aim += (input.leftStick / lsLen) * curve * dt * 1.18 * precMul
            movedPointer = true
        }
        aim.x = min(0.98,max(-0.98,aim.x))
        aim.y = min(0.58,max(-0.58,aim.y))

        let ray = unit(head.world(V3(aim.x,aim.y,-1)))

        // 2. Hit testing (locked to grabbed window while dragging in 3D space).
        var hitInfo = desk.best(head.p,ray)
        if let h = hitInfo, desk.following, desk.wins[0].shown, desk.wins[h.index].kind != .launcher {
            hitInfo = nil
        }
        if let g = grab, let gi = desk.index(g.id) {
            if let h = desk.wins[gi].hit(head.p,ray) {
                hitInfo = (gi,h.p,.bar)
            } else {
                hitInfo = (gi,g.grip,.bar)
            }
        }

        // 3. D-pad focus hopping (on UI panels/buttons) OR stepped scrolling (on Web/PC views).
        let dpadActive = abs(input.dpad.x) > 0.5 || abs(input.dpad.y) > 0.5
        let dpadEdge = (abs(input.dpad.x - prevDpad.x) > 0.5 || abs(input.dpad.y - prevDpad.y) > 0.5) && dpadActive
        let overScrollView = hitInfo.map {
            let k = desk.wins[$0.index].kind
            return $0.part == .view && (k == .web || k == .pc)
        } ?? false

        if grab == nil && dpadActive {
            activeUntil = t + 4.0
            if overScrollView, let h = hitInfo {
                let w = desk.wins[h.index], uv = w.inView(h.point)
                if dpadEdge || t - dpadRepeatAt >= 0.095 {
                    dpadRepeatAt = t
                    let dx:Float = abs(input.dpad.x) > 0.5 ? (input.dpad.x > 0 ? 0.16 : -0.16) : 0
                    let dy:Float = abs(input.dpad.y) > 0.5 ? (input.dpad.y > 0 ? -0.18 : 0.18) : 0
                    if w.kind == .web {
                        actions.append(.scroll(w.id,uv,V2(dx,dy)))
                    } else if abs(dy) > 0.01 {
                        actions.append(.pcScroll(w.id,uv,dy < 0 ? "up" : "down"))
                    }
                }
            } else if dpadEdge || t - dpadRepeatAt >= 0.18 {
                dpadRepeatAt = t
                if let jumped = hopFocus(dir:input.dpad,head:head,desk:desk,currentHit:hitInfo) {
                    aim = jumped
                    hitInfo = desk.best(head.p,unit(head.world(V3(aim.x,aim.y,-1))))
                }
            }
        }
        prevDpad = input.dpad

        // Recompute ray cleanly if D-pad hopped focus.
        let aimRay = unit(head.world(V3(aim.x,aim.y,-1)))

        // 4. Primary Select (Cross / Touchpad Click / R2) — click buttons/web, hold-drag bars/frames, or drag PC.
        let selectNow = input.a || input.touchpadClick || input.r2 > 0.55
        if selectNow && !prevSelect {
            activeUntil = t + 4.0
            if let h = hitInfo {
                let w = desk.wins[h.index]
                switch h.part {
                case .bar:
                    let reach = max(0.55,len(w.pose.p + (w.pose.x*h.point.x + w.pose.y*h.point.y)*w.size - head.p))
                    grab = Grab(id:w.id,grip:h.point,reach:reach)
                    actions.append(.grabbed(w.id))
                case .spot(let s) where s < w.spots.count:
                    press = Press(winID:w.id,part:.spot(s),spotID:w.spots[s].id,aimAtDown:aim,uv:V2(0.5,0.5))
                case .view:
                    let uv = w.inView(h.point)
                    press = Press(winID:w.id,part:.view,spotID:"",aimAtDown:aim,uv:uv)
                    if w.kind == .pc {
                        pcDragging = true
                        pcDragAt = t
                        actions.append(.dragBegan(w.id,uv))
                    }
                default: break
                }
            } else if bubblesPlaying && !desk.following {
                actions.append(.shoot(aimRay))
            }
        } else if selectNow {
            activeUntil = t + 4.0
            if var g = grab, let wi = desk.index(g.id) {
                // Depth pull/push via Right Stick Y or 2-finger touchpad vertical swipe while moving window.
                var depthStep:Float = 0
                if abs(input.rightStick.y) > 0.16 {
                    let rs = (abs(input.rightStick.y) - 0.16) / 0.84 * (input.rightStick.y > 0 ? 1 : -1)
                    depthStep += rs * dt * 1.45
                }
                if t2On && abs(t2Delta.y) > 0.0005 {
                    depthStep += t2Delta.y * 1.5
                }
                g.reach = min(3.5,max(0.55,g.reach + depthStep))
                grab = g
                let w = desk.wins[wi]
                let spot = head.p + aimRay * g.reach
                desk.change(g.id) {
                    $0.cinema = nil
                    $0.vr360 = false
                    $0.goal = Pose.facing(head,at:spot - (w.pose.x*g.grip.x + w.pose.y*g.grip.y)*w.size)
                }
            } else if pcDragging, let pr = press, let pw = desk[pr.winID] {
                if let h = pw.hit(head.p,aimRay), pw.part(h.p) == .view || len(h.p) < 1.5 {
                    let uv = pw.inView(h.p)
                    press?.uv = uv
                    if t - pcDragAt >= 0.032 {
                        pcDragAt = t
                        actions.append(.drag(pr.winID,uv,V2(0,0)))
                    }
                }
            } else if let pr = press, pr.part == .view, let pw = desk[pr.winID], pw.kind == .web {
                if let h = pw.hit(head.p,aimRay), pw.part(h.p) == .view || len(h.p) < 1.5 {
                    let uv = pw.inView(h.p)
                    if !webDragging && len(aim - pr.aimAtDown) >= 0.022 {
                        webDragging = true
                        webDragAt = t
                        actions.append(.webDragBegan(pr.winID,pr.uv))
                        actions.append(.webDrag(pr.winID,uv))
                    } else if webDragging && t - webDragAt >= 0.024 {
                        webDragAt = t
                        actions.append(.webDrag(pr.winID,uv))
                    }
                    press?.uv = uv
                }
            }
        } else if prevSelect && !selectNow {
            activeUntil = t + 4.0
            if let g = grab {
                grab = nil
                actions.append(.placed(g.id))
            } else if pcDragging, let pr = press {
                pcDragging = false
                actions.append(.dragEnded(pr.winID,pr.uv))
                press = nil
            } else if webDragging, let pr = press {
                webDragging = false
                actions.append(.webDragEnded(pr.winID,pr.uv))
                press = nil
            } else if let pr = press {
                press = nil
                let targetHit = hitInfo
                switch pr.part {
                case .spot:
                    if let h = targetHit, case .spot(let s) = h.part, desk.wins[h.index].id == pr.winID, s < desk.wins[h.index].spots.count {
                        actions.append(.tap(pr.winID,desk.wins[h.index].spots[s].id))
                    } else if len(aim - pr.aimAtDown) < 0.09 {
                        actions.append(.tap(pr.winID,pr.spotID))
                    }
                case .view:
                    if let h = targetHit, desk.wins[h.index].id == pr.winID, h.part == .view {
                        actions.append(.click(pr.winID,desk.wins[h.index].inView(h.point)))
                    } else if len(aim - pr.aimAtDown) < 0.09 {
                        actions.append(.click(pr.winID,pr.uv))
                    }
                default: break
                }
            }
        }
        prevSelect = selectNow

        // 5. Scrolling directly at cursor (2-finger Touchpad glide OR Right Stick) when NOT grabbing window.
        scrolling = false
        if grab == nil {
            let rsLen = len(input.rightStick)
            let sc = min(2.0,max(0.5,scrollSpeed))
            let sy:Float = invertScroll ? -1 : 1
            let scrollTarget:(id:Int,uv:V2,kind:Kind)? = {
                if let h = hitInfo, desk.wins[h.index].view != nil {
                    let w = desk.wins[h.index]
                    return (w.id,w.inView(h.point),w.kind)
                }
                if let w = desk.apps.last(where:{ $0.view != nil }) {
                    return (w.id,V2(0.5,0.5),w.kind)
                }
                return nil
            }()

            if let st = scrollTarget {
                if t2On && len(t2Delta) > 0.0008 {
                    activeUntil = t + 4.0
                    scrolling = true
                    lastHoverScrollID = st.id; lastHoverScrollUV = st.uv
                    if st.kind == .web {
                        // Touchpad 2-finger natural scroll: slide UP (+y) scrolls DOWN (+d.y), scaled by user prefs.
                        let d = V2(-t2Delta.x * 1.25 * sc, t2Delta.y * 1.25 * sc * sy)
                        actions.append(.scroll(st.id,st.uv,d))
                        scrollVel = mix(scrollVel,d * (1.0/max(0.008,dt)) * 0.016,0.5)
                        scrollWinID = st.id; scrollAt = t
                    } else if st.kind == .pc, abs(t2Delta.y) > 0.006, t - pcScrollAt >= 0.075 {
                        pcScrollAt = t
                        let down = (t2Delta.y * sy) > 0
                        actions.append(.pcScroll(st.id,st.uv,down ? "down" : "up"))
                    }
                } else if rsLen > 0.16 {
                    activeUntil = t + 4.0
                    scrolling = true
                    lastHoverScrollID = st.id; lastHoverScrollUV = st.uv
                    let mag = min(1,(rsLen - 0.16) / 0.84)
                    let dir = input.rightStick / rsLen
                    if st.kind == .web {
                        let d = V2(dir.x, -dir.y * sy) * mag * dt * 1.15 * sc
                        actions.append(.scroll(st.id,st.uv,d))
                    } else if st.kind == .pc {
                        let cadence = Double((0.14 - 0.08 * mag) / sc)
                        if abs(dir.y) > 0.25, t - pcScrollAt >= cadence {
                            pcScrollAt = t
                            let up = (dir.y * sy) > 0
                            actions.append(.pcScroll(st.id,st.uv,up ? "up" : "down"))
                        }
                    }
                }
            }
        }
        // Gentle 2-finger touchpad scroll inertia on Web after lifting fingers.
        if !t2On && scrollWinID >= 0 && grab == nil {
            let idt = Float(min(0.05,max(0.002,t - scrollAt)))
            scrollAt = t
            scrollVel *= Float(exp(-7.0 * idt))
            if len(scrollVel) > 0.0025 {
                actions.append(.scroll(scrollWinID,lastHoverScrollUV,scrollVel))
            } else {
                scrollVel = V2(0,0); scrollWinID = -1
            }
        }

        // 6. L1 / R1 Window Resize.
        if input.l1 || input.r1 {
            activeUntil = t + 4.0
            let targetID = hitInfo.flatMap { h -> Int? in
                let w = desk.wins[h.index]
                return w.kind != .launcher && w.kind != .keyboard ? w.id : nil
            } ?? desk.apps.last?.id
            if let tid = targetID {
                resizingID = tid
                let rate:Float = (input.r1 ? 1.25 : 0) - (input.l1 ? 1.25 : 0)
                desk.change(tid) {
                    $0.cinema = nil
                    $0.sizeGoal = min(3.2,max(0.55,$0.sizeGoal + rate * dt))
                }
            }
        } else if let rid = resizingID {
            resizingID = nil
            actions.append(.placed(rid))
        }

        // 7. L2 Right-Click + Live Windows Hover Cursor directly at cursor on My PC.
        let l2Now = input.l2 > 0.55
        if l2Now && !prevL2, overPCView, let h = hitInfo {
            activeUntil = t + 4.0
            let w = desk.wins[h.index]
            actions.append(.rightClick(w.id,w.inView(h.point)))
        }
        prevL2 = l2Now

        if grab == nil && !pcDragging, let h = hitInfo, desk.wins[h.index].kind == .pc && h.part == .view {
            let w = desk.wins[h.index]
            let uv = w.inView(h.point)
            if (w.id != lastPCHoverID || len(uv - lastPCHoverUV) > 0.0018) && t - pcHoverAt >= 0.028 {
                lastPCHoverID = w.id; lastPCHoverUV = uv; pcHoverAt = t
                actions.append(.pcHover(w.id,uv))
            }
        }

        // 8. Face buttons: Square = Play/Pause, Circle = Context Back, Triangle = Bring all & Recenter.
        if input.x && !prevX { activeUntil = t + 4.0; actions.append(.playPause) }
        if input.b && !prevB { activeUntil = t + 4.0; actions.append(.back) }
        if input.y && !prevY { activeUntil = t + 4.0; aim = V2(0,0); actions.append(.bringAll) }
        prevX = input.x; prevB = input.b; prevY = input.y

        // 9. Solo Options (Dock tap / Hold Exit) & Share (Room Mood tap / Hold Exit), skipped during Share+Options chord.
        var exitProgress:Float = holdRing
        if holdKey != 3 && !chordWaitRelease {
            let activeKey = input.menu ? 1 : (input.options ? 2 : 0)
            if activeKey != 0 {
                activeUntil = t + 4.0
                if holdKey != activeKey {
                    holdKey = activeKey; holdSince = t; holdFired = false
                }
                if !holdFired {
                    let held = Float(t - holdSince)
                    exitProgress = max(exitProgress,min(1,max(0,(held - 0.18) / 0.92)))
                    if exitProgress >= 1 {
                        holdFired = true
                        actions.append(.exit)
                    }
                }
            } else if holdKey != 0 {
                if !holdFired {
                    actions.append(holdKey == 1 ? .toggleDock : .cycleMood)
                }
                holdKey = 0; holdFired = false
            }
        }

        // 10. Wake/fade reticle nicely & advance Desk window visuals.
        let overButton:Bool = { if case .spot = hitInfo?.part { return true }; return false }()
        let overBar:Bool = hitInfo?.part == .bar
        let overContent:Bool = {
            guard let h = hitInfo, h.part == .view else { return false }
            let k = desk.wins[h.index].kind
            return k == .web || k == .pc
        }()
        if movedPointer || overButton || overBar || grab != nil || selectNow || !overContent {
            if movedPointer || overButton || overBar || grab != nil || selectNow || bubblesPlaying {
                activeUntil = max(activeUntil,t + (overContent ? 3.5 : 0.25))
            }
        }
        let cursorOn:Float = (t <= activeUntil || overButton || overBar || grab != nil) ? 1 : 0.18
        let hoverWin = hitInfo?.index ?? -1
        let hoverPoint = hitInfo?.point ?? V2(0,0)
        let hoverPart = hitInfo?.part ?? .nothing
        let hitDistance = hitInfo.flatMap { desk.wins[$0.index].hit(head.p,aimRay)?.t } ?? 1.25

        let dockSettled = desk.step(
            t,head:head,steady:steady,
            hoverWin:hoverWin,hoverPoint:hoverPoint,hoverPart:hoverPart,
            pressedWin:press?.winID ?? -1,movingWin:grab?.id ?? -1,resizing:resizingID != nil,
            cursorOn:cursorOn,cursorCharge:selectNow ? 1 : 0
        )
        if dockSettled { actions.append(.placed(Desk.dockID)) }

        let mode:ReticleState.Mode = grab != nil ? .move : (overButton ? .button : (overContent ? .content : .air))
        reticle = ReticleState(
            ray:head.local(aimRay),
            depth:max(0.45,min(3.5,hitDistance)),
            alpha:input.connected || t <= activeUntil ? cursorOn : 0.35,
            press:selectNow ? 1 : 0,
            mode:mode,
            exitProgress:exitProgress
        )
        return actions
    }

    private func hopFocus(dir:V2,head:Pose,desk:Desk,currentHit:(index:Int,point:V2,part:Win.Part)?) -> V2? {
        let targetWin:Win? = {
            if let h = currentHit, !desk.wins[h.index].spots.isEmpty { return desk.wins[h.index] }
            if let kbd = desk.wins.last(where:{ $0.shown && $0.kind == .keyboard && !$0.spots.isEmpty }) { return kbd }
            if desk.wins[0].shown { return desk.wins[0] }
            return desk.wins.reversed().first { $0.shown && !$0.spots.isEmpty }
        }()
        guard let w = targetWin, !w.spots.isEmpty else { return nil }
        let d = unit(V3(dir.x,dir.y,0))
        let d2 = V2(d.x,d.y)
        func project(_ s:Spot) -> V2? {
            let wp = w.pose.p + (w.pose.x*s.c.x + w.pose.y*s.c.y)*w.size - head.p
            guard let p = head.project(wp) else { return nil }
            return V2(min(0.96,max(-0.96,p.x)),min(0.56,max(-0.56,p.y)))
        }
        let currentIdx:Int? = {
            if let h = currentHit, desk.wins[h.index].id == w.id {
                if case .spot(let s) = h.part { return s }
                return snapToSpot(h.point,spots:w.spots,margin:0.08)?.spot
            }
            return nil
        }()
        guard let ci = currentIdx else {
            // Not on any spot yet: jump straight to the closest visible spot to current reticle.
            let best = w.spots.indices.compactMap { i -> (Int,Float,V2)? in
                guard let p = project(w.spots[i]) else { return nil }
                return (i,len(p - aim),p)
            }.min { $0.1 < $1.1 }
            return best?.2
        }
        let origin = w.spots[ci].c
        let next = w.spots.indices.compactMap { i -> (Float,V2)? in
            guard i != ci else { return nil }
            let diff = w.spots[i].c - origin
            let along = diff.x * d2.x + diff.y * d2.y
            guard along > 0.008 else { return nil }
            let perp = abs(diff.x * d2.y - diff.y * d2.x)
            guard along >= perp * 0.45 else { return nil }
            guard let proj = project(w.spots[i]) else { return nil }
            // Prefer aligned neighbors in the requested row/column.
            return (along + perp * 2.2, proj)
        }.min { $0.0 < $1.0 }
        return next?.1
    }
}

#if canImport(UIKit)
import GameController

/// Bridges live Bluetooth/MFi controllers (`GCDualShockGamepad` / `GCDualSenseGamepad` / `GCExtendedGamepad`) to `PadInput` + SwiftUI Home.
@MainActor final class PadHost {
    static let shared = PadHost()
    private(set) var controllerName = ""
    private(set) var connected = false
    private(set) var isDualShock = false
    private var prevHomeA = false, prevHomeClick = false

    private init() {
        refresh()
        NotificationCenter.default.addObserver(forName:.GCControllerDidConnect,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        NotificationCenter.default.addObserver(forName:.GCControllerDidDisconnect,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let pick = Self.bestController()
        connected = pick != nil
        if let pick {
            let ext = pick.extendedGamepad
            isDualShock = ext is GCDualShockGamepad || ext is GCDualSenseGamepad
            if ext is GCDualShockGamepad { controllerName = "DualShock 4" }
            else if ext is GCDualSenseGamepad { controllerName = "DualSense" }
            else { controllerName = pick.vendorName ?? "Controller" }
        } else {
            isDualShock = false
            controllerName = ""
        }
    }

    private static func bestController() -> GCController? {
        let list = GCController.controllers().filter { $0.extendedGamepad != nil }
        return list.first(where:{ $0.extendedGamepad is GCDualShockGamepad || $0.extendedGamepad is GCDualSenseGamepad }) ?? list.first
    }

    func sample() -> PadInput {
        guard let c = Self.bestController(), let gp = c.extendedGamepad else {
            if connected { refresh() }
            return PadInput()
        }
        if !connected { refresh() }
        var out = PadInput(
            connected:true,
            name:controllerName,
            isDualShock:isDualShock,
            leftStick:V2(gp.leftThumbstick.xAxis.value,gp.leftThumbstick.yAxis.value),
            rightStick:V2(gp.rightThumbstick.xAxis.value,gp.rightThumbstick.yAxis.value),
            dpad:V2(gp.dpad.xAxis.value,gp.dpad.yAxis.value),
            a:gp.buttonA.isPressed,
            b:gp.buttonB.isPressed,
            x:gp.buttonX.isPressed,
            y:gp.buttonY.isPressed,
            l1:gp.leftShoulder.isPressed,
            r1:gp.rightShoulder.isPressed,
            l2:gp.leftTrigger.value,
            r2:gp.rightTrigger.value,
            menu:gp.buttonMenu.isPressed,
            options:gp.buttonOptions?.isPressed ?? false,
            home:gp.buttonHome?.isPressed ?? false,
            l3:gp.leftThumbstickButton?.isPressed ?? false,
            r3:gp.rightThumbstickButton?.isPressed ?? false
        )
        if let ds4 = gp as? GCDualShockGamepad {
            out.touchpad1 = V2(ds4.touchpadPrimary.xAxis.value,ds4.touchpadPrimary.yAxis.value)
            out.touchpad2 = V2(ds4.touchpadSecondary.xAxis.value,ds4.touchpadSecondary.yAxis.value)
            out.touchpadClick = ds4.touchpadButton.isPressed
        } else if let ds5 = gp as? GCDualSenseGamepad {
            out.touchpad1 = V2(ds5.touchpadPrimary.xAxis.value,ds5.touchpadPrimary.yAxis.value)
            out.touchpad2 = V2(ds5.touchpadSecondary.xAxis.value,ds5.touchpadSecondary.yAxis.value)
            out.touchpadClick = ds5.touchpadButton.isPressed
        }
        return out
    }

    /// Detects rising Cross (`A`) or Touchpad Click edge for starting straight from the Home screen.
    func pollHomeStart() -> Bool {
        let p = sample()
        let edge = (p.a && !prevHomeA) || (p.touchpadClick && !prevHomeClick)
        prevHomeA = p.a; prevHomeClick = p.touchpadClick
        return p.connected && edge
    }
}
#endif
