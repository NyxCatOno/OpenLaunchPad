import AppCore
import AppKit
import QuartzCore

extension LaunchpadRootView {
    func tilePointerDown(entry: LaunchpadPageEntry?, event: NSEvent) {
        guard let entry, !isSearchActive, openFolderID == nil, !isPageTransitionActive, !isCommittingLayout,
              !isFinishingDragVisuals, dragInteraction.pointerDown(on: entry.item.id)
        else {
            return
        }

        pendingPress = PendingTilePress(entry: entry, point: convert(event.locationInWindow, from: nil))

        animatePressed(on: entry.iconLayer, isPressed: true)
    }

    func tilePointerDragged(_ update: TilePointerDragUpdate) {
        guard update.hasExceededActivationDistance else {
            return
        }
        let point = convert(update.event.locationInWindow, from: nil)
        if dragSession == nil {
            beginDragInteraction(at: point)
        }
        updateDragInteraction(at: point)
    }

    func tilePointerUp(_ release: TilePointerRelease) {
        defer { pendingPress = nil }
        guard release.wasDrag else {
            if let pendingPress {
                animatePressed(on: pendingPress.entry.iconLayer, isPressed: false)
            }

            dragInteraction.finish()
            return
        }
        completeDragInteraction(at: convert(release.event.locationInWindow, from: nil))
    }

    func tilePointerCancelled() {
        if dragSession != nil {
            cancelDragInteraction()
        } else {
            if let pendingPress {
                animatePressed(on: pendingPress.entry.iconLayer, isPressed: false)
            }

            pendingPress = nil
            dragInteraction.finish()
        }
    }

    private func beginDragInteraction(at point: CGPoint) {
        guard let pendingPress, let originalSurface = activeSurface, dragInteraction.beginDragging(),
              let draft = try? LauncherLayoutDraft(
                  document: layoutDocument.normalizedForPageCapacity(currentMetrics?.itemsPerPage ?? 1)
              )
        else {
            return
        }

        cancelIconPrewarming()

        let pointerOffset = CGVector(
            dx: pendingPress.point.x - pendingPress.entry.frames.cell.midX,
            dy: pendingPress.point.y - pendingPress.entry.frames.cell.midY
        )

        let proxyLayer = makeDragProxy(for: pendingPress.entry, initialPoint: pendingPress.point)

        let session = LaunchpadDragSession(
            sourceEntry: pendingPress.entry, draft: draft, proxyLayer: proxyLayer, pointerOffset: pointerOffset,
            originalSurface: originalSurface, sourcePage: currentPage
        )

        dragSession = session

        // Hand the exact pressed appearance from the source tile to the drag
        // proxy in one display transaction. Building a second page here used to
        // expose one frame containing both copies, which appeared as a flash.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragOverlayLayer.addSublayer(proxyLayer)
        // The drag proxy is the only visible owner of the source item. Detach
        // the real tile instead of leaving a transparent copy in the render
        // tree; it will be reattached atomically when the landing completes.
        pendingPress.entry.tileLayer.removeFromSuperlayer()
        DragProxyPresentation.animateDragLift(
            proxyLayer, from: pendingPress.entry.frames.cell.center, to: point, offset: pointerOffset
        )
        CATransaction.commit()
    }

    func updateDragInteraction(at point: CGPoint, allowsEdgePaging: Bool = true) {
        guard let session = dragSession else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        session.proxyLayer.position = CGPoint(
            x: point.x - session.pointerOffset.dx, y: point.y - session.pointerOffset.dy
        )
        CATransaction.commit()
        session.lastPointerPoint = point
        guard !session.isEdgePageTransitionActive else {
            return
        }

        // Once native-style folder creation has opened the provisional folder,
        // root-page reorder/edge logic is suspended. The drag proxy remains the
        // only moving visual and continues to follow the original pointer owner.
        if session.folderCreationPreview != nil {
            return
        }

        if allowsEdgePaging, !session.hasReleased {
            updateDragEdgePaging(at: point, session: session)
        }
        // An edge is outside the icon grid, but a page already reached by this
        // drag has a valid landing slot. Keep it valid even on the first/last page.
        if session.hasCrossedPages, let metrics = currentMetrics, dragEdgeDirection(
            at: point,
            metrics: metrics
        ) != nil {
            clearDragIntent(session)
            if let location = session.previewLocation {
                setDragTarget(.pageInsertion(page: location.page, index: location.index), session: session)
            }
            return
        }
        if session.edgePagingDirection != nil {
            clearDragIntent(session)
            setDragTarget(.outside, session: session)
            return
        }

        updateDragIntent(session)
    }

    func completeDragInteraction(at point: CGPoint) {
        guard let dragSession else {
            dragInteraction.finish()
            return
        }

        dragSession.hasReleased = true
        dragSession.edgePagingTask?.cancel()
        dragSession.edgePagingTask = nil
        dragSession.edgePagingDirection = nil
        dragSession.intentTask?.cancel()
        dragSession.intentTask = nil
        dragSession.folderSpringOpenTask?.cancel()
        dragSession.folderSpringOpenTask = nil

        if dragSession.folderCreationPreview != nil {
            // OPENLAUNCHPAD_SPRING_OPEN_COMMIT_LOCK_V1
            // Spring-open is the irreversible mouse-up intent boundary.
            //
            // beginFolderCreationPreview() has already mutated the draft by
            // inserting/merging the source App into this Folder, and
            // updateDragInteraction() deliberately suspends root reorder/edge
            // logic while folderCreationPreview exists. Re-checking the current
            // pointer against folderPresentation.folderPanelFrame here created a contradictory
            // second decision: an already-open Folder could be rolled back merely
            // because the user moved the pointer outside its panel before release.
            //
            // Once the Folder has opened, mouse-up always commits that Folder
            // draft. Explicit cancellation still goes through cancelDragInteraction()
            // and remains able to rollback the provisional mutation.
        } else {
            // If mouse-up arrives while an edge page is still sliding, preserve the
            // release point and complete the drop when that page becomes active.
            if dragSession.isEdgePageTransitionActive {
                dragSession.pendingCompletionPoint = point
                return
            }

            updateDragInteraction(at: point, allowsEdgePaging: false)

            do {
                try applyDropTarget(dragSession.target, to: dragSession)
                prepareFolderMergeReflowPreviewIfNeeded(dragSession)
            } catch {
                cancelDragInteraction()
                return
            }
        }
        guard dragSession.draft.hasChanges, dragInteraction.beginCommit() else {
            cancelDragInteraction()
            return
        }

        beginDragCommit(dragSession)
    }

    private func applyDropTarget(_ target: LauncherDropTarget, to session: LaunchpadDragSession) throws {
        switch target {
        case let .pageInsertion(page, index):
            try session.draft.moveRootItem(
                session.sourceEntry.item.id, toPage: page, at: index, pageCapacity: currentMetrics?.itemsPerPage ?? 1
            )
        case let .insertion(destination):
            try session.draft.moveRootItem(session.sourceEntry.item.id, toPositionOf: destination)
        case let .application(targetIdentity):
            guard case let .application(sourceIdentity) = session.sourceEntry.item.id else {
                return
            }
            try session.draft.mergeApplications(source: sourceIdentity, target: targetIdentity, customTitle: "Untitled")
        case let .folder(folderID):
            guard case let .application(sourceIdentity) = session.sourceEntry.item.id else {
                return
            }
            try session.draft.addApplication(sourceIdentity, toFolder: folderID)
        case .outside: return
        }
    }

    func cancelDragInteraction(animated: Bool = true) {
        pendingPress = nil

        if folderItemDragSession != nil {
            cancelFolderItemDragBeforeExit(animated: animated)
            return
        }

        guard !isFinishingDragVisuals else {
            return
        }
        guard let dragSession else {
            if dragInteraction.state != .idle {
                _ = dragInteraction.beginRollback()
                dragInteraction.finish()
            }
            return
        }

        if dragSession.sourceOrigin.folderID != nil {
            cancelFolderExtractionDrag(dragSession, animated: animated)
            self.dragSession = nil
            return
        }

        dragSession.edgePagingTask?.cancel()
        dragSession.edgePagingTask = nil
        clearDragIntent(dragSession)
        dragSession.pendingCompletionPoint = nil
        dragSession.hasReleased = true
        dragSession.edgeGeneration &+= 1

        if dragSession.folderCreationPreview != nil {
            closeFolder(animated: false)
        }

        _ = dragInteraction.beginRollback()
        dragSession.draft.rollback()
        isFinishingDragVisuals = true
        if dragSession.hasCrossedPages {
            finishCrossPageRollback(dragSession, animated: animated) { [weak self] in
                guard let self else {
                    return
                }
                finishRootDragRollback()
            }
            self.dragSession = nil
            return
        }
        setPageHitTargetsEnabled(false)
        finishDragVisuals(dragSession, committed: false, animated: animated) { [weak self] in
            guard let self else {
                return
            }
            finishRootDragRollback()
        }
        self.dragSession = nil
    }

    private func beginDragCommit(_ committingSession: LaunchpadDragSession) {
        let draft = committingSession.draft
        let commitContext = LaunchpadDragCommitContext(session: committingSession)
        dragCommit.begin(commitContext)
        isCommittingLayout = true
        finishDragVisuals(committingSession, committed: true, animated: true) { [weak self, weak commitContext] in
            guard let self, let commitContext else {
                return
            }
            dragCommit.markVisualsFinished(commitContext)
            finishDragCommitIfReady(commitContext)
        }
        dragSession = nil
        pendingPress = nil

        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            await persistDragCommit(commitContext, draft: draft)
        }
    }

    private func finishRootDragRollback() {
        isFinishingDragVisuals = false
        dragInteraction.finish()
        setPageHitTargetsEnabled(true)
        needsLayout = true
    }
}
