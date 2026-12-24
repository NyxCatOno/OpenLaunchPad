import AppCore
import AppKit

extension LaunchpadRootView {
    static func makeCatalog(source: any AppDiscoverySource = StandardApplicationDiscoverySource()) -> AppCatalogActor {
        AppCatalogActor(sources: [source], excludedBundleIdentifiers: [
            "org.openlaunchpad.OpenLaunchPadAgent",
            "org.openlaunch.OpenLaunch", "org.openlaunch.OpenLaunchAgent",
            "org.launchpane.LaunchPane", "org.launchpane.LaunchPaneAgent",
        ])
    }

    func refreshApplicationsFromDisk() async {
        let discovery = await catalog.refreshOutcome()
        guard !isCatalogUpdateBlocked else {
            refreshWhenInteractionEnds()
            return
        }

        let document: LauncherLayoutDocument
        do {
            let reconciliation = try await layoutStore.reconcileAndCommit(
                applications: discovery.applications, completeness: discovery.completeness
            )
            catalogRefreshTasks.scheduleReview(after: reconciliation.reviewDelay) { [weak self] in
                await self?.refreshApplicationsFromDisk()
            }
            document = reconciliation.document
        } catch {
            document =
                LauncherLayoutReconciler.reconcile(
                    layoutDocument, with: discovery.applications, completeness: discovery.completeness
                ).document
        }

        // A gesture can begin while the store is writing.
        guard !isCatalogUpdateBlocked else {
            refreshWhenInteractionEnds()
            return
        }
        applyCatalog(applications: discovery.applications, document: document)
    }

    /// Restores the layout after a failed save. If another writer has advanced
    /// the store meanwhile, the snapshot's revision is stale and a view that kept
    /// it could never save again, so the stored layout is used instead.
    func restoreLayout(afterFailedSaveFrom snapshot: LauncherLayoutDocument) async {
        let stored = try? await layoutStore.load()
        layoutDocument = stored.flatMap { $0.revision == snapshot.revision ? nil : $0 } ?? snapshot
        invalidatePageSurfaceCache()
    }

    /// A new catalog replaces the layout document and every page surface. That
    /// would invalidate the draft of a drag and close the folder being viewed.
    private var isCatalogUpdateBlocked: Bool {
        dragInteraction.state != .idle || dragSession != nil || folderItemDragSession != nil || isCommittingLayout
            || isFinishingDragVisuals || isResettingLayout || isCommittingFolderTitle || openFolderID != nil
            || isPageTransitionActive
    }

    private func applyCatalog(applications: [ApplicationRecord], document: LauncherLayoutDocument) {
        guard applications != self.applications || document != layoutDocument else {
            return
        }
        self.applications = applications
        layoutDocument = document

        selectedIndex = -1
        if searchField.stringValue.isEmpty, let metrics = currentMetrics {
            currentPage = min(currentPage, max(0, pageProjection(metrics: metrics).pageCount - 1))
        } else {
            currentPage = 0
        }
        resetPageTransition()
        invalidatePageSurfaceCache()
        needsLayout = true

        // While hidden, the next opening needs the new first page's icons.
        scheduleIdleFirstPageIconWarm()
    }

    private func refreshWhenInteractionEnds() {
        catalogRefreshTasks.refreshWhenReady(
            isBlocked: { [weak self] in self?.isCatalogUpdateBlocked == true },
            refresh: { [weak self] in await self?.refreshApplicationsFromDisk() }
        )
    }
}
