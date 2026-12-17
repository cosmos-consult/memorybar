# How MemoryBar samples memory

MemoryBar is a SwiftUI popover hosted by an AppKit menu bar app. It runs under the current macOS account and uses native APIs. Its only optional external command is the local Docker CLI.

## From a sample to the menu bar

1. `MenuBarController` schedules a sample every two seconds on a utility queue. If a sample is still running, the next tick skips it. The controller applies each completed snapshot on the main actor.
2. `MemorySampler` reads physical memory and swap from the kernel. `SystemProcesses` reads the current user’s process list, process paths, and memory estimates. Processes can disappear or deny a read while the app samples them, so an individual process can be skipped. If the system counters or the whole process list are unavailable, the UI keeps its last snapshot and marks it stale.
3. `ProcessAttribution` finds a project from a process working directory, a database data directory, or the nearest parent with a known project. The closest repository or workspace marker takes precedence over a package marker. `ProjectRole` classifies known frontend, backend, database, and Nuxt commands. A child can inherit a role only within its assigned project. The same project name can appear in separate checkouts because the canonical root path is the identity.
4. `UsageGroups` adds native process memory and Docker container memory to project rows. The menu bar total includes only the native process contribution. That keeps the container figures from counting again on top of Docker’s Mac process.
5. `MonitorModel` tracks recent swap reads and writes by comparing kernel counters. It uses a monotonic clock for the activity window. The views render the latest snapshot, format memory for the active locale, and show reduced detail when optional information is unavailable.

## Reading the estimates

The app estimates a process’s RAM contribution from its physical footprint and resident memory. When macOS allows task memory statistics, the estimate subtracts compressed data from the footprint and caps the result at the resident size. Otherwise it uses the lower of the footprint and resident size reported by `proc_pid_rusage`. Kernel counters and process data are sampled at different times, so the resulting figures are approximate. The physical bar clamps the app and cache segments to available space. Memory pressure is reported separately by macOS, and swap refers to on-disk storage.

Docker sampling uses a supported local Unix socket and Compose labels for project attribution. It refreshes at most once every eight seconds. Commands have a time limit and an output limit. If Docker is absent or a call fails, the rest of the snapshot still renders.

## Where to make changes

| Change | Entry point |
| --- | --- |
| Kernel and process counters | `MemorySampler.swift`, `SystemProcesses.swift` |
| Project roots, ancestry, and roles | `ProcessAttribution.swift`, `ProjectBreakdown.swift` |
| Docker data and local command execution | `DockerProjects.swift` |
| Application and project totals | `MemorySnapshot.swift` |
| Swap activity and number formatting | `MonitorModel.swift` |
| Menu bar, popover, and diagnostic command | `MemoryBar.swift`, `MemoryPopover.swift` |
| English and Russian copy | `Sources/Resources/` |

Run `swift test` for deterministic tests before manually checking the menu bar on macOS. Tests cover accounting, project attribution, process argument decoding, swap transitions, Docker parsing and command timeouts, and localization. See [Contributing](../CONTRIBUTING.md) for a smoke test with an isolated install.
