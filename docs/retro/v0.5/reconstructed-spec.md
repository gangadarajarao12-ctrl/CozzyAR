# What Cozzy AR needs to deliver

## User goal

Use an iPhone 17 Pro Max in an IRUSU Monster as a seated viewer. A hand should open the launcher, point, select once and move a panel predictably. The phone should handle ordinary viewing and local games by itself. Windows is optional for a full desktop or a compatible PC VR game. Keep the lens alignment the user accepted in v0.4, including their saved adjustments. Keep the project free.

The user reports glitches both in Check hands and in the headset. Their feedback covers missing hands, missed gestures, animation or menu lag, website trouble, drift or eye discomfort, and unexpected exits. No event trace identifies the cause of a specific incident. Earlier positive feedback on the eye arrangement is a reason to isolate the moving content before changing the optics.

## User journeys and current behavior

| Journey | Current implementation | Required outcome |
|---|---|---|
| Check hands | A rear camera session, wire hand, four prompts, local pinch threshold | Each prompt advances once in order. Explain missing landmarks. Keep existing calibration until a new attempt succeeds. |
| Start the lounge | SwiftUI launches a Metal view. Settings independently control detection, finger aiming, virtual hands and resize. | A successful hand test should lead naturally to usable hand control. Make disabled or unavailable controls visible. |
| Choose an app | An open palm opens a ring. The index aims, pinch selects, fist dismisses. Controller, head aim and dwell are alternatives. | No duplicate click, wrong target or action on loss. A second hand cannot steal the pointer or leave a drag stuck. |
| Move around | ARKit supplies the camera pose during camera sessions. Core Motion supplies rotation otherwise. Layout is stored relative to the initial view. | Keep a level horizon and predictable placement through short tracking gaps. Preserve independent left and right offsets. |
| Watch anime or browse | YouTube and Crunchyroll launch live WebKit pages. The separate Web tile opens handheld browsing. A static capture is available. AVPlayer handles local media. | Browse, scroll, select, play, pause and go back in the headset. Both eyes should show the same moving content at the intended centers. Explain site restrictions and recovery. |
| Play locally | Star Pop, Pinch Rush and Night Watch run inside the lounge. A DualShock 4 can act as a gamepad. | Keep games responsive and make exit and recenter reliable. A native iPhone game outside Cozzy runs separately. |
| Use Windows | The companion pairs over the local network. View-only is the default. Optional CONTROL enables limited input. Audio is separate. | A deliberate control action reaches the selected target once. Disconnect releases every held button. No surprise sharing. |
| Try PC VR | The optional display driver takes phone poses and returns stereo images. The controller pairs to Windows for games. | Demonstrate one compatible seated game with the correct eye order, stable motion and measured delay before calling this ready. |

## Constraints and boundaries

- The earlier Vision Pro comparison describes a desired interaction style. Cozzy has its own launcher, with no implementation for hosting arbitrary native iOS apps. Browser pages and the streamed Windows screen provide different levels of access. No protected-media bypass is in scope.
- Room mode uses a single camera image. The app estimates a hand from 2D joints. Enabling scene mesh or depth does not turn the fingers into depth-tracked controllers. The two optical centers describe the viewer. A game's virtual camera spacing is a separate measurement.
- The reported computer runs Windows 11 with an i5, RTX 3050 6 GB and 16 GB of RAM. The router brand alone says little about Wi-Fi delay. Performance is unmeasured on this setup.
- The install path uses private builds and personal signing with iLoader. Keep the app identifier and existing user data. A local test build and an installed build are separate states.
- Record only local timing and aggregate outcomes for diagnostics. Keep raw camera frames, account details, pairing lines, web content and desktop imagery out of the review. Preserve interruption, thermal and break safeguards.

## History and decision record

| Evidence | Observed decision | Consequence |
|---|---|---|
| `ca63b91` and `e44a34b` | Physical lens centers, distortion, stationary grid, gravity-level reference and session placement | Optical alignment and moving scene stability need different tests. |
| `f0138fd` and `c23f482` | Gesture launcher, local tools and paired video preview | Success on a stationary grid did not establish reliable hand control. |
| `eca9485`, `0fbafdb`, `c14091b` | Hand smoothing and calibration, additional scenes, browser and game | Several surfaces now depend on one camera and gesture pipeline. |
| `73fee99` | Opt-in Windows input, audio and experimental SteamVR display | Synthetic transport tests cover only part of the PC experience. |

These are reconstructed observations. Reasons for the exact timing cutoffs, the choice of primary hand after loss, and browser replication over a movable surface remain undocumented. Device measurements should guide those choices.

## Handoff

The replay fixes are ready for device evaluation after packaging under a distinct test version. The next implementation priority is local diagnostics and session recovery. A browser replacement or a new PC transport needs separate design and evidence of benefit.
