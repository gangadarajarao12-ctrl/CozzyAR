import Foundation

/// Pure-Swift 360° open-world exploration game ("Sky Islands VR") with full DualShock 4 gamepad support.
/// Terrain height math matches `worldHeight` in Shaders.metal exactly so player physics align with the 3D ground.
struct WorldCrystal: Equatable {
    let id: Int
    var pos: V3
    var collected = false
}

struct WorldPulse: Equatable {
    var pos: V3
    var vel: V3
    var age: Float = 0
    var active = false
}

struct WorldEngine {
    enum TimeOfDay: Int, CaseIterable, Equatable {
        case day = 0
        case sunset = 1
        case night = 2

        var label: String {
            switch self {
            case .day: return "Daylight"
            case .sunset: return "Golden Sunset"
            case .night: return "Aurora Night"
            }
        }
        var next: TimeOfDay { TimeOfDay(rawValue: (rawValue + 1) % 3) ?? .day }
    }

    enum Event: Equatable {
        case collected(count: Int, total: Int)
        case completed
        case jumped
        case pulsed
        case timeChanged(TimeOfDay)
        case reset
        case exit
    }

    static let seaLevel: Float = 0.0
    static let eyeHeight: Float = 1.65
    static let totalCrystals = 12

    var playerPos = V3(0, 4.5, 0)
    var playerVel = V3(0, 0, 0)
    var yawOffset: Float = 0
    var grounded = true
    var gliding = false
    var timeOfDay: TimeOfDay = .day
    var worldTime: Float = 0
    var crystals: [WorldCrystal] = []
    var pulse = WorldPulse(pos: V3(0, 0, 0), vel: V3(0, 0, 0), age: 0, active: false)
    private(set) var completedAnnounced = false

    private var prevJump = false
    private var prevPulse = false
    private var prevR1 = false
    private var prevReset = false
    private var prevBack = false
    private var prevMenu = false

    var collectedCount: Int { crystals.reduce(0) { $0 + ($1.collected ? 1 : 0) } }

    init() {
        reset()
    }

    /// Exact terrain heightfield matching `worldHeight(float2 p)` in `Shaders.metal`.
    static func terrainHeight(x: Float, z: Float) -> Float {
        let r2 = x * x + z * z
        let base = 1.85 * exp(-r2 / 2600.0)
        let w1 = sin(x * 0.075) * cos(z * 0.075) * 3.8
        let w2 = sin(x * 0.032 + 1.1) * cos(z * 0.038 - 0.7) * 5.6
        let w3 = sin((x + z) * 0.16) * 0.85
        let w4 = cos((x * 0.7 - z * 1.1) * 0.24) * 0.45
        return base + w1 + w2 + w3 + w4
    }

    /// Floor height player stands on (terrain above sea level, or shallow buoyancy at sea surface).
    static func floorHeight(x: Float, z: Float) -> Float {
        max(seaLevel + 0.15, terrainHeight(x: x, z: z))
    }

    mutating func reset() {
        let sx: Float = 0, sz: Float = 0
        let sy = Self.floorHeight(x: sx, z: sz) + Self.eyeHeight
        playerPos = V3(sx, sy, sz)
        playerVel = V3(0, 0, 0)
        yawOffset = 0
        grounded = true
        gliding = false
        pulse = WorldPulse(pos: V3(0, 0, 0), vel: V3(0, 0, 0), age: 0, active: false)
        completedAnnounced = false
        crystals = (0..<Self.totalCrystals).map { i in
            let ang = Float(i) * (2.0 * Float.pi / Float(Self.totalCrystals)) + 0.25
            let dist: Float = (i % 2 == 0) ? 16.0 : 34.0 + Float(i % 3) * 10.0
            let cx = sin(ang) * dist
            let cz = -cos(ang) * dist
            let cy = Self.floorHeight(x: cx, z: cz) + 2.1 + Float(i % 3) * 0.85
            return WorldCrystal(id: i, pos: V3(cx, cy, cz), collected: false)
        }
    }

    /// Returns world orientation basis combining physical head pose and smooth right-stick yaw turn.
    func viewBasis(head: Pose) -> (x: V3, y: V3, z: V3) {
        let c = cos(yawOffset), s = sin(yawOffset)
        func rotY(_ v: V3) -> V3 { V3(v.x * c + v.z * s, v.y, -v.x * s + v.z * c) }
        return (rotY(head.x), rotY(head.y), rotY(head.z))
    }

    /// Horizontal forward & right movement vectors in world space.
    func moveBasis(head: Pose) -> (forward: V3, right: V3) {
        let basis = viewBasis(head: head)
        let fwdRaw = -basis.z
        let fFlat = V3(fwdRaw.x, 0, fwdRaw.z)
        let f = len(fFlat) > 0.05 ? unit(fFlat) : V3(-sin(yawOffset), 0, -cos(yawOffset))
        let r = unit(cross(f, V3(0, 1, 0)))
        return (f, r)
    }

    /// Nearest uncollected crystals (up to `limit`) formatted for Metal `u.orb` rendering.
    func nearestCrystalOrbs(limit: Int = 7) -> [(pos: V3, color: V3, radius: Float)] {
        let active = crystals.filter { !$0.collected }
            .sorted { len($0.pos - playerPos) < len($1.pos - playerPos) }
        let palette: [V3] = [
            V3(0.25, 0.95, 1.00),
            V3(1.00, 0.80, 0.25),
            V3(0.82, 0.45, 1.00),
            V3(0.35, 1.00, 0.65)
        ]
        return active.prefix(limit).map { c in
            let bob = sin(worldTime * 2.4 + Float(c.id) * 1.1) * 0.28
            return (V3(c.pos.x, c.pos.y + bob, c.pos.z), palette[c.id % palette.count], 0.72)
        }
    }

    mutating func step(dt rawDt: Float, input: PadInput, head: Pose) -> [Event] {
        let dt = min(0.05, max(0.001, rawDt))
        worldTime += dt
        var events: [Event] = []

        // 1. Exit / Reset / Time of Day edges.
        let backEdge = input.b && !prevBack
        let menuEdge = input.menu && !prevMenu
        let r1Edge = input.r1 && !prevR1
        let resetEdge = input.y && !prevReset
        let jumpEdge = (input.a || input.l2 > 0.55) && !prevJump
        let pulseEdge = input.x && !prevPulse
        prevBack = input.b
        prevMenu = input.menu
        prevR1 = input.r1
        prevReset = input.y
        prevJump = input.a || input.l2 > 0.55
        prevPulse = input.x

        if backEdge || menuEdge {
            events.append(.exit)
            return events
        }
        if resetEdge {
            reset()
            events.append(.reset)
            return events
        }
        if r1Edge {
            timeOfDay = timeOfDay.next
            events.append(.timeChanged(timeOfDay))
        }

        // 2. Smooth Right-Stick yaw turning (additive to real ARKit head tracking).
        if abs(input.rightStick.x) > 0.16 {
            let mag = (abs(input.rightStick.x) - 0.16) / 0.84
            let sign: Float = input.rightStick.x > 0 ? 1 : -1
            yawOffset -= sign * mag * mag * 1.95 * dt
        }

        // 3. Left-Stick movement along current look direction + R2 sprint / air-glide.
        let basis = moveBasis(head: head)
        var moveDir = V3(0, 0, 0)
        if abs(input.leftStick.x) > 0.14 || abs(input.leftStick.y) > 0.14 {
            moveDir = basis.forward * input.leftStick.y + basis.right * input.leftStick.x
            let m = len(moveDir)
            if m > 1 { moveDir /= m }
        }
        let boost = input.r2 > 0.45
        let maxSpeed: Float = boost ? 14.5 : 7.8
        let targetVx = moveDir.x * maxSpeed
        let targetVz = moveDir.z * maxSpeed
        let accel = ease(grounded ? 11.0 : 5.0, dt)
        playerVel.x += (targetVx - playerVel.x) * accel
        playerVel.z += (targetVz - playerVel.z) * accel

        // 4. Jump, gravity, and R2 glide physics (with downhill slope snapping when walking).
        let wasGrounded = grounded
        if jumpEdge && wasGrounded {
            playerVel.y = 8.4
            grounded = false
            events.append(.jumped)
        }
        gliding = !grounded && boost && playerVel.y < 0
        let grav: Float = gliding ? -2.4 : -17.5
        playerVel.y += grav * dt
        if gliding && playerVel.y < -2.2 { playerVel.y = -2.2 }

        playerPos += playerVel * dt
        // Wrap gently inside a huge 240 m × 240 m open world so player never falls into infinity.
        playerPos.x = max(-120, min(120, playerPos.x))
        playerPos.z = max(-120, min(120, playerPos.z))

        let groundY = Self.floorHeight(x: playerPos.x, z: playerPos.z) + Self.eyeHeight
        let snapDist: Float = (wasGrounded && playerVel.y <= 0 && !jumpEdge) ? 0.55 : 0.0
        if playerPos.y <= groundY + snapDist {
            playerPos.y = groundY
            playerVel.y = 0
            grounded = true
            gliding = false
        } else {
            grounded = false
        }

        // 5. Energy Pulse projectile fired straight along viewer gaze (`□` Square).
        if pulseEdge {
            let view = viewBasis(head: head)
            let aimDir = unit(-view.z)
            pulse = WorldPulse(pos: playerPos + aimDir * 1.4, vel: aimDir * 36.0, age: 0, active: true)
            events.append(.pulsed)
        }
        if pulse.active {
            pulse.pos += pulse.vel * dt
            pulse.age += dt
            if pulse.age > 2.2 { pulse.active = false }
        }

        // 6. Crystal collection (walk/glide within 2.5 m OR hit with energy pulse within 3.2 m).
        for i in crystals.indices where !crystals[i].collected {
            let cp = crystals[i].pos
            let nearPlayer = len(cp - playerPos) < 2.8
            let hitPulse = pulse.active && len(cp - pulse.pos) < 3.4
            if nearPlayer || hitPulse {
                crystals[i].collected = true
                if hitPulse { pulse.active = false }
                let count = collectedCount
                events.append(.collected(count: count, total: Self.totalCrystals))
                if count == Self.totalCrystals && !completedAnnounced {
                    completedAnnounced = true
                    events.append(.completed)
                }
            }
        }
        return events
    }
}
