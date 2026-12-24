import AppCore
import AppKit
import LayoutCore

extension LaunchpadRootView {
    var resolvedItems: [ResolvedLaunchpadItem] {
        ResolvedLaunchpadItemFactory.makeItems(
            document: layoutDocument, applications: applications, query: searchField.stringValue
        )
    }

    var isSearchActive: Bool {
        !searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func moveSelection(_ movement: GridNavigationMovement) {
        guard !isPageTransitionActive, let metrics = currentMetrics else {
            return
        }
        let projection = pageProjection(metrics: metrics)
        guard
            let index = GridSelectionNavigator.nextIndex(
                from: selectedIndex, movement: movement,
                context: GridNavigationContext(
                    currentPage: currentPage, itemsPerPage: metrics.itemsPerPage, columns: metrics.columns,
                    itemCount: projection.items.count, isRightToLeft: metrics.isRightToLeft,
                    pageRanges: projection.ranges
                )
            )
        else {
            selectedIndex = -1
            updateSelectionAppearance()
            return
        }
        select(index: index, projection: projection)
    }

    private func select(index: Int, projection: ResolvedLaunchpadPages) {
        guard let page = projection.pageIndex(containing: index) else {
            return
        }
        let previousPage = currentPage
        selectedIndex = index
        currentPage = page
        pendingPageDirection = currentPage == previousPage ? 0 : currentPage - previousPage
        updateSelectionAppearance()
        needsLayout = true
    }

    func updateSelectionAppearance() {
        for surface in pageSurfaces.values {
            for entry in surface.entries {
                entry.selectionLayer.opacity = entry.absoluteIndex == selectedIndex ? 1 : 0
            }
        }
    }

    func changePage(by offset: Int, queuesDuringTransition: Bool = true) {
        guard interactivePageSwipe == nil else {
            return
        }
        if pageTransitionAnimator.isAnimating {
            if queuesDuringTransition {
                _ = pageTransitionAnimator.queueLatestIfAnimating(direction: offset)
            }
            return
        }
        guard let metrics = currentMetrics else {
            return
        }
        let count = pageProjection(metrics: metrics).pageCount
        guard count > 0 else {
            return
        }
        let nextPage = min(max(currentPage + offset, 0), count - 1)
        guard nextPage != currentPage else {
            return
        }
        pendingPageDirection = nextPage - currentPage
        currentPage = nextPage
        selectedIndex = -1
        needsLayout = true
    }

    func activateSelectedItem() {
        guard !isPageTransitionActive else {
            return
        }
        let items = resolvedItems
        guard items.indices.contains(selectedIndex) else {
            return
        }
        activate(items[selectedIndex])
    }

    private func activate(_ item: ResolvedLaunchpadItem) {
        switch item {
        case let .application(application): launch(application)
        case let .folder(folder): openFolder(folder.id, sourceFrame: folderSourceFrame(for: folder.id))
        }
    }

    func launch(_ application: ApplicationRecord) {
        // Opening the Dock launcher would toggle the agent again after dismissal.
        let isLauncher = application.bundleIdentifier?.caseInsensitiveCompare("org.openlaunchpad.OpenLaunchPad")
            == .orderedSame
        if isLauncher || NSWorkspace.shared.open(application.bundleURL) {
            requestClose()
        }
    }

    @objc func applicationButtonPressed(_ sender: AppTileButton) {
        guard !isPageTransitionActive, dragSession == nil, !isFinishingDragVisuals, !suppressesResignActiveDismissal
        else {
            return
        }
        launch(sender.application)
    }

    @objc func folderButtonPressed(_ sender: FolderTileButton) {
        guard !isPageTransitionActive, dragSession == nil, !isFinishingDragVisuals else {
            return
        }
        openFolder(sender.folderID, sourceFrame: sender.frame)
    }

    func searchDidChange() {
        cancelDragInteraction(animated: false)
        closeFolder(animated: false)
        resetPageTransition()
        pageScrollGesture = PageScrollGesture()
        currentPage = 0
        selectedIndex = -1
        invalidatePageSurfaceCache()
        needsLayout = true
    }
}
