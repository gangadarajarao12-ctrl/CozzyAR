# Cozzy AR 0.6.0 (6) verification

**Candidate for a seated iPhone test.** The IPA needs signing. Keep the installed copy until you can update it in place. Camera quality, comfort and real-world motion response cannot be determined from simulator captures.

## All 20 findings

The numbers follow the [v0.5 review](https://github.com/gangadarajarao12-ctrl/CozzyAR/blob/4ecdb74/docs/retro/v0.5/gap-register.md). Replay means synthetic observations. Simulator means a virtual iPhone.

| ID | Change | Evidence and limits |
|---|---|---|
| 01 | Use neighboring knuckles when the middle one drops out. | Palm and fist replays passed. |
| 02 | Estimate a hidden wrist briefly for display. Expire lost fingertips. Show a wire hand in Room. | Wrist and fingertip replays passed. The estimate cannot make selections. Physical occlusion still needs a phone test. |
| 03 | Restart interrupted calibration, enforce the active prompt and save after the final fist. | Interrupted-pinch and wrong-step replays passed. |
| 04 | Apply one 145 ms input deadline, with separate static-pose timing and visual fade. | Delayed pinch, release, reopening and stale pose tests passed, including 125 ms between samples. |
| 05 | Resume from the last displayed translation after tracking loss. | Replays for small recovery jumps and subsequent motion passed. |
| 06 | Explain the wire test in Check hands. Preview headset settings uses the actual options. | Settings captured in simulator. Real permissions and camera behavior still need the phone. |
| 07 | Cover stale video, cancel held interactions and wait for two fresh frames. End after four seconds of lost frames. Record the exit reason. | Recovery and timeout logic passed. Physical interruptions and heating remain untested. |
| 08 | Show separate aim and pinch feedback. Stop dwell when aim expires. | Age boundary and dwell lockout passed. Real capture delay depends on the phone. |
| 09 | Prefer left, right or automatic hand selection. Use handedness and location to keep a grip. Cancel ambiguous input. | Reordered detections, missing owner and tied candidates passed. Camera crossings need a physical test. |
| 10 | Add a hand outline and colored pointer on the browser. Phone and VR share the tab. | The fixed browser keeps the accepted eye centers. It does not apply the lounge lens warp or room anchoring. |
| 11 | Filter parent gestures on web touches. Drag to scroll, click on release and report blocked playback. | The test uses separate drag and pinch inputs. Forms, native controls or sign-in may still need direct touch. |
| 12 | Exercise the browser locally and check public site shells separately. | See results below. Account login and protected video remain unverified. |
| 13 | Use a normal tracking reference, compensate for abrupt yaw changes on recovery and report peak and ending yaw. | Level horizon and recenter tests passed. A physical turn and return is still needed. Slow drift may remain. |
| 14 | Add opt-in frame and hand timing percentiles, skips, interruptions and PC decode times. | Bounded statistics passed. Presentation metrics run only on a device. Reports contain no camera images. |
| 15 | Cache static menus, move PC conversion off the drawing thread and reuse the Metal video texture path. Improve Windows frame pacing. | Simulator JPEG texture test and Windows timing below. Phone GPU cost remains unmeasured. |
| 16 | Remember scene and blend in each layout, with a virtual fallback when the camera is off. | Scene round trip, invalid name and camera fallback passed. |
| 17 | Identify local playback marks by a hash of the full URL. | Same filename in different folders passed. Older marks and moved files can start at the beginning. |
| 18 | Choose a Windows display and set optional SteamVR game IPD. The default is still 63 mm. | Pointer bounds, stereo, pose and driver property tests passed. No tracked motion controllers. Actual SteamVR games remain unverified. |
| 19 | Explain the difference between visible hands and depth tracking. | **Still limited.** The app estimates 2D finger joints. Mesh mode does not provide true finger depth or a persistent room map. |
| 20 | Show 0.6.0 (6) on the launcher and in settings. Preserve app identity. | The package retains app.cozzyar.personal and the existing viewer settings. |

## Windows test results

The driver and test harness were rebuilt on Windows with Zig 0.14.1 and the pinned OpenVR header. Three driver groups passed, including invalid IPD fallback, stale pose rejection and a D3D11 left-red/right-blue frame. Six companion groups passed, including rejected pairing, input bounds, release on disconnect, audio conversion and a stereo JPEG round trip over local TLS. The packaged companion passed again after extraction. No driver was registered. SteamVR was unavailable at the detected locations.

The moving desktop test generates a 1920 × 1080 pattern on a simulated second display. It checks pointer bounds at a negative origin and decodes 121 consecutive 1280 × 720 frames over a local encrypted connection. Windows event waits sometimes ran long. Sleeping to a frame deadline changed the following results with the same image settings.

| Run | Mean fps | Median interval | 95th percentile | 99th percentile |
|---|---:|---:|---:|---:|
| Before | 22.38 | 46.75 ms | 63.06 ms | 65.36 ms |
| After 1 | 30.09 | 33.65 ms | 44.27 ms | 47.38 ms |
| After 2 | 29.99 | 32.89 ms | 46.60 ms | 49.65 ms |
| After 3 | 30.07 | 32.97 ms | 45.68 ms | 49.61 ms |

All frames arrived in order. These are local intervals between decoded frames. Real desktop capture, Wi-Fi, iPhone display and game latency are outside this measurement.

## Build evidence

The project uses local ECC testing, performance, review and verification instructions. The [initial contract tests](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50734088332) exposed missing APIs. Subsequent builds identified a simulator-only Metal limitation and an unavailable Swift WebKit library. The corrected build verifies the standard WebKit dependency. The [first successful smoke run](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50738413095) still reported a failed scroll observation. The next build tests document movement and requires both playback and pause to pass.

## Final run

[Run 50749513194](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50749513194) passed for app revision 8f57ca7. The versioned release includes the same app and PC sources plus the final documentation.

- Swift tests passed, including continuous finger motion and fade at 60 and 120 simulated display steps per second. Coverage was 89.57% of lines in the three standalone logic files. This figure excludes the iPhone UI and runtime.
- Metal compiled. The iPhone 16 Pro Max simulator produced 18 image files. It passed workspace commands, note editing, games, 30 panel animation steps, double pinch, cinema, alignment and PC image conversion. No physical display rate is implied.
- Both 2868 × 1320 RGB alignment grids matched v0.4 with zero changed pixels. The custom test uses +2 mm left X and −1 mm right Y. The browser rectangles stayed within 0.3 pixel of their saved centers on each axis. The binocular local movie test preserved the left and right colors.
- A synthetic pinch-drag moved the offline page by 71 CSS pixels. A subsequent pinch produced exactly one click. Find, text editing, the Go search URL, Back closing the keyboard, tab switching, Phone and VR, simulated load failure feedback and local play/pause passed. The test does not cover every native touch interaction or history navigation.
- Separate temporary WebKit sessions requested both public home pages. The YouTube document reached complete with text and its root element, but no links were detected. Crunchyroll reached complete with text and 195 links. These probes did not sign in, search the live catalogs, play protected video or confirm moving pictures in both eyes.
- Checked the device IPA checksum against the build output, arm64 executable, bundle identity, shader and archive contents. SHA-256 is `7f19151a86d1d27b8a43f9c072700eb12fcc5b282ecb84eeed5f6146bae14852`.

## Remaining device checks

Use the phone outside the headset first. Check camera permission and the four hand prompts. Try a brief occlusion, a two-hand crossing and an intentional release. Check that both eyes show matching motion and that the view returns to center after turning. Remove the headset to use Phone mode or respond to system prompts. Stop if the views differ or feel uncomfortable. No physical installation was performed in this build session.
