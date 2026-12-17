# MemoryBar contributor instructions for coding agents

MemoryBar is a native macOS 14+ menu bar app. It uses Swift, AppKit, SwiftUI, and macOS memory APIs. Docker is optional. It supports English and Russian through macOS bundle localization.

## Start here

- Read [the sampling architecture](docs/architecture.md) for the source map and memory accounting rules.
- Run `swift test` and follow [the pull request and smoke-test instructions](CONTRIBUTING.md).

## Working in the repository

- Preserve the distinction between physical RAM estimates for the current user, system-level memory pressure, and on-disk swap.
- Keep project detection independent of specific project names, account names, and checkout paths. Count Docker container figures in project rows and the Mac-side Docker process in the overall total. Keep Docker access scoped to supported local sockets.
- Keep process data on the Mac. Use sample values for committed screenshots. Remove real paths and account details from public diagnostic output.
- Keep the localization keys and format arguments in sync across English and Russian. Update `README.md` when user-facing behavior changes. Follow [CONTRIBUTING.md](CONTRIBUTING.md) for verification and pull requests.
- The build script installs into `$HOME/Applications` and preserves the existing app directory for Login Items. Use the temporary home workflow in [CONTRIBUTING.md](CONTRIBUTING.md) when testing without replacing an installed copy.
- For a release, match the tag and downloadable ZIP to `CFBundleShortVersionString` in `build.sh`. A universal release must include `arm64` and `x86_64`. Verify the extracted app’s signature and publish a SHA-256 checksum alongside the ZIP. Keep app bundles and release archives out of Git.
