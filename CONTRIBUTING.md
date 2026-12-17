# Contributing to MemoryBar

## Report an issue

[Open a GitHub issue](https://github.com/cosmos-consult/memorybar/issues) and include your macOS version, chip architecture, MemoryBar version, and steps to reproduce the behavior. For project detection bugs, include the framework or runtime and a minimal example of the directory layout. Remove private names, paths, and credentials from public diagnostics and screenshots.

## Open a pull request

1. Fork `cosmos-consult/memorybar` on GitHub and clone your fork.
2. Create a branch from `main`, such as `fix/project-detection`.
3. Make the change and run the checks below. Keep the pull request focused on one change.
4. Commit and push your branch to your fork, then [open a pull request from the fork](https://docs.github.com/en/pull-requests/how-tos/create-pull-requests/creating-a-pull-request-from-a-fork). Set the base to `cosmos-consult/memorybar:main` and the head to your branch.
5. Describe what changed and how you tested it. For UI changes, attach a screenshot using sample data. Link any related issue.

## Verify your change

Run on macOS 14 or later with Xcode or the Xcode Command Line Tools installed:

```sh
bash -n build.sh
xcrun --sdk macosx swiftc -swift-version 5 -typecheck Sources/*.swift
```

For a runtime check, build in a temporary home directory so the test leaves your installed copy in place:

```sh
test_home="$(mktemp -d)"
HOME="$test_home" bash build.sh
app="$test_home/Applications/MemoryBar.app"
"$app/Contents/MacOS/MemoryBar" --diagnose
open "$app"
```

Quit any running copy before opening the test build. Click the menu bar icon to verify that the popover opens, updates, and closes on an outside click or Escape. When changing project attribution, also run a relevant local project and check that its processes and memory appear under the expected roles.

When changing UI copy, update both `Resources/en.lproj/Localizable.strings` and `Resources/ru.lproj/Localizable.strings`. Check that both languages fit in the popover.
