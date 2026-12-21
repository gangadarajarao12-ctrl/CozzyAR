# Cozzy AR v0.5 stability review

**Decision — keep this in testing.** Seven hand checks and four checks of recovery or gesture timing failed across two rounds. All 12 new checks, including one already passing, now pass on `a4ba94b`. Your iPhone still has the original v0.5. The changes below have only been exercised with synthetic inputs.

Current phase: 5 — targeted fixes and device verification. This review compares the [original v0.5 source](https://github.com/gangadarajarao12-ctrl/CozzyAR/tree/73fee99) to the [test branch](https://github.com/gangadarajarao12-ctrl/CozzyAR/tree/a4ba94b).

[What the user needs](reconstructed-spec.md) · [Evidence and tests](baseline-audit.md) · [Recommended fixes and acceptance tests](target-design.md)

## Scope

| Area | Entry points and boundaries | User impact |
|---|---|---|
| Hand control | `CozzyAR`, `Tracking`, `Motion`, `Spatial`, `HandRenderer` | Hand test, gestures, aiming, animation and drag |
| View and lifecycle | `Studio`, `Workspace`, `Renderer`, `OrbitLogic`, `Scene.metal.txt`, `Palette` | Both eyes, placement, interruptions, menus, games |
| Media | `WebDesk`, `PairedPreview`, `Player`, launcher and menus | Site navigation, protected playback, local cinema |
| PC | `DesktopLink`, `Remote`, `PC/` | Opt-in control, sound, pose and stereo transport |
| Delivery | `Tests/`, `Tools/`, workflows, prior releases and user feedback | What we can reproduce, build, verify and roll back |

## What is missing

Evidence refers to files at `73fee99`. Swift filenames are under `App/`. **Replay passed** means a deterministic test passed on the branch. **Open** means a gap remains. **Measure** means the code gives us a reason to investigate, but we have no measurement proving it caused your symptom. P1 affects core use, P2 affects diagnosis or reliability, P3 concerns optional capabilities. S, M and L are relative effort.

| ID | Area | Gap and evidence | Next action | Priority | Status |
|---|---|---|---|---|---|
| 01 | Code | A missing middle knuckle suppresses both palm and fist. `Spatial.swift:11`, `Tracking.swift:205` | Use neighboring knuckles and a consistent hold point. | P1 S | Replay passed |
| 02 | Code | The hand model needs a wrist. A lost joint could reappear when the rest of the hand began fading. `HandRenderer.swift:41`, `Motion.swift:74` | Use a short visual wrist estimate from two knuckles and expire missing tips monotonically. | P1 S | Replay passed |
| 03 | Code | Separate pinch attempts could count as one. Coaching acknowledged gestures in the wrong step. `Motion.swift:94–115` | Reset interrupted samples and accept only the current prompt. | P1 S | Replay passed |
| 04 | Code | Two 125 ms samples exceeded the 115 ms pinch window. The display and grip released on different deadlines. `Motion.swift:20–31`, `Tracking.swift:26`, `Spatial.swift:38` | Separate pinch and static pose timing. Exercise delayed input. | P1 S | Replay passed |
| 05 | Code | A small position change during lost tracking could shift windows on recovery. `OrbitLogic.swift:157–168` | Resume from the last displayed position. This addresses translation only. | P1 S | Replay passed |
| 06 | Design | Check hands forces detection with one hand and a wire model. The lounge obeys independent toggles. `Studio.swift:177–191`, `Workspace.swift:331–335`, `CozzyAR.swift:411–429` | Show the active configuration after calibration and offer an explicit matching headset preview. | P1 S | Open |
| 07 | Code | One missing or 300 ms old camera frame after the first four seconds ends the session. App inactivity and audio interruptions also call leave, sometimes silently. `Tracking.swift:122`, `Studio.swift:108–116,392–394` | Explain the exit reason. Suspend input, hide stale passthrough and require fresh frames before recovery. | P1 M | Open |
| 08 | Design | A hand reading can be accepted at 150 ms while finger aiming already expires at 120 ms. The visible hand can outlast both. `Tracking.swift:161`, `Motion.swift:69–75,180–181`, `Workspace.swift:320–359` | Give distinct feedback for detected, aimable and selectable. Measure capture-to-action delay and dropped observations. | P1 M | Open |
| 09 | Feature | Primary hand selection depends on the previous wrist and detection order. There is no explicit hand preference. `Tracking.swift:166–172,192–203` | Lock the active hand during a drag. Cancel on ambiguous identity. Test crossing hands and one-hand loss. | P1 M | Open |
| 10 | Technology | The live browser duplicates a fixed UIKit layer and exits the normal Metal draw path. The hand model disappears by design. `WebDesk.swift:40–59`, `Studio.swift:409` | Explain pointer mode and test both eyes with moving video. Keep the accepted lens profile. | P1 M | Open |
| 11 | Code | Handheld touch can reach both parent gesture recognizers and browser content. A synthetic click cannot handle every form, frame or player. `CozzyAR.swift:128–145`, `WebDesk.swift:232–250` | Isolate web touches. Test a single page action per input and add blocked-playback feedback. | P1 M | Measure |
| 12 | Feature | The offline page calls selection directly and tests one button. It does not exercise a real pinch, navigation or moving protected video. `WebDesk.swift:132–161`, `Tools/simulator.sh:22–30` | Test Find, Go, scrolling, switching tabs, Back, pause and a failed navigation. Check each live service separately. | P1 M | Open |
| 13 | Technology | Gravity leveling and position recovery cannot verify heading after fast turns. The app captures the first usable reference, including limited tracking. `Tracking.swift:123–142`, `OrbitLogic.swift:143–150` | Compare return-to-center error in AR and motion-only modes. Separate head rotation from panel movement. | P1 M | Measure |
| 14 | Feature | Draw callbacks can outnumber frames sent to the GPU. There are no latency percentiles, dropout counts or persistent exit reasons. `Motion.swift:123–134`, `Renderer.swift:94–103`, `Studio.swift:444` | Add a local timing summary with an explicit reset. | P1 M | Open |
| 15 | Code | Panel images and PC frames pass through CPU drawing and texture uploads in the render loop. `Workspace.swift:482–489`, `Renderer.swift:54–68`, `Studio.swift:428` | Profile main-thread time before optimizing. Reuse textures and avoid redundant transfers where measured. | P2 M | Measure |
| 16 | Feature | Scene restore distinguishes only part of the available catalog. The last blend is lost for several scenes. `Workspace.swift:106–121,202–206` | Store a stable scene ID and blend independent of optical defaults. Verify round trips. | P2 S | Open |
| 17 | Code | Two local movies with the same filename share a playback resume key. `Player.swift:64–78` | Use a local asset identity and verify with duplicate names. | P2 S | Open |
| 18 | Technology | One-monitor desktop input is limited. SteamVR uses a separate JPEG stream, fixed virtual eye spacing and no tracked controllers. `PC/companion.py:111–127`, `PC/controls.py:17–26`, `PC/stereo.py:64–76`, `PC/SteamVR/driver.cpp:64–65,110–113` | Measure a real connection, confirm virtual camera geometry and test a seated gamepad title. | P2 L | Open |
| 19 | Design | Mesh and depth can be enabled, but hand recognition uses 2D image points. There is no persistent room map or true finger depth. `Tracking.swift:69–73,125,232–274`, `HandRenderer.swift:4–7` | Document the boundary. Benchmark depth separately before changing the pipeline. | P3 L | Documented |
| 20 | Feature | The build and exit reason are hard to identify from user feedback. The launch screen shows a series label. The experimental binary still shares 0.5.0 build 5. `CozzyAR.swift:178–186`, `Info.plist:17–20`, `Tools/project.py` | Give the next candidate a separate build number and visible version. Preserve the bundle ID and existing settings. | P2 S | Open |

## What to keep

Keep v0.4 eye spacing, saved offsets and warp, the existing app identifier, local camera processing, separate PC opt-in, controller fallback and the thermal and break safeguards. The branch preserves these. A healthy grid alone cannot rule out problems during movement or video.
