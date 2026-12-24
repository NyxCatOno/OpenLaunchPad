# Development workflow

[Documentation index](README.md) · [Architecture/source map](ARCHITECTURE.md#source-map)

Run commands from the repository root. Requirements: Apple silicon, macOS 15+,
Xcode 26+, and Swift 6. XcodeGen 2.42+ is needed only to regenerate the project.

## Build the application

The Xcode scheme builds the short-lived launcher, embedded agent, and core
frameworks. SwiftPM builds only the core libraries.

```sh
xcodebuild -project OpenLaunchPad.xcodeproj -scheme OpenLaunchPad \
  -configuration Debug CONFIGURATION_BUILD_DIR="$PWD/Builds/runtime/frameworks" build
```

For a distributable Release build and local app launch, see the
[root README](../README.md#build-from-source). For signed updates/DMGs, use
[Releasing](RELEASING.md). Runtime checks use a separate framework directory so
they do not overwrite the outputs of a release build.

## Choose verification by change

| Change | Checks |
| --- | --- |
| Core models, persistence, discovery, geometry | `swift test` or an affected `--filter` |
| Targets, settings, resources, or schemes | Regenerate Xcode; build/test the affected scheme |
| Search, paging, drag, folders, icon/wallpaper ownership | Corresponding [runtime checks](../Tests/Runtime/README.md) |
| Visual timing, memory, actual device input | Runtime checks plus relevant manual acceptance from the [technical references](README.md#technical-references) |
| Documentation or agent routing | Resolve relative links, source paths, commands, and current version claims |

```sh
swift test
swift test --filter FolderMergeGeometryTests
swift test --filter LauncherLayoutStoreTests

xcodebuild -project OpenLaunchPad.xcodeproj -scheme OpenLaunchPad \
  -destination 'platform=macOS' test
```

`swift test` does not compile the UI or run `Tests/Runtime`. The Xcode test action
also runs the three core test targets, while compiling the application targets.
Do not infer visible animation quality from passing unit tests.

AppKit check coverage, shared compilation instructions, and graphical-session
prerequisites live in the [runtime index](../Tests/Runtime/README.md).
Documentation cleanup does not require running the application or its tests.

## Project generation and formatting

```sh
xcodegen generate
swiftlint lint --strict
swiftformat Sources Tests Package.swift --lint
```

Use the repository's `.swiftlint.yml` and `.swiftformat` conventions when those
tools are installed (verified with SwiftLint 0.65.1 and SwiftFormat 0.63.0).
The checks cover production Swift, unit/runtime tests, and `Package.swift`;
format with `swiftformat Sources Tests Package.swift` before linting.
SwiftFormat requires at least 0.63.0. Its local exceptions preserve explicit
control flow, `await`/`try` boundaries, named generic parameters, and
documentation-comment intent, and
keep multiline statement braces compatible with SwiftLint. Third-party,
generated/build output, and the local website are excluded.
Keep root view responsibilities in focused `LaunchpadRootView+*.swift`
extensions. The root view follows the same file and type length checks as
the rest of the app.

Regenerate only when changing `project.yml` or project
structure that requires it; avoid unrelated generated-file changes.

## Local data and diagnostics

- Saved layout: `~/Library/Application Support/OpenLaunchPad/Layout/LauncherLayout.json`.
- `OPENLAUNCHPAD_LAYOUT_PATH`: runtime layout override; always set an isolated path
  for test harnesses. Never point a destructive fixture at the installed layout.
- `OPENLAUNCHPAD_PAGING_DIAGNOSTICS=1`: Debug-only `[PagingPerf]` logging in the
  agent; see [Paging performance](PAGING_PERFORMANCE.md#repeatable-checks).
- `zsh scripts/sample-agent-memory.zsh`: delayed read-only measurement of the
  running agent; see [Memory](MEMORY.md#manual-acceptance).

Keep regression tests and shared fixtures that cover behavior. One-off captures,
profiling output, compiled harnesses, and temporary layouts do not belong in the
test source tree. `LegacyLayoutMigrationFixture.swift` and
`FolderMergeScenarios.swift` are shared test inputs, not unused standalone tests.
