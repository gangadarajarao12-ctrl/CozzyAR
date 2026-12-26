# Cozzy AR — Project & New-PC Handoff

**Updated:** 26 December 2026
**Active Git Branch:** `rebuild/native-foundation` (`origin`: `https://github.com/gangadarajarao12-ctrl/CozzyAR.git`)
**Latest Verified iOS Build:** `v1.1.0` **Build `156`** (`app.cozzyar.personal`, unsigned `.ipa` built on `macos-26` CI via [.github/workflows/cozzy.yml](.github/workflows/cozzy.yml) and sideloaded in-place via iLoader).

---

## 1. Read This First (For AI Assistants & New-PC Sessions)

Follow [AGENTS.md](AGENTS.md) and the local ECC skills under [.agents/skills/](.agents/skills/):
- **Subject & Goal:** Free, native Swift + Metal **visionOS-style AR & VR Viewer** tuned for **iPhone 17 Pro Max** inside an **IRUSU Monster** headset, controlled with a **Sony PS4 DualShock 4** (`GCDualShockGamepad`) and optionally paired with a **Windows 11 PC** for Desktop/Xbox 360 gaming and **SteamVR** (`360°` / 3D).
- **No Hand Tracking:** MediaPipe / camera hand tracking was intentionally removed in `rebuild/native-foundation` in favor of DualShock 4 control. Do **not** re-add MediaPipe or broken vision-hand stubs unless explicitly requested.
- **Optics Rule (Critical):** Preserve the accepted `v0.4` optical profile (`optics.v2` in [Optics.swift](Cozzy/App/Optics.swift)). Never rewrite default offsets to force a test pass.
- **Honest Verification & Free CI:** Never claim physical iPhone, DualShock 4, Xbox `ViGEmBus`, or live SteamVR checks as passing unless actually executed on hardware after the final edit. Keep bundle ID (`app.cozzyar.personal`) unchanged so updates sideload **in-place** via iLoader without losing saved web logins. Never commit Apple IDs, UDIDs, private IPs, tokens, or pairing codes.

---

## 2. Implemented Architecture (`rebuild/native-foundation`)

### iPhone App (`Cozzy/App/`)
- **Spatial Home & Settings** ([CozzyApp.swift](Cozzy/App/CozzyApp.swift), [SettingsView.swift](Cozzy/App/SettingsView.swift)):
  - Vision-style two-column Home (**Spatial Room / Enter Your AR Desk**, `Start Cozzy AR`) + quick tiles (`360° & 3D Video`, `Web Accounts`, `Controller Map`, `Settings & Lenses`).
  - 5-tab `SettingsView` (`Lenses`, `Controls`, `Browser & Room`, `PC & SteamVR`, `Diagnostics`) synchronized via `@Observable AppConfigStore`.
  - Saved preferences (`CozzyPrefs` / `cozzy.prefs.v1` in [Core.swift](Cozzy/App/Core.swift)): pointer speed, invert Y, `desktopBrowser` (Desktop 720p default), `autoPCGamepad` (`PC Pad Auto`), `vrImmersive` defaults.
- **DualShock 4 Control Engine** ([Gamepad.swift](Cozzy/App/Gamepad.swift)):
  - Pure testable state machine (`PadInput`, `PadEngine`) driving all AR windows, web views, and VR playback.
  - **1-finger touchpad / Left Stick:** relative pointer aiming (`L2` precision slow mode).
  - **`✕` / Touchpad Click / `R2`:** select/click web & UI buttons, hold & slide pages or `360°` web video; hold `✕` on bottom pill bar to drag windows in 3D space.
  - **2-finger touchpad / Right Stick:** smooth scroll at cursor (or grab depth while dragging).
  - **`L1` / `R1`:** shrink / enlarge window (in VR playback, **`R1`** fires `.vrCycleMode` cycling `360° -> 360° 3D -> 180° 3D`).
  - **`□` / `○` / `△`:** Play/Pause, Back / exit 360°, Recenter windows & horizon.
  - **`Options` / `Share`:** tap `Options` for App Dock; tap `Share` for room mood; hold `Options` or `Share` to exit Home; **hold `Share + Options` (`0.8s`)** to toggle **Xbox 360 PC Gamepad Mode**.
- **ARKit, Metal Renderer & Live Calibration** ([Headset.swift](Cozzy/App/Headset.swift), [Renderer.swift](Cozzy/App/Renderer.swift), [Shaders.metal](Cozzy/App/Shaders.metal), [Optics.swift](Cozzy/App/Optics.swift)):
  - 60 fps passthrough room + ARAnchor spatial panels + floating floating `.hud` toast + spherical/SBS `360°` / `180°` Metal shaders.
  - Live Grid Calibration (`stepGridCalibration`): D-pad L/R adjusts separation (`±0.5 mm`), D-pad U/D adjusts focal (`±1 mm`), `L1`/`R1` adjusts warp (`±0.05×`), `△` resets, `✕`/`○` saves and exits.
- **Browser, VR Video & PC Link** ([Web.swift](Cozzy/App/Web.swift), [VRVideo.swift](Cozzy/App/VRVideo.swift), [PCLink.swift](Cozzy/App/PCLink.swift), [QREye.swift](Cozzy/App/QREye.swift), [Faces.swift](Cozzy/App/Faces.swift), [Report.swift](Cozzy/App/Report.swift)):
  - Desktop-mode `WKWebView` tabs, multi-tab UI, local/iCloud AVPlayer `360°`/`180°` spherical/SBS playback, TLS WebSocket PC client, QR-only pairing scanner.

### Windows Companion & SteamVR (`PC/`)
- **Guided Launcher:** [Start-PC.cmd](PC/Start-PC.cmd) -> [Start.ps1](PC/Start.ps1) (auto-creates `PC\.venv` requiring Python 3.12+ and installs [requirements.txt](PC/requirements.txt)) -> [companion.py](PC/companion.py):
  - **`[1] My PC`:** Low-latency desktop screen share, Windows audio, mouse/keyboard injection, plus live **Xbox 360 (`ViGEmBus` / `vgamepad`)** bridge ([controls.py](PC/controls.py), [ds4.py](PC/ds4.py)).
  - **`[2] SteamVR`:** QR window + live iPhone pose status gate (starts SteamVR only after `iPhone Cozzy VR CONNECTED!` to prevent SteamVR Error `108`) streaming via [stereo.py](PC/stereo.py) (`Local\CozzyStereo05`) to the native OpenVR HMD driver.
- **SteamVR HMD Driver** ([PC/SteamVR/](PC/SteamVR/)):
  - `driver.cpp` builds into `PC\SteamVR\cozzy\bin\win64\driver_cozzy.dll` (**not tracked in Git** — must be built with Zig or copied from the transfer bundle). Registered cleanly via `Driver.ps1 -Action Add` with SteamVR closed.

### Companion Project Outside This Repo: `DS4DualVR`
- A separate Windows project folder (`DS4DualVR`, **not inside this Git repo**) converts **one DualShock 4** into **two independently mapped virtual SteamVR Touch controllers** (`DS4DUALVR_LEFT` / `DS4DUALVR_RIGHT`) with shared Mahony IMU orientation, configurable button mapping, live 3D wireframe preview, and Cozzy AR SteamVR coexistence (`activateMultipleDrivers`).
- Inside `DS4DualVR`, `app\steamvr_setup.py` automatically finds this repo's `PC\` directory on any machine **once Cozzy's SteamVR driver is registered via `PC\SteamVR\Driver.ps1 -Action Add`**.

---

## 3. New Windows PC Setup Checklist

1. **Clone the right branch:**
   ```powershell
   git clone -b rebuild/native-foundation https://github.com/gangadarajarao12-ctrl/CozzyAR.git
   ```
2. **Install Windows prerequisites:**
   - **Git** + **Python 3.12+** (with `tcl/tk` / `tkinter` enabled).
   - **Steam + SteamVR** (for PC VR).
   - **ViGEmBus** driver (required by `vgamepad==0.2.0` for PC Xbox 360 controller emulation).
   - **iLoader** + Apple USB drivers (iTunes / Apple Devices) if sideloading `.ipa` files to iPhone from this PC.
   - *(Only if recompiling C++ drivers locally)* **Zig 0.14.1** (`PC\SteamVR\Build.ps1`) and/or **VS 2022 Build Tools C++ / CMake / Ninja** (`DS4DualVR\build.ps1`).
3. **Copy local-only assets from previous PC / transfer bundle:**
   - Copy `DS4DualVR\` (includes prebuilt `bin\ds4_engine.dll` and `driver_bundle\ds4dualvr\bin\win64\driver_ds4dualvr.dll`).
   - Copy `PC\SteamVR\cozzy\bin\win64\driver_cozzy.dll` (or run `PC\SteamVR\Build.ps1` with Zig).
   - Optionally copy `CozzyAR.ipa` (or download from GitHub Actions `rebuild/native-foundation`).
4. **Initialize Python & SteamVR drivers on the new PC (SteamVR closed):**
   ```powershell
   # 1. Initialize PC\.venv and dependencies (run Start-PC.cmd once; allow Windows Firewall for Python)
   # 2. Register Cozzy HMD driver (let DS4DualVR auto-discover CozzyAR\PC too):
   powershell -NoProfile -ExecutionPolicy Bypass -File ".\PC\SteamVR\Driver.ps1" -Action Add
   # 3. Launch DS4DualVR\run_app.bat -> "SteamVR / Cozzy / Logs" -> click "Register Driver + Multi-Driver"
   ```

---

## 4. Verification Commands

### Windows / Local Checks
```powershell
node Cozzy/Tests/web.mjs
PC\.venv\Scripts\python.exe PC/companion.py --self-test
# If Swift toolchain is installed locally on Windows:
swiftc -swift-version 5 Cozzy/App/Optics.swift Cozzy/App/Core.swift Cozzy/App/Gamepad.swift Cozzy/Tests/main.swift -o logic.exe
.\logic.exe
```

### iOS CI Build (Free `macos-26` Runner)
Pushes touching `Cozzy/**` or `.github/workflows/cozzy.yml` (or manual `workflow_dispatch`) run [Cozzy/Tools/build.sh](Cozzy/Tools/build.sh) and upload `CozzyAR-iPhone` (`CozzyAR.ipa` + `SHA256.txt`). Always prefer updating an existing iPhone install **in-place** via iLoader.
