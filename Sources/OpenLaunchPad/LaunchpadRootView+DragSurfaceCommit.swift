import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    func refreshCommittedPageCacheForCrossPageMergeIfNeeded(
        _ session: LaunchpadDragSession, keeping previewSurface: LaunchpadPageSurface, metrics: GridMetrics
    ) {
        guard session.hasCrossedPages else {
            return
        }

        switch session.target {
        case .application, .folder: break
        case .insertion, .pageInsertion, .outside: return
        }

        let items = resolvedItems
        let projection = pageProjection(metrics: metrics)
        let scale = window?.backingScaleFactor ?? 1
        let pageCount = projection.pageCount

        // The target page already owns the live, animated committed preview.
        // Cross-page merge only leaves the off-screen page cache stale (most
        // importantly the source page, which still contains the dragged root
        // item). Rebuild those hidden surfaces immediately from the committed
        // document while preserving the target page's presentation tree.
        for (pageIndex, surface) in pageSurfaces {
            guard pageIndex != currentPage || surface !== previewSurface else {
                continue
            }
            detachButtons(from: surface)
            surface.layer.removeAllAnimations()
            surface.layer.opacity = 0
            surface.layer.isHidden = true
            surface.layer.removeFromSuperlayer()
        }

        var refreshedSurfaces: [Int: LaunchpadPageSurface] = [:]
        refreshedSurfaces.reserveCapacity(pageCount)

        for pageIndex in 0 ..< pageCount {
            if pageIndex == currentPage {
                refreshedSurfaces[pageIndex] = previewSurface
            } else {
                refreshedSurfaces[pageIndex] = makePageSurface(
                    pageIndex: pageIndex, items: items, metrics: metrics, scale: scale, projection: projection
                )
            }
        }

        pageSurfaces = refreshedSurfaces
        activeSurface = previewSurface
        pageContentLayer = previewSurface.layer

        updatePageIndicator(pageCount: pageCount, metrics: metrics, scale: scale)
    }

    func adoptCommittedPreviewIfPossible(_ session: LaunchpadDragSession) -> Bool {
        let canAdoptTarget: Bool
        switch session.target {
        case .insertion, .pageInsertion, .application, .folder: canAdoptTarget = true
        case .outside: canAdoptTarget = false
        }

        guard canAdoptTarget, let previewSurface = session.previewSurface, let metrics = currentMetrics else {
            return false
        }

        // Only preserve the preview when it is an exact projection of the
        // document returned by the store.
        //
        // Cross-page folder merges refresh their off-screen page cache from the
        // committed document first, so the live target-page preview can be
        // adopted without rebuilding it. Partial-catalog and any future
        // mismatches still fall back to the safe full-rebuild path.
        let items = resolvedItems

        let projection = pageProjection(metrics: metrics)
        let pageCount = projection.pageCount

        guard pageSurfaces.count == pageCount else {
            return false
        }

        for pageIndex in 0 ..< pageCount {
            let candidateSurface: LaunchpadPageSurface? =
                pageIndex == currentPage ? previewSurface : pageSurfaces[pageIndex]

            guard let candidateSurface else {
                return false
            }

            let range = projection.range(forPage: pageIndex)
            let startIndex = range.lowerBound
            let endIndex = range.upperBound

            let expectedIDs: [LauncherLayoutItemIdentifier]

            if startIndex < endIndex {
                expectedIDs = items[startIndex ..< endIndex].map(\.id)
            } else {
                expectedIDs = []
            }

            // `entries` intentionally keeps object identity while tiles reflow,
            // so array order itself is not authoritative. `absoluteIndex` is.
            let actualIDs = candidateSurface.entries.sorted { $0.absoluteIndex < $1.absoluteIndex }.map(\.item.id)

            guard actualIDs == expectedIDs else {
                return false
            }
        }

        // The live preview is already the committed page.
        //
        // Rebuilding here would create another CALayer tree containing the same
        // icons while the preview's presentation tree is still retiring.
        if let cachedSurface = pageSurfaces[currentPage], cachedSurface !== previewSurface {
            detachButtons(from: cachedSurface)

            CATransaction.begin()
            CATransaction.setDisableActions(true)

            cachedSurface.layer.removeAllAnimations()

            cachedSurface.layer.opacity = 0

            cachedSurface.layer.isHidden = true

            cachedSurface.layer.removeFromSuperlayer()

            CATransaction.commit()
        }

        pageSurfaces[currentPage] = previewSurface

        activeSurface = previewSurface

        pageContentLayer = previewSurface.layer

        // A commit is allowed to replace the root surface while a spring-open
        // Folder is still on screen, but it must NOT change who owns the stage.
        // Apply the Folder visibility rule to the newly adopted surface before
        // returning so there is no one-frame root-grid flash.
        setFolderBackgroundVisible(openFolderID != nil, animated: false)
        setPageHitTargetsEnabled(openFolderID == nil)

        return true
    }
}
