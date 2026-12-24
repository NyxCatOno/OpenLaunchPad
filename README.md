# OpenLaunchPad

[English](README.md) · [繁體中文](README.zh-TW.md) · [Website](https://openlaunchpad.gloamkit.net/)

**A fast, native Launchpad-style app launcher for modern macOS.**

Current release: **OpenLaunchPad 1.2.9 (build 12)**. [Folder recovery fixes](CHANGELOG.md#129-build-12--2026-12-25)

OpenLaunchPad gives Apple silicon Macs a familiar full-screen app grid with instant search, folders, drag-and-drop organization, and smooth paging. It is open source, local-first, and built with Swift, AppKit, and Core Animation.

<p align="center">
  <a href="https://github.com/NyxCatOno/OpenLaunchPad/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/NyxCatOno/OpenLaunchPad?display_name=tag&sort=semver"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple&logoColor=white">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%2B-black?logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

<p align="center">
  <img src="docs/assets/openlaunchpad-preview-20261018.png" width="1600" alt="OpenLaunchPad showing installed Mac apps with Developer and Utilities folders" />
</p>

<p align="center">
  <a href="https://github.com/NyxCatOno/OpenLaunchPad/releases/latest/download/OpenLaunchPad.dmg"><strong>Download OpenLaunchPad</strong></a>
  ·
  <a href="#install">Install</a>
  ·
  <a href="#first-launch">First launch</a>
  ·
  <a href="#build-from-source">Build from source</a>
  ·
  <a href="https://github.com/NyxCatOno/OpenLaunchPad/issues">Report an issue</a>
</p>

## See OpenLaunchPad in action

<p align="center">
  <img src="docs/assets/openlaunchpad-demo-20261125.gif" width="1000" alt="OpenLaunchPad live search, folder opening, drag-and-drop reordering, page navigation, and update check demo" />
</p>

A 20-second tour: search, open folders, reorder apps, move between pages, and check for updates.
Captured from the real app using an isolated demo layout and a local test update feed.

<table>
  <tr>
    <td width="50%"><img src="docs/assets/openlaunchpad-search-20261125.jpg" alt="Type to search installed apps" /><br />Type to search installed apps</td>
    <td width="50%"><img src="docs/assets/openlaunchpad-folder-20261125.jpg" alt="Open a folder in place" /><br />Open a folder in place</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/openlaunchpad-drag-20261125.jpg" alt="Drag an app to reorder the grid" /><br />Drag an app to reorder the grid</td>
    <td width="50%"><img src="docs/assets/openlaunchpad-update-menu-20261125.jpg" alt="Check for Updates in the search field menu" /><br />Check for Updates in the search field menu</td>
  </tr>
</table>

## Why use it?

OpenLaunchPad is for Mac users who miss a simple, visual way to open and organize apps. It keeps the classic full-screen launcher feeling, while making the behavior predictable: folders stay put, pages do not unexpectedly collapse, and your layout is saved locally.

| What you get | Why it matters |
| --- | --- |
| **Full-screen app grid** | Browse installed apps visually, with a layout that adapts to your display. |
| **Instant local search** | Find apps quickly without accounts, indexing services, or network calls. |
| **Folders and drag-and-drop** | Group apps, reorder pages, move items across pages, and keep the layout. |
| **Native macOS feel** | AppKit and Core Animation, with trackpad, mouse, and keyboard navigation. |
| **Private by default** | No telemetry, no login, no activation, and no mandatory internet connection. |

## Features

- Adaptive full-screen app grid
- Installed app discovery that follows new, removed, and updated apps, including apps in subfolders
- Instant local search with IME-aware input
- Folder creation and management
- Persistent drag-and-drop organization across pages
- Cross-page dragging with edge paging
- Trackpad, mouse, and keyboard paging
- Multi-display and mixed-scale display support
- Accessibility semantics, keyboard navigation, RTL layout, and Reduce Motion support
- Reset action for restoring the default launcher layout
- In-app updates through **Check for Updates** in the search field menu

## Requirements

- macOS 15 or later
- Apple silicon Mac, M1 or newer

Intel Macs are not currently supported.

## Install

1. Download the latest [`OpenLaunchPad.dmg`](https://github.com/NyxCatOno/OpenLaunchPad/releases/latest/download/OpenLaunchPad.dmg).
2. Open the disk image.
3. Drag **OpenLaunchPad.app** into **Applications**.
4. Open **OpenLaunchPad** from Applications.
5. Keep it in the Dock if you want one-click access.

## First launch

The official app and disk image are signed with Developer ID and notarized by Apple. On first launch, macOS may ask whether you want to open an app downloaded from the internet. Choose **Open** if you downloaded it from [GitHub Releases](https://github.com/NyxCatOno/OpenLaunchPad/releases/latest).

With the default Gatekeeper settings, you can leave **Privacy & Security** unchanged. If macOS cannot verify an older copy, download the latest disk image and replace the app in Applications.

## First use

OpenLaunchPad opens as a full-screen app grid. New apps installed into `/Applications`, `/System/Applications`, or `~/Applications`, or into their subfolders, are detected and added to the pane automatically. A deleted app leaves the grid at once. An app that an updater replaces returns to its place and folder.

OpenLaunchPad appears in the grid and search results. Select its icon to close the launcher. The background agent stays hidden.

Useful interactions:

- Type to search.
- Drag apps to reorder them.
- Drag one app onto another app to create a folder.
- Drag near the left or right edge to move across pages.
- Click outside a folder to close it.
- Use the reset action if you want to rebuild the default layout.

## Build from source

### Prerequisites

- Apple silicon Mac running macOS 15 or later
- Xcode 26 or later
- Swift 6
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.42 or later, only if you regenerate the Xcode project

### Build

```bash
git clone https://github.com/NyxCatOno/OpenLaunchPad.git
cd OpenLaunchPad

xcodebuild \
  -project OpenLaunchPad.xcodeproj \
  -scheme OpenLaunchPad \
  -configuration Release \
  CONFIGURATION_BUILD_DIR="$PWD/Builds" \
  clean build

open Builds/OpenLaunchPad.app
```

### Run tests

```bash
swift test

# Optional focused examples
swift test --filter FolderMergeGeometryTests
swift test --filter LauncherLayoutStoreTests/testReconcileAndCommitAppendsNewApplicationsToExistingLayout
```

The core suite currently contains 234 deterministic tests. For build/test
workflows, see [Development](docs/DEVELOPMENT.md). AppKit checks for window,
wallpaper, search, paging, drag, and menu-bar animation use the
[runtime instructions and coverage index](Tests/Runtime/README.md).

## Local data and privacy

OpenLaunchPad stores its layout locally at:

```text
~/Library/Application Support/OpenLaunchPad/Layout/LauncherLayout.json
```

OpenLaunchPad automatically imports compatible existing layouts on first launch and preserves the original files. An existing layout at the location above always takes priority.

OpenLaunchPad does not require an account and does not send analytics or telemetry. Layout data stays on your Mac. The app goes online only when you choose **Check for Updates**, which asks GitHub for the latest release.

## Architecture

OpenLaunchPad separates app discovery, display geometry, layout behavior, and presentation so each part can be tested independently.

```mermaid
flowchart LR
    Apps[Installed applications] --> AppCore[AppCore]
    Display[macOS displays] --> DisplayCore[DisplayCore]
    LayoutFile[Local layout JSON] <--> AppCore
    DisplayCore --> LayoutCore[LayoutCore]
    AppCore --> Agent[OpenLaunchPadAgent]
    LayoutCore --> Agent
    Launcher[OpenLaunchPad.app] --> Agent
    Agent --> UI[AppKit + Core Animation UI]
```

The visible app is a small launcher. The persistent UI lives in `OpenLaunchPadAgent`, which owns the full-screen window, icon rendering, search, paging, drag-and-drop, and accessibility behavior.

Use the [documentation index](docs/README.md) to find the relevant workflow.
[Architecture](docs/ARCHITECTURE.md) includes a source map;
[Memory](docs/MEMORY.md) and [Paging performance](docs/PAGING_PERFORMANCE.md)
explain ownership, historical measurements, and manual acceptance.

## Contributing

Bug reports and focused pull requests are welcome. Useful reports include your macOS version, Mac model, display arrangement, and a short screen recording for interaction issues.

Areas where feedback helps most:

- drag-and-drop feel
- folder creation and reordering
- unusual display scaling or multi-display setups
- app discovery edge cases
- keyboard and accessibility behavior

If OpenLaunchPad is useful to you, starring the repository helps more Mac users find it.

## License

OpenLaunchPad is available under the [MIT License](LICENSE).

OpenLaunchPad is an independent open-source project and is not affiliated with or endorsed by Apple Inc. macOS, Launchpad, and Apple are trademarks of Apple Inc.
