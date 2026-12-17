# MemoryBar

See how much RAM your apps, terminal commands, and local development projects use from the macOS menu bar. Click the menu bar number to see what’s using memory and whether macOS is actively swapping to disk.

[**Download MemoryBar 1.6 for macOS**](https://github.com/cosmos-consult/memorybar/releases/download/v1.6/MemoryBar-1.6-macOS-universal.zip) · [Release notes and checksum](https://github.com/cosmos-consult/memorybar/releases/tag/v1.6)

**Requires macOS 14 Sonoma or later.** The same download runs on Apple silicon and Intel Macs. The app supports English and Russian and follows your macOS language settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/memorybar-dark.png">
  <img src="docs/images/memorybar-light.png" width="432" alt="MemoryBar panel showing 5 GB of app RAM out of 16 GB, swap on disk, and separate memory bars for two development projects">
</picture>

*MemoryBar with sample projects and demo data.*

## What the numbers mean

- **Your apps and commands.** The menu bar number and the blue part of the RAM bar estimate the physical memory used by processes in your macOS account. Gray shows the file cache, macOS and other usage, and currently free memory.
- **Project breakdown.** Running projects get their own rows for frontend, backend, database, and other processes when MemoryBar can identify them. A Nuxt app that renders on the server in the same process appears as **Nuxt + SSR**.
- **Swap and memory pressure.** The swap card shows how much memory is stored on disk and highlights recent swap reads or writes. The pressure badge reports how hard macOS is working to make memory available.

Memory readings are estimates. Local Docker Compose containers can appear in the project breakdown when a supported local Docker socket is available. The Mac-side Docker process is already included in the overall number. MemoryBar samples locally and sends no telemetry. It runs under your account and needs no administrator privileges.

## Install

1. Download the ZIP from [GitHub Releases](https://github.com/cosmos-consult/memorybar/releases/latest) and unzip it.
2. Move **MemoryBar.app** to your Applications folder and open it. Look for its icon and memory reading in the menu bar.
3. The download is ad-hoc signed and has no Apple notarization. If macOS blocks the first launch, [review Apple’s instructions for apps from outside the App Store](https://support.apple.com/en-us/102445) or build locally using the steps below.

To start MemoryBar automatically, add it under **System Settings → General → Login Items & Extensions → Open at Login**.

## Build from source

Install Xcode or the Xcode Command Line Tools (`xcode-select --install`), then run:

```sh
git clone https://github.com/cosmos-consult/memorybar.git
cd memorybar
app="$(bash build.sh)"
open "$app"
```

`build.sh` installs the app for your Mac’s architecture and prints its path. Quit an existing copy before running the build so the next launch uses the new binary.

## Contribute

[Open an issue](https://github.com/cosmos-consult/memorybar/issues) to report a bug or suggest an improvement. To submit a change, see [Contributing](CONTRIBUTING.md) for the fork and pull request workflow. Run `swift test` on macOS. See [how sampling works](docs/architecture.md) for the architecture and [AGENTS.md](AGENTS.md) for coding agent instructions.

---

MemoryBar is the first tool [Cosmos Consult](https://dems.cc) has shared publicly. We built it to make it easier for anyone to see where their Mac’s memory goes.

[MIT License](LICENSE) · © 2026 Cosmos Consult
