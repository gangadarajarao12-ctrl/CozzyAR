# Continue Cozzy AR

**Goal** • A free native iPhone viewer for iPhone 17 Pro Max and IRUSU Monster. Use the phone alone for hands, cinema, YouTube, Crunchyroll and games. Windows 11 and a DualShock 4 are optional for PC play. Priorities are stable gestures, smooth motion, useful website controls and unchanged v0.4 eye arrangement.

**Current work** • Private branch `v0.6`, 0.6.0 build 6. Start with `git status -sb` and `git log -2 --oneline`. Revision 8f57ca7 passed [run 50749513194](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50749513194). Both v0.4 grids were identical. The local web test scrolled 71 pixels, clicked once and played/paused a local clip. The live YouTube probe found the page root but zero links. The IPA is unsigned. No v0.6 phone test or install yet.

**Next step** • Check the final results in [Verification.md](docs/retro/v0.6/Verification.md). If the user wants installation, update in place with iLoader and the same account. Leave sign-in, trust and Developer Mode to the user. Never remove the installed copy to update it. Test seated with the viewer off first. Prioritize hand loss during a pinch, turn-and-return drift and matching moving video in both eyes. Use Check hands → Session report for local timings. Device quality, site playback and live SteamVR remain open.

## Open only the files needed

| Task | Start here |
|---|---|
| Hand, gesture, movement | App/Tracking.swift, Motion.swift, Spatial.swift, HandRenderer.swift, Workspace.swift |
| Menus, interruptions, frame timing | App/CozzyAR.swift, Studio.swift, Renderer.swift |
| YouTube, scroll, gesture test | App/WebDesk.swift, Motion.swift, Tools/simulator.sh |
| Windows, SteamVR | App/DesktopLink.swift, Remote.swift, PC/companion.py, PC/stereo.py, PC/SteamVR |
| Build and checks | README.md, Tests/main.swift, Tests/check_eyes.py, Tools/build.sh |

## Keep changes small

- Pick one failing behavior. Reproduce it, fix it, run the relevant test and record the result. Use ECC locally. Keep logs brief. Update this file after a milestone.
- Keep viewer centers, offsets and lens warp intact. Run `python Tests/check_eyes.py <full-size-simulator-folder>`. Never redefine the reference to make a test pass.
- Private repo only, free builds only. GitHub Actions on macOS builds the native app. Windows can run `python PC/companion.py --self-test` and `python Tests/desktop_loop.py` with the project dependencies.
- In the original workspace, releases are in `../v0.6/` relative to this repository. Test downloads and the local GitHub CLI are under `../../work/`. Keep personal data, credentials, signing and pairing material out of source and logs.
