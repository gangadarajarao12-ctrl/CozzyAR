# Stability plan and acceptance checks

## First priority — distinguish a pause from a crash

Capture a local, opt-in summary of session mode, app build, elapsed time, AR tracking state transitions, last exit reason and thermal state. For camera loss, suspend selection, release any remote drag and hide stale imagery immediately. On short gaps, wait for fresh, consistent frames and a new open-hand observation before accepting actions. On persistent loss or a genuine interruption, return to the launcher with a clear reason. Continue to stop on serious heat and at the existing break limit.

An unexplained return to the iOS Home Screen needs an app-specific crash or memory termination report. A return to the Cozzy launcher may be an intentional session exit. The current evidence cannot establish which happened.

## Second priority — measure the route from hand to display

The path is camera capture → Vision on a serial queue → main-thread observation → grip and pose recognizers → aim and hit test → UI update → GPU presentation. The browser branches into UIKit and WebKit before Metal draws the lounge.

| Measure locally | Why it matters |
|---|---|
| Frame timestamp, Vision start and finish, result acceptance and reason for rejection | Separates slow inference, skipped scans and a hand outside the field of view |
| Landmark age, identity reset, calibration step and action counts | Separates a visible fading hand from a usable gesture and identifies false repeats |
| Draw attempts, skipped encodes, GPU completion and presentation timing where available | Distinguishes animation hitches from an unchanged camera pose |
| Tracking state, yaw before and after a turn, window translation and recenter count | Separates heading drift from a position change or optical offset |
| PC frame arrival, decode, queue drops and presentation intervals | Separates Wi-Fi or encode delays from iPhone frame pacing |

Use a bounded in-memory buffer. Summarize median, 95th and 99th percentiles by mode with sample counts. Report intervals on the same device clock. An actual motion-to-photon claim requires an independent measurement. Avoid logging images, hand coordinates, pairing keys, page addresses or desktop contents.

## Third priority — make the control modes consistent

Keep calibration, gesture recognition and drawing separate. The wrist estimate remains visual only. Match hand preference across the hand test, launcher, browser and PC. Offer a clear headset preview, show when controls are off and cancel a held action before switching modes. In the browser, isolate page taps from the parent view and route each gesture to one recipient. Offer an explicit recovery path when a site requires touch.

## Device checks before replacing the existing installation

These are proposed tests. No results from the physical phone are claimed here. Use the phone outside the headset first. Stay seated for mounted checks. Stop on double vision, discomfort, abnormal heat or mismatched video.

| Stage | Test | Evidence to record |
|---|---|---|
| 1. Handheld | Show palm, hold pinch, fully release, pinch again, then fist. Repeat with a short occlusion and after returning from the launcher. | Correct prompt order, one selection per intended pinch, no phantom action after loss, recovery after reopening |
| 2. Headset | Compare Room and Orbit with one hand, then two hands. Try a slow and a faster turn toward the same reference. | Wrist stability, pointer ownership, position and heading errors, correct return after recenter. Keep lens settings fixed. |
| 3. Controls | Use the same launcher item with hand, head aim and gamepad separately. Drag a panel, lose tracking briefly and release. | One action per input, no unintended selection or stuck drag. Verify the controller can exit. |
| 4. Web | Search, scroll, open a result, change tabs, go back, play and pause on each site. Compare an ordinary local movie first. | Both eyes show matching moving content. Record site restrictions distinctly from navigation or render failures. |
| 5. Lifecycle | Reopen after a short interruption, repeat after loss of camera updates, compare the time of any exit with the recorded reason. | No stale image or input after interruption. A useful explanation appears on return. |
| 6. Windows | Start in view-only mode. Then test explicit control, drag release on disconnect and optional sound in a fresh session. Attempt a game only with the optional runtime and a compatible seated title. | End-to-end delay, eye order and stable head response. Stop if motion is delayed. No automatic registration or new sharing. |

## Release and rollback

Retain the original IPA, verified source and guide. Assign a new visible build number before offering an update. Keep the personal signing identity, bundle identifier and saved optical fields. Verify a clean launch and an in-place upgrade separately. A rollback would use the preserved release and the same signing path. Data compatibility across a downgrade still requires testing. No reinstall or deletion is part of this review.
