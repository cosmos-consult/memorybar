# Contributing to MemoryBar

## Report an issue

[Open a GitHub issue](https://github.com/cosmos-consult/memorybar/issues) and include your macOS version, chip architecture, MemoryBar version, and steps to reproduce the behavior. For project detection bugs, include the framework or runtime and a minimal example of the directory layout. Remove private names, paths, and credentials from public diagnostics and screenshots.

## Open a pull request

1. Fork `cosmos-consult/memorybar` on GitHub and clone your fork.
2. Create a branch from `main`, such as `fix/project-detection`.
3. Make the change and run the checks below. Keep the pull request focused on one change.
4. Commit and push your branch to your fork, then [open a pull request from the fork](https://docs.github.com/en/pull-requests/how-tos/create-pull-requests/creating-a-pull-request-from-a-fork). Set the base to `cosmos-consult/memorybar:main` and the head to your branch.
5. Describe what changed and how you tested it. For UI changes, attach a screenshot using sample data. Link any related issue.

## Run the tests

Use macOS 14 or later with Xcode 15 or newer, or the matching Command Line Tools. The tests use XCTest and Swift Package Manager and require no Docker daemon or external services.

```sh
swift test
bash -n build.sh
```

Add a regression test when changing memory accounting, process attribution, Docker parsing, or swap state transitions. Use fixture values for process trees and counters so the result does not depend on the machine’s current memory usage. See [the sampling architecture](docs/architecture.md) for the source layout.

## Smoke-test the app

Build into a temporary home directory to keep the test separate from your regular installation:

```sh
test_home="$(mktemp -d)"
app="$(HOME="$test_home" bash build.sh)"
"$app/Contents/MacOS/MemoryBar" --diagnose
open "$app"
```

Quit any running copy before opening the test build. Click the menu bar item and check that the popover updates and closes on an outside click or Escape. For project attribution changes, start a local project and check its role totals. For installation changes, run the build again and verify it updates the same app directory used by Login Items.

`--diagnose` can print your project paths. Review its output before sharing it publicly. For UI copy changes, update the English and Russian files in `Sources/Resources/` and check that both languages fit in the popover.
