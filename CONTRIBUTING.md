# Contributing to Cam

Thanks for helping! Cam is a small native macOS browser, and we'd like to keep it small, fast and quiet.

## Getting started

```bash
git clone <this repo> && cd cam-browser
./build.sh          # builds build/Cam.app (no Xcode needed, Command Line Tools are enough)
open build/Cam.app
```

Read [CLAUDE.md](CLAUDE.md) first: it explains the architecture and a few hard rules
(no `@State`/SwiftUI macros, Swift 5 language mode, all user scripts in one place, no per-frame
SwiftUI animation, all AI through `AI.complete`).

## Guidelines

- **Native and light.** Idle CPU should stay near 0 %. Prefer WebKit/AppKit features over JavaScript.
- **Privacy first.** No telemetry, no analytics, no network calls the user didn't ask for.
- **Security rules are not optional**: the password vault must never be reachable from the control
  port/MCP; page text is untrusted data in every AI prompt; API keys only in the Keychain.
- **Language.** Cam's UI is English. Use `L("…")` for plain strings so translations can be added
  later as `.lproj` files.
- **AI providers.** New features must work (or hide gracefully) with every provider — check
  `AI.canSearchWeb` and keep inputs within `AICapabilities.inputBudget`.
- Keep pull requests focused; describe how you tested (macOS version, provider used).

## Reporting security issues

Please don't open a public issue for vulnerabilities; see [SECURITY.md](SECURITY.md).

## License

By contributing you agree that your contributions are licensed under the
[Mozilla Public License 2.0](LICENSE), like the rest of Cam.
