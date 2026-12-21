# Cozzy AR project context

Read [HANDOFF.md](HANDOFF.md) first. Use the latest user request and current Git state. For a focused change, open just the relevant source, tests and ECC instructions. The original [review](docs/retro/v0.5/gap-register.md) and [requirements](docs/retro/v0.5/reconstructed-spec.md) are available for background.

The project uses selected [ECC 2.2.3](https://github.com/affaan-m/ECC/tree/58749dcbb288910eafe63fe521fe4180beb05596) Markdown skills under `.agents/skills/`. See [.agents/ECC-LICENSE.txt](.agents/ECC-LICENSE.txt). The selection is local to this repository. It does not require external hooks, integrations, accounts or a background service.

- For a review, use `brownfield-retrospective`, `product-capability` and `production-audit` as relevant. Trace behavior from user intent through the live code.
- For changes, use `tdd-workflow` and `verification-loop`. Use `latency-critical-systems` for capture, rendering and streaming. Use `swiftui-patterns` for launcher and settings work. The actual headset renderer uses Metal.
- Prefer the project's Swift tests and simulator scripts over generic package-manager examples. The Python companion has a local self-test. See [the setup guide](README.md).
- Preserve the accepted v0.4 optical profile and saved offsets. Report measured test results separately from phone and headset observations. Keep the iPhone usable without a PC for local activities.
- Keep builds private and within the user's free allowance. Keep signing details, device identifiers, network addresses, pairing codes and personal media out of reports and commits.
