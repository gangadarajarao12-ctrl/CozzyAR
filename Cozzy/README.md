# Cozzy AR 1.0

A new native app. The real room through the camera, glass windows that stay in place, and hands for control.
It shares only the bundle ID, the icon, the saved lens settings (`optics.v2`, read only) and the accepted v0.4 eye model with `App/`.

- `App/Core.swift`: gestures and window placement. Plain maths, tested by `Tests/main.swift` on any computer.
- `App/Headset.swift`: ARKit is the only source of picture, head position and distance.
- `App/HandEye.swift`: hand recognition on its own queue, one picture at a time.
- `App/Shaders.metal`, `App/Renderer.swift`: compiled at build time; the screen never waits for hands.
- `App/Report.swift`: a private numbers-only report that also notices a stuck screen.

`Tools/build.sh` makes the unsigned IPA. `Tools/simulator.sh` makes pictures only; real tracking needs the iPhone.
This first build has one window and one button on purpose.
