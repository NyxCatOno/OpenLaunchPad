# AppKit runtime checks

[Documentation index](../../docs/README.md) · [Build setup](../../docs/DEVELOPMENT.md)

These standalone checks compile production UI sources that are outside SwiftPM.
They supplement the core unit suite; Xcode's test action does not execute them.

## When to use these checks

Choose checks for a relevant application-code change or an explicit runtime
validation request. Documentation cleanup only needs documentation checks.
AppKit checks need a logged-in macOS graphical session even when they do not show
windows. Graphical checks below temporarily bring test windows forward; keep
other applications inactive during such a run. `AgentMemoryCheck` is a measurement
probe, not an assertion suite.

## Shared compilation recipe

Run from the repository root in **zsh**, with Swift 6 and `rg`. Build matching
frameworks only when runtime validation is needed:

```sh
xcodebuild -project OpenLaunchPad.xcodeproj -scheme OpenLaunchPad \
  -configuration Debug CONFIGURATION_BUILD_DIR="$PWD/Builds/runtime/frameworks" build
```

Select one check by name. This common recipe links the production UI and adds the
folder scenario companion only when needed. Use a fresh isolated layout, and
remove compiled checks and fixtures afterward:

```zsh
check_name=SearchReopenCheck
check_dir=$(mktemp -d /private/tmp/openlaunchpad-runtime.XXXXXX)
framework_dir="$PWD/Builds/runtime/frameworks"
runtime_sources=("${(@f)$(rg --files Sources/OpenLaunchPad -g '*.swift' -g '!main.swift')}")
check_sources=("Tests/Runtime/$check_name.swift")
if [[ "$check_name" == FolderMergeCheck ]]; then
  check_sources+=(Tests/Runtime/FolderMergeScenarios.swift)
fi
(
  set -e
  trap 'rm -rf "$check_dir"' EXIT
  swiftc -swift-version 6 -parse-as-library \
    -F "$framework_dir" -framework AppCore -framework DisplayCore -framework LayoutCore \
    -Xlinker -rpath -Xlinker "$framework_dir" \
    "${runtime_sources[@]}" "${check_sources[@]}" -o "$check_dir/check"
  OPENLAUNCHPAD_LAYOUT_PATH="$check_dir/layout.json" "$check_dir/check"
)
```

Some checks create additional temporary directories themselves and manage their
own lifecycle. Never point a failure-injection fixture at the installed layout.
A nonzero failure count, crash, or interrupted run is not a pass.

## Offscreen assertions

| Check | Behavior covered |
| --- | --- |
| [CatalogRefreshCheck](CatalogRefreshCheck.swift) | Deferred refresh during drag/folder use, save-conflict recovery, partial discovery, icon changes, subfolder monitoring, launcher visibility and dismissal |
| [DragCommitCoordinatorCheck](DragCommitCoordinatorCheck.swift) | Both persistence/visual completion orders, exactly-once finalization, stale callbacks, failure/discard |
| [DragInteractionCheck](DragInteractionCheck.swift) | Drag phases, invalid commits, rollback, dismissal shielding, deferred pointer retirement, repeatable cleanup |
| [DragTargetResolverCheck](DragTargetResolverCheck.swift) | Folder acquisition, insertion fallback, approach suppression, stationary gutter dwell, missing targets, LTR/RTL cross-page slots |
| [DragVisualCoordinatorCheck](DragVisualCoordinatorCheck.swift) | Proxy-identity/token handoffs, replacement, late callbacks, idle retirement |
| [FolderPagingCheck](FolderPagingCheck.swift) | Selection/page ownership, drag order and edge-turn destinations, cache replacement, layer release, swipe tracking/settling, cancellation, exactly-once adoption |
| [FolderPresentationCheck](FolderPresentationCheck.swift) | Animation identity, stale completions, icon cancellation, layer/editor cleanup, preserving the active pointer owner |
| [GridKeyboardNavigationCheck](GridKeyboardNavigationCheck.swift) | Root key routing, initial/off-page selection, short/empty saved pages, page-local rows, stopping at the first/last page, LTR/RTL, packed search, unchanged persistence |
| [IconCacheScaleCheck](IconCacheScaleCheck.swift) | Original P3 image identity/bit depth, scale upgrades, late smaller loads, invalidation |
| [IconPrewarmCheck](IconPrewarmCheck.swift) | Folder-child priority, deduplication, catalog fallback, independent task cancellation |
| [OpacityCurveCheck](OpacityCurveCheck.swift) | Curve slicing, reversal, endpoints, normalized key times, every 1% opacity boundary |
| [PageSwipeLifecycleCheck](PageSwipeLifecycleCheck.swift) | Frame-coalesced root swipe, generation invalidation, cancellation, page/layer ownership at three widths |
| [ResolvedPageCheck](ResolvedPageCheck.swift) | Explicit page ranges, empty pages, packed search, match ranking and equal-name tie breaks, visible-to-persisted insertion mapping |
| [WallpaperCanvasCheck](WallpaperCanvasCheck.swift) | Shared image ownership, display geometry, accessibility, inverse-transform stability, no discovery/persistence |
| [WallpaperRasterCheck](WallpaperRasterCheck.swift) | Bounded material geometry, scale/clip modes, native plain menu rows, raster storage |

The small ownership/geometry checks can also be compiled with their relevant
production source files alone; the common recipe keeps one reproducible path
for the full set. Their assertions remain outside the SwiftPM targets.

## Graphical assertions

| Check | Behavior covered / prerequisites |
| --- | --- |
| [CrossPageDragCheck](CrossPageDragCheck.swift) | AppKit event dispatch, stationary edge dwelling, reverse travel, mid-transition release, single commit, bounded new pages, forward overflow; at least 16 installed apps |
| [FolderMergeCheck](FolderMergeCheck.swift) + [scenarios](FolderMergeScenarios.swift) | Directional merge/reorder, folder editing/extraction, real atomic-write failure and rollback; at least five columns and three complete app rows |
| [MenuBarOpeningAnimationCheck](MenuBarOpeningAnimationCheck.swift) | Production window opacity synchronization, full-width top coverage, pixel overlap, dismissal, Reduce Motion |
| [MultiDisplayAccessibilityCheck](MultiDisplayAccessibilityCheck.swift) | Two passes across connected screens in LTR/RTL, geometry/hit targets, keyboard, accessibility press, search reset, resource release; at least 40 installed apps |
| [PointerOwnershipCheck](PointerOwnershipCheck.swift) | Window-dispatched drag/release, source-button lifetime, folder paging/swipes, persistence failure and usable rollback; at least 40 installed apps |
| [ResetLaunchpadCheck](ResetLaunchpadCheck.swift) | Real menu callback, cancelled confirmation, canonical default/Utilities, single revision increment; complete catalog with at least three apps |
| [SearchReopenCheck](SearchReopenCheck.swift) | Outside-click dismissal, normal/rapid reopening, IME cancellation, page/grid/focus reset, preserving live search during display preparation |
| [UpdateCheck](UpdateCheck.swift) | Menu visibility, start after dismissal, end-session activation, no accidental checks; stand-in updater, no actual download/install |

Folder merge and pointer checks deliberately replace only their isolated layout
file with a directory to force persistence failure, then restore the fixture.
They do not inject global events or require Accessibility permission.

For display/accessibility changes, repeat the relevant checks with the real
system Reduce Motion setting enabled and disabled. The checks report the actual
preference; they do not toggle it. Counts vary with screens and preference.
An interrupted run or a nonzero failure count is not a pass.

## Memory measurement

[AgentMemoryCheck](AgentMemoryCheck.swift) creates a hidden production window,
discovers apps with its own temporary layout, waits for actual icon prewarming,
and prints physical footprint. It is a comparison probe with no memory ceiling;
a successful exit is not proof of acceptable visible memory use.

Compile `AgentMemoryCheck` with the shared recipe, adding `-O` to `swiftc` for
footprint comparisons. Its executable accepts `--cycle-displays` to repeat the
route across connected displays. For the visible case, use:

```sh
zsh scripts/sample-agent-memory.zsh
```

This command samples the already-running agent after eight seconds and saves
a read-only report under `Builds/`. Open the launcher on the target display and
leave it visible. See [memory acceptance](../../docs/MEMORY.md#manual-acceptance).

## Limits and test cleanup

These checks establish source-level AppKit ownership, event ordering, persistence,
and accessibility semantics. They do not measure compositor frame pacing, spoken
VoiceOver output, physical trackpad behavior, or actual updater installation.
Use the [technical references](../../docs/README.md#technical-references) for manual
acceptance and historical measurements.

The former one-off `ReadmeDemo.swift` capture fixture was removed after its media
was committed. The read-only memory sampler lives in `scripts/`, outside the test
suite. Keep assertion checks and the shared folder scenarios; use an isolated
temporary directory for new compiled harnesses and generated layouts.
