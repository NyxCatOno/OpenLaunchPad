import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    func promoteFolderItemDragToRoot(_ context: FolderItemDragSession, at point: CGPoint) {
        guard folderItemDragSession === context, let metrics = currentMetrics, let originalSurface = activeSurface,
              case let .application(application) = context.sourceEntry.item
        else {
            return
        }

        cancelFolderItemDragEdgePaging(context)
        context.pendingReleasePoint = nil

        let draft: LauncherLayoutDraft
        do {
            var candidate = try LauncherLayoutDraft(
                document: layoutDocument.normalizedForPageCapacity(metrics.itemsPerPage)
            )
            try candidate.extractApplication(
                application.id, fromFolder: context.folderID, pageCapacity: metrics.itemsPerPage
            )
            draft = candidate
        } catch {
            cancelFolderItemDragBeforeExit(animated: true)
            return
        }

        let session = LaunchpadDragSession(
            sourceEntry: context.sourceEntry, draft: draft, proxyLayer: context.proxyLayer,
            pointerOffset: context.pointerOffset, originalSurface: originalSurface, sourcePage: currentPage,
            sourceOrigin: .folder(context.folderID), projectionBaselineDocument: draft.document
        )
        session.lastPointerPoint = point
        dragSession = session
        folderItemDragSession = nil
        pendingFolderPress = nil
        dragInteraction.beginExtraction()

        // Build the root projection while the folder overlay still owns the
        // screen. The preview is based on draft.document, where the dragged
        // child has already been removed from its folder. It starts hidden and
        // becomes the root surface that closeFolder() fades in, so the stale
        // pre-extraction folder miniature is never exposed.
        prepareFolderExtractionRootPreview(session, metrics: metrics)

        closeFolder(animated: true, preservingTrackedButton: context.trackingButton)
        updateDragInteraction(at: point)
    }

    private func prepareFolderExtractionRootPreview(_ session: LaunchpadDragSession, metrics: GridMetrics) {
        let baseline = session.projectionBaselineDocument.normalizedForPageCapacity(metrics.itemsPerPage)
        let sourceID = session.sourceEntry.item.id

        var sourceLocation: DragPageLocation?
        for (pageIndex, page) in baseline.pages.enumerated() {
            if let itemIndex = page.firstIndex(where: { item in
                switch (item, sourceID) {
                case let (.application(reference), .application(identity)): return reference.identity == identity
                case let (.folder(folder), .folder(folderID)): return folder.id == folderID
                default: return false
                }
            }) {
                sourceLocation = DragPageLocation(page: pageIndex, index: itemIndex)
                break
            }
        }

        guard let sourceLocation else {
            return
        }

        updateDragPreviewLayout(session, location: sourceLocation, animated: false, metrics: metrics)
        setDragTarget(.pageInsertion(page: sourceLocation.page, index: sourceLocation.index), session: session)

        guard let previewSurface = session.previewSurface else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewSurface.layer.opacity = 0
        previewSurface.layer.isHidden = false
        CATransaction.commit()

        // closeFolder()/setFolderBackgroundVisible(false) must fade THIS
        // post-extraction surface in, not the stale original root surface.
        activeSurface = previewSurface
        pageContentLayer = previewSurface.layer
    }

    func nearestFolderExtractionInsertionTarget(at point: CGPoint, session: LaunchpadDragSession)
        -> LauncherDropTarget? {
        guard session.sourceOrigin.folderID != nil, let metrics = currentMetrics, bounds.contains(point) else {
            return nil
        }

        let baseline = session.projectionBaselineDocument.normalizedForPageCapacity(metrics.itemsPerPage)
        let pageItems = baseline.pages.indices.contains(currentPage) ? baseline.pages[currentPage] : []
        let pageIDs = pageItems.map { item -> LauncherLayoutItemIdentifier in
            switch item {
            case let .application(reference): .application(reference.identity)
            case let .folder(folder): .folder(folder.id)
            }
        }
        let sourceID = session.sourceEntry.item.id
        let countWithoutSource = pageIDs.filter { $0 != sourceID }.count
        let usableSlotCount = max(1, min(metrics.itemsPerPage, countWithoutSource + 1))
        let nearestSlot = (0 ..< usableSlotCount).compactMap { slot -> (Int, CGFloat)? in
            guard let frame = metrics.cellFrame(forItemAt: slot) else {
                return nil
            }
            let distance = hypot(point.x - frame.midX, point.y - frame.midY)
            return (slot, distance)
        }.min { $0.1 < $1.1 }?.0
        guard let nearestSlot else {
            return nil
        }

        let projection = pageProjection(metrics: metrics, document: baseline)
        let visibleIDs = projection.pages.indices.contains(currentPage) ? projection.pages[currentPage].map(\.id) : []
        guard
            let index = ResolvedLaunchpadInsertionIndex.resolve(
                visibleSlot: min(nearestSlot, countWithoutSource), pageIdentifiers: pageIDs,
                visibleIdentifiers: visibleIDs, sourceIdentifier: sourceID
            )
        else {
            return nil
        }
        return .pageInsertion(page: currentPage, index: index)
    }

    // OPENLAUNCHPAD_FOLDER_DRAG_ROOT_PARITY_V19

    func cancelFolderExtractionDrag(_ session: LaunchpadDragSession, animated _: Bool) {
        guard let folderID = session.sourceOrigin.folderID else {
            return
        }
        session.edgePagingTask?.cancel()
        clearDragIntent(session)
        session.pendingCompletionPoint = nil
        session.edgeGeneration &+= 1
        session.draft.rollback()

        folderPresentation.invalidateAnimation()
        cleanupFolderOverlay()
        session.proxyLayer.removeAllAnimations()
        session.proxyLayer.removeFromSuperlayer()

        // OPENLAUNCHPAD_FOLDER_EXTRACTION_POINTER_OWNERSHIP_V17
        //
        // Escape/programmatic rollback can run while the preserved button
        // still owns mouseDown. removeFromSuperview() would otherwise call
        // viewWillMove(toWindow: nil) -> cancelPointerTracking() ->
        // onPointerCancelled and recursively enter cancellation again.
        retireFolderTrackingButtonAfterPointerCallback(session.sourceEntry.button)

        removeFolderExtractionPreviewSurfaces(session)
        let originalSurface = session.originalSurface

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        originalSurface.layer.removeAllAnimations()
        originalSurface.layer.frame = bounds
        originalSurface.layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        originalSurface.layer.opacity = 1
        originalSurface.layer.isHidden = false
        if originalSurface.layer.superlayer == nil {
            rootLayer.insertSublayer(originalSurface.layer, below: fixedOverlayLayer)
        }
        CATransaction.commit()

        currentPage = session.sourcePage
        activeSurface = originalSurface
        pageContentLayer = originalSurface.layer
        pageSurfaces = [session.sourcePage: originalSurface]
        attachButtons(to: originalSurface, hidden: false)
        setPageHitTargetsEnabled(true)
        dragInteraction.finish()

        if let metrics = currentMetrics {
            updatePageIndicator(
                pageCount: pageProjection(metrics: metrics).pageCount, metrics: metrics,
                scale: window?.backingScaleFactor ?? 1
            )
        }
        openFolder(folderID, sourceFrame: folderSourceFrame(for: folderID))
    }

    private func removeFolderExtractionPreviewSurfaces(_ session: LaunchpadDragSession) {
        let originalSurface = session.originalSurface
        for surface in pageSurfaces.values where surface !== originalSurface {
            detachButtons(from: surface)
            surface.layer.removeAllAnimations()
            surface.layer.removeFromSuperlayer()
        }
        if let edgeIncoming = session.edgeIncomingSurface, edgeIncoming !== originalSurface {
            detachButtons(from: edgeIncoming)
            edgeIncoming.layer.removeFromSuperlayer()
        }
        if let previewSurface = session.previewSurface, previewSurface !== originalSurface {
            detachButtons(from: previewSurface)
            previewSurface.layer.removeFromSuperlayer()
        }
    }
}
