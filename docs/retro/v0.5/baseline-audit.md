# Evidence and test results

**Keep v0.5 in testing.** The user reports problems in handheld practice and the headset. The branch improves several reproducible behaviors, but camera performance, session exits, moving video and rotational drift still need a physical test. See the [20 findings](gap-register.md) and [device test plan](target-design.md).

## Evidence used

- The release history, user's requirements and feedback, the saved 0.1–0.5 packages and documentation, and the previous verification results. All five IPAs passed ZIP integrity and checksum checks. All 47 files tracked at `73fee99` matched the saved v0.5 source archive. The installed release was built from `c14091b`. The following commit added Windows support and documentation.
- SwiftUI, Metal, ARKit, Vision, Core Motion, AVPlayer, WebKit, the Windows Python companion, the C++ display driver, build scripts and private CI. Of 30 scanned source, test and workflow files in the baseline, no TODO, FIXME or HACK markers were found. The launcher changed in 11 commits, Studio in nine and Tracking in eight. The original standalone suite contained 104 precondition call sites. Some run in loops.
- SK-Vision's saved reference implementation uses MediaPipe, hand preference and separate targeting logic for pointing and pinching. Compare [the reference input loop](https://github.com/Sudhakaran7/SK-Vision/blob/6497e942abb6a6b8ff8512e02041a785a5d18e1c/index.html#L821-L905) with `Tracking.swift:165–172` and `Workspace.swift:338–359`. Cozzy uses Apple Vision and chooses the closest observed wrist when possible. No comparative device benchmark supports replacing the detector yet.
- Seven project-local ECC Markdown skills matched the downloaded ECC 2.2.3 archive at `58749dc`. No ECC hooks or external tools were activated. The review used the existing private build workflow. No camera recordings or personal accounts were provided to ECC.

## Regression evidence

Each row links to a private build. Tests run through `bash Tools/build.sh` on macOS. The Swift tests use synthetic joints and timestamps in `Tests/main.swift`. They begin after detection, so they cannot measure camera accuracy.

| Revision | Outcome |
|---|---|
| [00d7f6a](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50731968486) | Original v0.5 app code. Seven of eight new checks failed. A missing tip already expired correctly, but it could reappear during fade. |
| [1ffd948](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50732190447) | The first eight passed. Four additional checks failed on position recovery, motion after recovery, stale palm input and pinch release. |
| [c37e051](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50732329899) | The first timeout change broke an existing fist test at line 115. A 150 ms interval still needs to count toward a static fist. |
| [a4ba94b](https://github.com/gangadarajarao12-ctrl/CozzyAR/actions/runs/50732425901) | The static hold now permits 150 ms and breaks above 160 ms. The 145 ms grip timeout is independent. All 12 replay checks and the existing suite passed. Swift, Metal, the device build and the simulator succeeded. |

The 8 Hz test checks capture spacing in the pinch recognizer. A delayed render can still reject a pinch. A visual wrist estimate requires a previously observed wrist and two observed knuckles. It cannot generate a measured wrist for gesture classification. Window recovery preserves seated translation during interruptions. It cannot correct angular drift.

## Verification boundaries

| Check | Result and scope |
|---|---|
| Swift coverage | LLVM measured 538 of 603 lines, **89.22%** across three standalone logic files. Motion 95.26%, OrbitLogic 79.76%, Spatial 90.62%. Whole-app coverage remains unknown. The project has no separate configured lint target. |
| Simulator | 18 images reviewed by automated checks. Both 2868 × 1320 grids, default and deliberately adjusted, had zero changed pixels across v0.4, v0.5 and the branch. Stereo test colors appeared in the correct order. Both browser panels aligned within one pixel of the expected optical centers. The page test used one local HTML button. |
| Windows | `python PC/companion.py --self-test` and `python PC/SteamVR/TestDriver.py ../../work/dist05` passed seven groups covering synthetic input, pairing, disconnect release, audio conversion, poses, stereo transport and a D3D11 texture. No user input or desktop capture was used. The read-only driver check could not locate SteamVR in the configured or standard location. |
| Package | The unsigned branch IPA passed checksum, arm64, identifier, platform and shader checks. Its SHA-256 is `8c30f76362dd199f8043633ddacdd534480c2040fafeda074f09c7699cc777bb`. It still identifies as 0.5.0 build 5. It remains separate from the release package and was not installed. |
| Diff and privacy | `git diff --check` passed. Viewer formulas, paired browser geometry, Metal shader, permissions and PC source were unchanged. A limited local credential-pattern scan found no matches in the reviewed project files. This was not a comprehensive security audit. |
| Physical phone | The user confirmed glitches. No Cozzy crash report was found in the checked local device-log locations. There is no on-phone trace linking a symptom to a code path, no live site verification and no game session measurement. Device acceptance remains open. |

## Proposed decision record

Preserve the existing optics and platform choices during this repair. Evaluate better identity tracking, continuity through short camera interruptions, and actual frame timing before replacing the detector or stream transport. Give any future device candidate its own version. These are review recommendations, not previously recorded release decisions.
