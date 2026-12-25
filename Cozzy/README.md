# Cozzy AR 1.1

A native app. The real room through the camera, spatial Vision Pro–style glass windows that stay in place, and DualShock 4 (or MFi gamepad) control via Bluetooth or optional PC USB relay.
It shares only the bundle ID, the icon, the saved lens settings (`optics.v2`, read only) and the accepted v0.4 eye model with the old `App/`.

- `App/Core.swift`: 3D math, spatial windows, keyboard, cinema, and game rules. Plain maths, tested by `Tests/main.swift` on any computer.
- `App/Gamepad.swift`: DualShock 4 / MFi control engine (touchpad 1-finger cursor + jump gating, 2-finger/R-Stick scroll at cursor, D-pad focus hopping/scroll, Cross/R2 click & hold-drag, L1/R1 resize, Circle back, Square play/pause, Triangle bring-here, hold Options/Share exit, plus PC relay packet decoding).
- `App/Headset.swift`: runs the 60 fps stereo headset session. ARKit provides 6DoF room tracking and 60 fps passthrough.
- `App/QREye.swift`: lightweight on-demand QR code scanner active only while `My PC` is unpaired.
- `App/Faces.swift`: how each window looks and where its buttons are.
- `App/Web.swift`: YouTube, Anime, Movies and Browser. One live page, placed under an opening in the 3D picture for both eyes. Others pause.
- `App/PCLink.swift`, `PC/companion.py`, `PC/ds4.py`: the PC screen, audio, mouse/keyboard control, SteamVR pose streaming, and optional USB DualShock 4 relay over TLS on the same Wi-Fi.
- `App/Shaders.metal`, `App/Renderer.swift`: Vision Pro glass materials, v0.4 lens optics, stereo 3D floating reticle, and exit ring.
- `App/Report.swift`: a private numbers-only report that also notices a stuck screen.

`Tools/build.sh` runs tests and builds the unsigned IPA. `Tools/simulator.sh` captures simulator optical checks and UI screenshots; real tracking and controller play need the iPhone.
