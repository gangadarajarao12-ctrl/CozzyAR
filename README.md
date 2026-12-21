# Cozzy AR 0.6

A seated, landscape iPhone viewer with a local cinema, a gesture launcher, a two-tab headset browser, games and an optional Windows companion. The app is designed around the iPhone 17 Pro Max and IRUSU Monster. It uses the same saved lens profile as 0.4. It cannot take over the iOS Home Screen or run installed phone apps inside VR.

## Install or update

Use the 0.6 folder’s CozzyAR.ipa. The IPA is an unsigned arm64 build for a real iPhone. Use the same iLoader account and the same phone to update in place. Keep the existing app installed to retain its data. Import IPA in iLoader signs and installs the build. Handle your own Apple sign-in and device prompts. Stop on an unexpected identity, certificate revocation or charge. Check for **0.6.0 (6) / ORBITAL LOUNGE**. An installation with a free personal team is temporary and needs renewal.

## First minute with the phone out of the headset

1. Hold the phone sideways, charging port on the right. Uncover the rear lenses. Keep the top of your wrist and all five fingers visible in even light.
2. Choose **Check hands** or **Hands off**. Turn on **Pinch to select in the headset**, **Point with your index finger** and **Virtual hands in VR**. Choose Auto, Left or Right. This is a preference. The other hand can take over between gestures. Start with two-hand resize and dwell selection off.
3. Choose **Test with rear camera**. Allow Camera if asked. Show an open palm for about half a second. Then hold a thumb-to-index pinch until the calibration prompt changes. Separate the fingers fully, pinch once more, release, then hold a fist. When you see **Ready**, tap once to exit. The new calibration is saved after the final fist. If you leave earlier, the previous calibration stays active.
4. The small readout reports draw callbacks per second and completed camera scans per second. It does not measure the actual display refresh rate or motion latency. No images are saved by the hand test. The calibration is local to this iPhone.
5. Return to **Check hands → Preview headset settings** to open Apps with your actual options. The test always uses one outline even with headset hands off. Stay seated. Check both eyes before mounting. Remove the viewer to stand, handle the phone or respond to an unexpected prompt. Stop if you see double or feel uncomfortable. The Room camera has delay and limited depth. A stale camera pauses the picture and input. After two fresh exposures you can reopen your fingers and continue. If the pause reaches four seconds, the session ends. Leaving the app, an audio or AR interruption, high heat or the 20-minute break also ends it.

**Check hands → Session report** shows the last exit reason. Enable timing before a session and exit normally to see the last 240 samples per metric. The three numbers show typical, slow and very slow results (median, 95th and 99th percentiles). Metal timings exclude web content. Exposure to pinch ends at recognition, before drawing. No match includes empty camera views. Busy counts skipped scan opportunities. For a drift check, face a fixed object, recenter, turn and return to that object before exiting. Ending yaw only estimates error if you actually returned to the same heading. Reports stay on the phone. Clear report deletes them.

## Hands and windows

- Hold a still open palm to bring the launcher to you. Hold a fist to hide controls. Point, wait for the mint highlight, pinch your thumb and index finger, then release. The first selection needs an open hand. If tracking disappears, reopen your fingers before pinching again.
- Room can overlay a wire hand and fingertip markers. In low confidence the hand can still fade out after aim has already stopped. In virtual scenes, the app draws shaded fingers from the estimated joint positions. They approximate the hand. The camera cannot see through the viewer or reliably infer finger depth, hidden joints or the back of the wrist.
- Hold a pinch on a movie, clock, note or photo to move it. Release to place. Double pinch to center and repeat to restore. Turn on two-hand resizing after the single-hand gestures work. Pinch with both hands and change their separation. L1 and R1 also resize.
- Turn off **Point with your index finger** for head aiming with pinch confirmation. For hands-free dwell, enable the 1.5-second selection option. The left stick takes priority briefly after movement. For very shaky hands start with head aiming. Reset pinch calibration only if needed.
- Double-tap to recenter. Hold the phone screen outside a web panel to leave. **Apps → More → Reset** restores window layout. **Headset → Restore defaults** also resets lens settings. Keep your current lens settings. Use **Headset → Check alignment** for a stationary visual check.
- Aim and pinch outside controls to toggle the dock. In a movie open **Layout → Apps**. **Apps → More** offers Library, Web, Hands, Clock, Note, Space, Center, Reset and Exit. The arrangement is saved relative to your session’s initial direction. There is no persistent room map.

## YouTube, anime and websites

Choose **YouTube** or **Crunchyroll** directly on the home screen. In the launcher, use **YouTube**, **Anime** or **More → Web**. These routes open a live website in two aligned views. You can browse without a PC. The home screen’s **Web** tile remains the handheld browser and includes **Pin still** for static snapshots.

- Point and pinch a page item, then release. Hold a pinch and move up or down to scroll. You can also use the two arrow buttons at the bottom. On a paired controller use the left stick and Cross, with D-pad up/down for scrolling.
- **Find** brings up a virtual keyboard. Type a search or an HTTPS address, then select **Go**. **Tab** switches between two pages. **Back** goes back and **Home** returns to the starting site. **−** and **+** adjust the scale.
- **Play** asks an available inline video to play or pause. If playback is blocked, remove the viewer and choose **Phone**. Touch the same page directly. Choose **VR** to return to the same tab. In Phone mode hand commands pause. Check for matching moving pictures in both eyes outside the headset. Return with **Apps**, palm or Circle. Leaving the browser closes the session tabs.
- The browser is a fixed rectangular view at your existing lens centers. The lounge’s curved lens correction, virtual hand model and freely placed panels do not apply there. A light hand outline follows tracked joints when Virtual hands is on. The pointer turns orange on lost aim and mint when a pinch can be measured. Some page controls require a physical tap, and websites can restrict playback, login, embedded frames or protected video. Use the phone outside the headset for forms and sign-in. Use the PC desktop for a movable website window where supported.
- The offline test sends simulated hand samples to the recognizer and checks for one page click. It cannot verify live YouTube or Crunchyroll playback.

## Scenes, movies and games

**Apps → Cinema** offers Room, Orbit, Void, Sunset, Lake, Moon, Forest and Theater. Select a virtual scene, then use Less or More in 25% steps to blend it with your camera. Room and mixing require a camera session. Dim darkens the environment while a movie or PC stream is active. Focus centers the main panel. The scene and blend are remembered separately for sessions with a main panel and for the lounge. If the camera is off, a saved blend opens as a fully virtual scene.

**Library** opens local files. Use Flat for an ordinary video and choose the matching side-by-side, over/under, 180° or 360° format for other recordings. Load a UTF-8 SRT after loading a movie. Resume uses a local hash of the full file location. Older filename-only marks are ignored. Moving the file can start a new mark. Choose up to eight photos, then **Apps → Photos**. Previous and Next step through the tray. Expand wraps a panorama, Done keeps it visible and Hide removes it.

**Keys** edits a short local note. **Draw** uses a held pinch, or Cross to start and stop. Color, Undo and Clear affect this session. **Objects** lets you drag a cube or planet to rotate it. Shape swaps objects and Spin animates them.

**Play** starts Star Pop. Point at the rising stars. Switch starts Pinch Rush. **Night** starts Night Watch. Sweep your light over the forest and pinch the glowing-eyed shadow before it moves on. Cross also scores. These are short original mini-games. External games stay in their own apps.

## DualShock 4

For iPhone controls, pair with the phone. The left stick aims. Cross selects, Circle dismisses, Triangle recenters, Square toggles local playback, L1/R1 resize, D-pad up opens Apps, and Options exits. While browsing, D-pad up/down scroll. Pair the controller directly with Windows instead for PC games. A DualShock cannot provide two independently tracked motion controllers.

## Windows desktop

Use the extracted PC zip on a trusted home network. Close private windows and hide notifications. The selected monitor is shared, including anything newly opened. Turn off notifications and use a non-administrator account. One phone can connect per session. The PC script does not enable automatic startup or change firewall rules.

1. Run `./PC/Start.ps1` in PowerShell. Monitor 1 is the default. Use `./PC/Start.ps1 -Monitor 2` to share display 2. The pointer uses that same display. A private Python environment uses the pinned dependencies. Pick your PC’s private address on the same Wi-Fi as the phone.
2. At the first prompt press Enter for view only, or type `CONTROL` to allow mouse and limited keyboard input. Type `SHARE` when ready. Type `AUDIO` for Windows playback sound including notifications, or press Enter for silence.
3. Copy the entire private pairing line to your own phone. Keep it private. Minimize the console. Choose **PC screen → Connect to PC**. Local network access is needed. Restart the companion for a fresh pairing line after disconnects.
4. With input enabled, select **Control** on the iPhone dock. Point and pinch to click. Hold and swipe vertically to scroll. **Up** and **Down** also scroll. **Right** changes the next click. **Drag** toggles drag mode. Hold a pinch to move an item, release to drop it, then turn Drag off. **Type** opens a basic on-screen keyboard. **Arrange** returns to moving the floating window. Text entry supports lowercase letters, digits, selected punctuation, Space, Tab, Enter and Erase. Keep credentials, administrator dialogs and game controls on the PC.
5. Stop with Ctrl+C at the PC or leave the lounge. The PC stops after one session or an hour. The normal desktop targets up to 720p at 30 frames per second. Actual rate depends on capture, encoding and Wi-Fi. Audio uses the Windows playback device and can lag.

## Experimental SteamVR display

The optional 64-bit driver is included in the PC distribution. It was compiled and tested with simulated pose and stereo data. Live SteamVR detection, graphics adapter compatibility and game latency require a real game test. It uses the SteamVR virtual display and D3D11 shared texture interfaces. It cannot provide tracked hand controllers. Only try a seated title with gamepad support. Do not rely on it for standing or room-scale motion.

1. Leave the extracted package in a stable folder. Close SteamVR. From that folder run `./PC/SteamVR/Driver.ps1 -Action Check`. For a custom SteamVR location, add `-Runtime "D:\path\to\SteamVR"`. Check only inspects the existing runtime.
2. Registration is optional. `./PC/SteamVR/Driver.ps1 -Action Add` registers only the extracted driver folder. No registration is done by Start.ps1. To undo it, close SteamVR and run `./PC/SteamVR/Driver.ps1 -Action Remove` before moving the files.
3. Open Start.ps1 and choose `VR` at the first prompt. Confirm SHARE and choose audio. In Cozzy AR enable Split view, turn off Fixed screen, and connect via PC screen. The VR mode sends the phone pose and receives a stereo game image. It does not share the ordinary desktop. Start SteamVR after the phone connects. Check both eyes and head response before wearing the headset. If the waiting screen persists or the image lags, stop and close SteamVR. Leave the phone session and unregister the optional driver if necessary.
4. Game eye spacing remains 63 mm by default. The optional `./PC/Start.ps1 -GameIPD 63` accepts a whole number from 55 to 75 and sets the SteamVR driver property only. It leaves the iPhone optics untouched. The bridge uses a 1440 × 720 side-by-side JPEG stream and a local Windows shared buffer. The client applies the saved optics once. There is no motion prediction or asynchronous reprojection. Rates and latency are unverified. The production DLL and companion should be used only on a trusted Windows account.

## Engineering checks

On Windows, `python PC/companion.py --self-test` with the pinned dependencies accepts only loopback traffic and simulates clicks, audio and stereo frames. It does not capture a desktop or send real keystrokes. The source archive includes `python Tests/desktop_loop.py` for a moving, synthetic 121-frame test of the selected display. Rebuild the driver with `PC/SteamVR/Build.ps1` and Zig 0.14.1. The script checks the SHA-256 of the pinned OpenVR header. Use the optional -TestDriver switch to test the provider, stale pose handling, binocular viewports and synthetic D3D11 texture transfer with Python and Pillow installed. See PC/SteamVR/LICENSE-OpenVR.txt for Valve’s license. The source zip omits built DLLs.

On macOS run `bash Tools/build.sh` for Swift logic, shader compilation where available, and device packaging. Use `bash Tools/simulator.sh` for control tests and binocular screenshots. The final simulator probe opens the public YouTube and Crunchyroll home pages using temporary website data. It logs only page readiness, presence of text, link count and YouTube root detection. For the original 2868 × 1320 simulator profile, run `python Tests/check_eyes.py build` with Pillow to compare the full RGB grids to the accepted v0.4 images. The Xcode project is regenerated with `python3 Tools/project.py`. The workflow runs only on manual dispatch. Preserve a free allowance before requesting new runs.

The simulator cannot establish real hand quality, eye comfort, device temperature, game performance or live site compatibility. Lens calibration is stored separately from pinch calibration. See THIRD_PARTY_NOTICES.md for attribution.
