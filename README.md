# Cozzy AR

A personal, landscape iPhone app for a passive phone viewer. This is a development build for seated use. Use the phone outside the headset for setup, file selection, and websites.

## Getting started

1. Use your own Apple development signing identity. The packaged IPA is unsigned. With your iPhone unlocked and connected to Windows, open [iLoader](https://github.com/nab138/iloader), select the phone, and use its IPA import option for CozzyAR.ipa. Check that the device and account belong to you. Never share a pairing file, passcode, or verification code.
2. Follow the prompts on your own iPhone. A locally signed app can require [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) and trusting your developer identity. Developer Mode reduces device security. Stop if a prompt asks to trust an unfamiliar profile, revoke a certificate used by another app, or pay.
3. With a free personal team, expect [seven-day provisioning](https://developer.apple.com/help/account/basics/about-your-developer-account/). Direct iLoader installation alone does not renew automatically. [SideStore](https://docs.sidestore.io/docs/installation/prerequisites) is a separate optional workflow with its own local VPN, account, and refresh requirements. Its reliability on this phone is unverified.
4. Turn the phone sideways with the USB port on the right. In **Headset**, disable split view for an initial handheld check. **Check alignment** always shows two stationary targets. A tap exits the grid. Enable split view again before mounting.
5. Select **Orbit** to see the station or **Void** for a dark background. **Room** mirrors one camera feed to both eyes. Keep the phone stationary when first entering, then double-tap to center. Remove the headset before standing or moving. Do not rely on video for awareness of obstacles. Stop at the first sign of discomfort, heat or double vision.

## Version 0.4

Open **Check hands → Test with rear camera** before putting the phone in the viewer. Use landscape with the USB port on the right. Hold your whole hand in good light in front of the uncovered rear camera. Look for the skeleton and the mint index and gold thumb markers. Bring the dots together until **Pinch OK** appears. Tap to leave. The test can run even when **Pinch to select in the headset** is off. Enable that switch for normal use.

The optical profile and saved alignment from 0.2 and 0.3 are unchanged. Use **Apps → More → Reset** for a misplaced panel. This resets panel positions, sizes and the sunset blend without changing lens alignment. The separate **Restore defaults** in Headset resets all lens settings.

### How to use the launcher

- Tap **Apps** before mounting or select **Apps** in the lounge. During a movie, use **Layout → Apps**. In a camera session, hold a steady open palm for just over half a second. Make a fist for about half a second to dismiss controls. Open the hand again to show the launcher.
- Point the index finger, wait for the highlight, then pinch thumb to index and open again. Disable **Point with your index finger** in Check hands if you prefer head aiming. Hand overlays can be hidden. The DualShock 4 left stick takes priority for two seconds after movement.
- Hold a pinch on a movie, clock, note or photo to move it and release to place it. Double-pinch the panel to bring it to the center. Repeat on that panel to restore it. Enable **Resize with two pinches** in Check hands to change size with both hands. Keep both hands fully visible. Try the controller shoulder buttons as a fallback.
- Use **More** for the clock, note visibility, reset, recenter, library, web and hand settings. Windows use gravity-aligned tracking with the camera and orientation alone without it. The layout is saved when you exit, relative to the direction you start in. Different layouts are saved for an empty lounge and for movies or PC sessions. No persistent room map is stored.

| Apps | What to do |
|---|---|
| Cinema | Select Room, Orbit, Void or Sunset. Less and More blend sunset into the scene in 20% steps. Room requires a camera session. Dim toggles automatic dimming and edge lighting for a playing movie or PC screen. Focus brings the primary panel forward and hides controls. |
| Photos | In Library choose 1–8 images for the photo tray. Enter orbit to open it. Select Previous, Next or Expand. Expand wraps a panorama into a curved view. Done keeps the image, Hide removes the panel. Images are downsampled and stay in memory for this app session. |
| Keys | Type a local note with the on-screen keyboard. Use 123 for numbers and punctuation. Done places the note in the lounge. Notes are capped at 180 characters. |
| Draw | Hold a pinch while moving your index finger. Controller Cross toggles drawing. Color, Undo and Clear affect only this session. Marks stay on a plane in the lounge. The canvas holds up to 64 strokes of 480 samples. |
| Objects | Drag to rotate the 3D cube or planet. Switch shape, spin and resize with the buttons. Controller Cross on the object rotates in steps. |
| Play | Point at stars to pop them or switch to Pinch Rush and pinch on the light. Both rounds last 30 seconds. Tap or Cross also scores while aiming. |
| PC | Mirror an ordinary Windows app, video or call to a floating screen. Start the app and control the call or game on Windows. Video calls use the PC camera and microphone. |
| YouTube / Anime | Open YouTube or Crunchyroll in handheld web mode. For a movable screen use the PC where supported. YouTube also has an experimental fixed preview. |

### YouTube headset preview

Choose **YouTube**, open a video or paste a YouTube HTTPS link into the address field, then select **Headset → Preview**. Tap Play on the left before mounting. One official embedded player is placed at both calibrated centers by the iOS compositor. The preview uses a fixed rectangular viewport without Metal lens correction, camera, gestures or head tracking. It cannot start if your current aperture is too small for a full embedded player. Some iOS video layers may show up only on one side or some videos may refuse playback. Check both views while handheld. If they differ, do not use the preview. Tap **Exit preview** and use regular web playback instead. Playback restarts when switching players.

The iPhone does not provide Vision Pro eye tracking, an external eye display, system app windows, native FaceTime inside the lounge or an Apple Persona. Seated use only. Camera delays, tracking loss and restricted playback are possible. The Xbox-style button labels in the underlying game controller framework are mapped to DualShock controls here.

## Version 0.2 alignment

The [IRUSU Monster guide](https://www.irusu.co.in/how-to-use-irusu-monster-vr-headset-with-mobile-phone/) links a Monster-PlayVR Ultra Cardboard profile. It specifies 68 mm between lens centers, 45 mm screen-to-lens distance, 45 mm from the bottom tray, and radial coefficients 0.34 and 0.55. Cozzy uses those values with [iPhone 17 Pro Max display geometry](https://support.apple.com/en-us/125091). It assumes the bare 78 mm phone sits on the lower support. If your holder centers the phone instead, choose **Centered**. This is a starting profile, not an individual eye measurement.

Set **Lens centers** to the physical center-to-center spacing of the lenses after adjusting them. The two targets use a gold center dot inside a mint circle. **Fine alignment** lets you move each side independently in millimeters. **Reset IRUSU alignment** restores the starting profile. Do not force your eyes to combine the views. Remove the headset immediately if you notice strain, blur, or double vision.

**Match left and right panels** is on by default. It removes artificial panel depth and keeps both recorded eye images in stereo videos. **Lightweight rendering** reduces GPU resolution and camera analysis frequency. **Fixed screen** disables head following for virtual scenes and needs a controller to point at the dock. The grid, settings and basic controls are usable without the headset. The first 0.2 launch replaces earlier percentage-based optics. Notes and media progress are separate.

## Controls

| Action | Headset | DualShock 4 |
|---|---|---|
| Aim | Point the index finger or use head aiming | Left stick |
| Select | Pinch thumb and index, then open them, or tap | Cross |
| Toggle dock | Tap or pinch outside a button | Circle |
| Recenter | Double-tap | Triangle |
| Play or pause | Cinema dock | Square |
| Scale | Layout → Bigger or Smaller | L1 or R1 |
| Leave | Hold anywhere on screen | Options |

A green reticle indicates recent hand visibility. D-pad up opens Apps. D-pad left and right adjust the sunset mix outside the launcher. To use optional two-hand resizing, pinch both hands in the camera view and change their separation. Aim away from the dock before starting. If you prefer a camera-free session, disable hand control and mapping, select Orbit or Void, and use the controller, dwell selection or touch.

Select **Layout → Move**, aim and select again to place. Move affects the clock when it is visible and the screen otherwise. Turn off the clock to move the movie. Double-tap to recenter the current arrangement. The app returns to setup on backgrounding, a session interruption, serious thermal pressure or after 20 minutes.

## Cinema and Web

- Choose a local MP4 or MOV in Files, then optionally load a UTF-8 SRT with the library picker. For the first test use an ordinary landscape H.264 clip with AAC audio. Resume positions use filenames, so uniquely named videos work best. Playback support depends on the iOS decoder. Download remote files in Files first.
- Formats include flat, side-by-side, over-under and monoscopic equirectangular 180° and 360°. These are separate source layouts. Choose the matching one in Library. Reduce screen size for a tall image.
- **Library** also has an optional short local note. Clear its text to remove it. In the headset, look to the left to see it.
- **Web** is a handheld HTTPS browser. **Pin still** displays a snapshot of the current viewport. A snapshot is static. It cannot turn protected web video into a spatial movie. No Crunchyroll or DRM playback guarantee.
- Camera frames and hand detection stay on the iPhone. Browsing contacts the sites you choose. The optional Windows viewer connects only to a paired LAN endpoint. No analytics service.

## Optional Windows screen viewer

Use a trusted home network. The helper sends a live flat picture of the entire first monitor, including notifications. Close private content and enable Do Not Disturb first. Keep game input and any call microphone on the PC. Optional sound streams Windows playback only and can include private audio and notifications. Use headphones to avoid feedback. The viewer has no remote input and does not provide SteamVR or tracked controllers.

1. In Windows PowerShell, run `./PC/Start.ps1` from this project. It prepares a local Python environment and installs the pinned libraries. If PowerShell does not allow scripts, use the Python commands below instead.
2. Check the selected private IP belongs to the PC on your home network, then type SHARE only when ready. Do not forward ports or share the pairing line. The session uses a new certificate and pairing secret each time.
3. At the Windows sound prompt, press Enter for silent video or type AUDIO to include all output audio. Copy the complete one-session pairing line to your own iPhone privately. In **PC screen** paste it and select **View desktop**. Allow local network access if you choose to stream. The stream needs connectivity to port 8765 on your private network. Avoid public Wi-Fi.
4. Minimize the pairing window. Leave the headset session or press Ctrl+C in the companion to stop. A restart creates a new pairing line. The server stops after one client or one hour. The target is up to 720p at 24 fps, with actual performance dependent on network and CPU.

```powershell
python -m venv PC/.venv
PC/.venv/Scripts/python.exe -m pip install -r PC/requirements.txt
PC/.venv/Scripts/python.exe PC/companion.py --self-test
PC/.venv/Scripts/python.exe PC/companion.py --bind YOUR_PC_PRIVATE_IPV4
```

Windows playback uses WASAPI loopback at 44.1 or 48 kHz. If unavailable the companion continues with video only. Sound can lag on a busy network. The self-test sends synthetic stereo PCM and an image over TLS loopback and checks rejection of a wrong pairing secret. It never captures the desktop.

## Building

Open CozzyAR.xcodeproj in Xcode with an iOS 17+ SDK. Choose your personal team to run on a phone. The app uses Apple frameworks and includes its Metal source as a resource. If source files change, regenerate the project with `python3 Tools/project.py`.

On macOS run `bash Tools/build.sh` to test the Swift logic and package build/CozzyAR.ipa. Run `bash Tools/simulator.sh` for the landscape and stereo smoke checks. The GitHub workflow is manual only. It uses one standard macOS runner with a sixteen-minute timeout. Verify your remaining included GitHub usage and make sure paid overage is disabled before rerunning. Build artifacts expire after one day.

See [third-party notices](THIRD_PARTY_NOTICES.md) for SK-Vision attribution.

## Scope

The lounge is an original equirectangular environment. Repositioning uses the head-directed reticle. Camera sessions use position and orientation tracking where available. Room uses a single camera with optional ARKit mesh and depth collection, without a reconstructed stereoscopic view or persistent room map. A phone headset lacks dedicated tracked controllers and eye cameras. The simulator cannot establish real optical alignment, hand accuracy, camera latency, thermal behavior, PC game performance, or signing compatibility.

