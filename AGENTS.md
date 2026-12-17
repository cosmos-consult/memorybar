# MemoryBar contributor instructions for coding agents

MemoryBar is a native macOS 14+ menu bar app. It uses Swift, AppKit, SwiftUI, and macOS memory APIs. Docker is optional. It supports English and Russian through macOS bundle localization.

## Source map

| Path | Responsibility |
| --- | --- |
| `Sources/MemoryBar.swift` | App entry point, menu bar item, popover lifecycle, background sampling, and `--diagnose` |
| `Sources/MemorySampler.swift` | macOS counters, current-user process sampling, memory estimates, and project attribution |
| `Sources/ProjectBreakdown.swift` | Role detection and optional local Docker Compose sampling |
| `Sources/MemoryPopover.swift` | SwiftUI views, formatting, and swap activity |
| `Sources/Localization.swift`, `Resources/` | Localized UI strings, formats, and app names |
| `build.sh` | Native `.app` bundle, minimum macOS version, signing, and local installation |

## Working in the repository

- Preserve the distinction between physical RAM estimates for the current user, system-level memory pressure, and on-disk swap.
- Keep project detection independent of specific project names, account names, and checkout paths. Count Docker container figures in project rows and the Mac-side Docker process in the overall total. Keep Docker access scoped to supported local sockets.
- Keep process data on the Mac. Use sample values for committed screenshots. Remove real paths and account details from public diagnostic output.
- Keep the localization keys and format arguments in sync across English and Russian. Update `README.md` when user-facing behavior changes. Follow [CONTRIBUTING.md](CONTRIBUTING.md) for verification and pull requests.
- The build script installs into `$HOME/Applications`. Use the temporary home workflow in [CONTRIBUTING.md](CONTRIBUTING.md) when testing without replacing an installed copy.
- For a release, match the tag and downloadable ZIP to `CFBundleShortVersionString` in `build.sh`. A universal release must include `arm64` and `x86_64`. Verify the extracted app’s signature and publish a SHA-256 checksum alongside the ZIP. Keep app bundles and release archives out of Git.
