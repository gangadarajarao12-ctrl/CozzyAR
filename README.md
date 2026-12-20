# Cozzy AR

A personal, landscape iPhone app for a passive phone viewer. This is a development build for seated use. Use the phone outside the headset for setup, file selection, and websites.

## Getting started

1. Use your own Apple development signing identity. The packaged IPA is unsigned. With your iPhone unlocked and connected to Windows, open [iLoader](https://github.com/nab138/iloader), select the phone, and use its IPA import option for CozzyAR.ipa. Check that the device and account belong to you. Never share a pairing file, passcode, or verification code.
2. Follow the prompts on your own iPhone. A locally signed app can require [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) and trusting your developer identity. Developer Mode reduces device security. Stop if a prompt asks to trust an unfamiliar profile, revoke a certificate used by another app, or pay.
3. With a free personal team, expect [seven-day provisioning](https://developer.apple.com/help/account/basics/about-your-developer-account/). Direct iLoader installation alone does not renew automatically. [SideStore](https://docs.sidestore.io/docs/installation/prerequisites) is a separate optional workflow with its own local VPN, account, and refresh requirements. Its reliability on this phone is unverified.
4. Turn the phone sideways with the USB port on the right. In **Headset**, disable split view for an initial handheld check. **Check alignment** always shows two stationary targets. A tap exits the grid. Enable split view again before mounting.
5. Select **Orbit** to see the station or **Void** for a dark background. **Room** mirrors one camera feed to both eyes. Keep the phone stationary when first entering, then double-tap to center. Remove the headset before standing or moving. Do not rely on video for awareness of obstacles. Stop at the first sign of discomfort, heat or double vision.

## Version 0.3

- The camera session now uses gravity-aligned ARKit tracking for the background and windows. Keep the back camera clear in a well-lit room. Double-tap while facing forward or press Triangle to recenter. A camera-free session uses orientation only. Windows are local to one session. The 0.2 alignment settings are retained.
- Choose **Check hands → Test with rear camera** outside the headset. Show a whole hand and pinch the mint index and gold thumb dots together. Look for **Pinch OK**. Tap to exit. The test runs independently of the headset pinch toggle. In the headset, head direction aims the ring and a pinch selects. A short message above the dock shows camera and hand status.
- Choose **Apps** in the headset or **Layout → Apps** in a movie. These shortcuts return to the handheld interface. Take the phone out before interacting. **Anime** opens Crunchyroll. YouTube and Crunchyroll use their websites, subject to site playback restrictions. The compass icon opens the current HTTPS link externally. Live web video is handheld only.
- Move preserves the initial grab offset. Aim at a nearby spot in the same direction first, then select again to place the window.

## Version 0.2 alignment

The [IRUSU Monster guide](https://www.irusu.co.in/how-to-use-irusu-monster-vr-headset-with-mobile-phone/) links a Monster-PlayVR Ultra Cardboard profile. It specifies 68 mm between lens centers, 45 mm screen-to-lens distance, 45 mm from the bottom tray, and radial coefficients 0.34 and 0.55. Cozzy uses those values with [iPhone 17 Pro Max display geometry](https://support.apple.com/en-us/125091). It assumes the bare 78 mm phone sits on the lower support. If your holder centers the phone instead, choose **Centered**. This is a starting profile, not an individual eye measurement.

Set **Lens centers** to the physical center-to-center spacing of the lenses after adjusting them. The two targets use a gold center dot inside a mint circle. **Fine alignment** lets you move each side independently in millimeters. **Reset IRUSU alignment** restores the starting profile. Do not force your eyes to combine the views. Remove the headset immediately if you notice strain, blur, or double vision.

**Match left and right panels** is on by default. It removes artificial panel depth and keeps both recorded eye images in stereo videos. **Lightweight rendering** reduces GPU resolution and camera analysis frequency. **Fixed screen** disables head following for virtual scenes and needs a controller to point at the dock. The grid, settings and basic controls are usable without the headset. The first 0.2 launch replaces earlier percentage-based optics. Notes and media progress are separate.

## Controls

| Action | Headset | DualShock 4 |
|---|---|---|
| Aim | Face the button with the central ring | Left stick |
| Select | Pinch thumb and index, then open them, or tap | Cross |
| Toggle dock | Tap or pinch outside a button | Circle |
| Recenter | Double-tap | Triangle |
| Play or pause | Cinema dock | Square |
| Scale | Layout → Bigger or Smaller | L1 or R1 |
| Leave | Hold anywhere on screen | Options |

A green reticle indicates recent hand visibility. To use optional two-hand resizing, pinch both hands in the camera view and change their separation. Aim away from the dock before starting. If you prefer a camera-free session, disable hand control and mapping, select Orbit or Void, and use the controller, dwell selection or touch.

Select **Layout → Move**, aim and select again to place. Move affects the clock when it is visible and the screen otherwise. Turn off the clock to move the movie. Double-tap to recover the original layout. The app returns to setup on backgrounding, a session interruption, serious thermal pressure or after 20 minutes.

## Cinema and Web

- Choose a local MP4 or MOV in Files, then optionally load a UTF-8 SRT with the library picker. For the first test use an ordinary landscape H.264 clip with AAC audio. Resume positions use filenames, so uniquely named videos work best. Playback support depends on the iOS decoder. Download remote files in Files first.
- Formats include flat, side-by-side, over-under and monoscopic equirectangular 180° and 360°. These are separate source layouts. Choose the matching one in Library. Reduce screen size for a tall image.
- **Library** also has an optional short local note. Clear its text to remove it. In the headset, look to the left to see it.
- **Web** is a handheld HTTPS browser. **Pin still** displays a snapshot of the current viewport. A snapshot is static. It cannot turn protected web video into a spatial movie. No Crunchyroll or DRM playback guarantee.
- Camera frames and hand detection stay on the iPhone. Browsing contacts the sites you choose. The optional Windows viewer connects only to a paired LAN endpoint. No analytics service.

## Optional Windows screen viewer

Use a trusted home network. The helper sends a live flat picture of the entire first monitor, including notifications. Close private content and enable Do Not Disturb first. Connect headphones and controller to the PC for PC games. This preview has no audio or remote input channel. It does not provide SteamVR or motion controllers.

1. In Windows PowerShell, run `./PC/Start.ps1` from this project. It prepares a local Python environment and installs the pinned libraries. If PowerShell does not allow scripts, use the Python commands below instead.
2. Check the selected private IP belongs to the PC on your home network, then type SHARE only when ready. Do not forward ports or share the pairing line. The session uses a new certificate and pairing secret each time.
3. Copy the complete one-session pairing line to your own iPhone privately. In **PC screen** paste it and select **View desktop**. Allow local network access if you choose to stream. The stream needs connectivity to port 8765 on your private network. Avoid public Wi-Fi.
4. Minimize the pairing window. Leave the headset session or press Ctrl+C in the companion to stop. A restart creates a new pairing line. The server stops after one client or one hour. The target is up to 720p at 24 fps, with actual performance dependent on network and CPU.

```powershell
python -m venv PC/.venv
PC/.venv/Scripts/python.exe -m pip install -r PC/requirements.txt
PC/.venv/Scripts/python.exe PC/companion.py --self-test
PC/.venv/Scripts/python.exe PC/companion.py --bind YOUR_PC_PRIVATE_IPV4
```

The self-test sends a synthetic image over TLS loopback and checks rejection of a wrong pairing secret. It never captures the desktop.

## Building

Open CozzyAR.xcodeproj in Xcode with an iOS 17+ SDK. Choose your personal team to run on a phone. The app uses Apple frameworks and includes its Metal source as a resource. If source files change, regenerate the project with `python3 Tools/project.py`.

On macOS run `bash Tools/build.sh` to test the Swift logic and package build/CozzyAR.ipa. Run `bash Tools/simulator.sh` for the landscape and stereo smoke checks. The GitHub workflow is manual only. It uses one standard macOS runner with a sixteen-minute timeout. Verify your remaining included GitHub usage and make sure paid overage is disabled before rerunning. Build artifacts expire after one day.

## Scope

The lounge is an original equirectangular environment. Repositioning uses the head-directed reticle. Camera sessions use position and orientation tracking where available. Room uses a single camera with optional ARKit mesh and depth collection, without a reconstructed stereoscopic view or persistent room map. A phone headset lacks dedicated tracked controllers and eye cameras. The simulator cannot establish real optical alignment, hand accuracy, camera latency, thermal behavior, PC game performance, or signing compatibility.

