# Cozzy AR 1.1

A native app. The real room through the camera, glass windows that stay in place, and hands for control.
It shares only the bundle ID, the icon, the saved lens settings (`optics.v2`, read only) and the accepted v0.4 eye model with the old `App/`.

- `App/Core.swift`: gestures, windows, keyboard and game rules. Plain maths, tested by `Tests/main.swift` on any computer.
- `App/Headset.swift`: runs everything. ARKit is the only source of picture, head position and distance.
- `App/HandEye.swift`: hand recognition on its own queue, one picture at a time. Also reads the PC pairing code.
- `App/Faces.swift`: how each window looks and where its buttons are.
- `App/Web.swift`: YouTube, Anime, Movies and Browser. One live page, placed under an opening in the 3D picture for both eyes. Others pause.
- `App/PCLink.swift`: the PC screen, sound and control, from `PC/Start-PC.cmd` on the same Wi-Fi.
- `App/Shaders.metal`, `App/Renderer.swift`: compiled at build time; the screen never waits for hands.
- `App/Report.swift`: a private numbers-only report that also notices a stuck screen.

`Tools/build.sh` makes the unsigned IPA. `Tools/simulator.sh` makes pictures only; real tracking needs the iPhone.

Not included: PC VR games. Protected films may stay black. The straight-edged live page follows the lens curve at eight points, so its edge can be slightly inside the curved window.
Everything here needs a first test on the phone.
