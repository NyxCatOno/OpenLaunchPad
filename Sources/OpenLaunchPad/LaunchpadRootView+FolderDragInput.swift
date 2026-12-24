import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    func folderItemPointerDown(
        folderID: UUID, absoluteIndex: Int, frames: GridItemFrames,
        presentation: AppTilePresentation, event: NSEvent
    ) {
        let application = presentation.button.application
        guard openFolderID == folderID, dragSession == nil, folderItemDragSession == nil, !isCommittingLayout,
              !isFinishingDragVisuals, dragInteraction.pointerDown(on: .application(application.id))
        else {
            return
        }

        if folderPresentation.folderTitleEditor != nil {
            finishFolderTitleEditing(commit: true)
        }

        let entry = LaunchpadPageEntry(
            item: .application(application), absoluteIndex: absoluteIndex, frames: frames,
            presentation: .application(presentation)
        )
        pendingFolderPress = PendingFolderTilePress(
            folderID: folderID, entry: entry, point: convert(event.locationInWindow, from: nil)
        )
        animatePressed(on: entry.iconLayer, isPressed: true)
    }

    func folderItemPointerDragged(_ update: TilePointerDragUpdate) {
        let point = convert(update.event.locationInWindow, from: nil)

        if let session = dragSession, session.sourceOrigin.folderID != nil {
            updateDragInteraction(at: point)
            return
        }

        guard update.hasExceededActivationDistance else {
            return
        }
        if folderItemDragSession == nil {
            beginFolderItemDrag(at: point)
        }
        updateFolderItemDrag(at: point)
    }

    // OPENLAUNCHPAD_FOLDER_POINTER_RELEASE_OWNERSHIP_V20
    //
    // A Folder child can remain the AppKit mouse owner even after its visual
    // presentation has been replaced by a root preview. Never remove that
    // NSView synchronously from inside its own mouseUp/cancel callback. AppKit
    // is still unwinding the event dispatch stack at that point. Hide/disable
    // it immediately, then retire the view on the next MainActor turn.
    func retireFolderTrackingButtonAfterPointerCallback(_ button: PointerTrackingTileButton) {
        dragInteraction.retireAfterPointerCallback(button)
    }

    func retireFolderExtractionPointerOwnerAfterCommit(_ session: LaunchpadDragSession) {
        guard session.sourceOrigin.folderID != nil else {
            return
        }

        // The Folder-owned AppKit view is intentionally retained beyond
        // mouseUp. Root landing and layout persistence can continue to use
        // the source session for several frames, and releasing the last
        // pointer owner before that handoff completes can transiently
        // deactivate the accessory app. Retire it only when the root commit
        // has reached its final presentation state.
        let pointerOwner = dragInteraction.preservedButton ?? (session.sourceEntry.button as? AppTileButton)

        guard let pointerOwner else {
            dragInteraction.endExtraction()
            return
        }

        // Use the same retirement path as Folder-local reorder. Keeping the
        // preserved owner alive through removal plus one extra main turn
        // closes both extraction and in-Folder release races with one invariant.
        retireFolderTrackingButtonAfterPointerCallback(pointerOwner)
    }

    func folderItemPointerUp(_ release: TilePointerRelease) {
        defer { pendingFolderPress = nil }
        let point = convert(release.event.locationInWindow, from: nil)

        if let session = dragSession, session.sourceOrigin.folderID != nil {
            let trackingButton = session.sourceEntry.button
            if session.target == .outside,
               let fallback = nearestFolderExtractionInsertionTarget(at: point, session: session) {
                applyDragPreviewTarget(fallback, session: session)
            }
            completeDragInteraction(at: point)

            // OPENLAUNCHPAD_FOLDER_EXTRACTION_ACTIVATION_SHIELD_V21
            // Do not retire the Folder-owned pointer view here. The root drag
            // commit is still landing/persisting after mouseUp returns. Keep a
            // hidden, disabled ownership sentinel until finishDragCommitIfReady()
            // finalizes the root presentation.
            trackingButton.isEnabled = false
            trackingButton.isHidden = true
            return
        }

        if let context = folderItemDragSession {
            let center = CGPoint(x: point.x - context.pointerOffset.dx, y: point.y - context.pointerOffset.dy)
            context.lastPointerPoint = point
            context.lastProxyCenter = center

            // OPENLAUNCHPAD_FOLDER_DRAG_EDGE_PAGING_V18
            // mouseUp can arrive while the edge-triggered page is still
            // settling. AppKit has already completed pointer tracking, so
            // retain the release point and commit only after the new page is
            // stationary. This avoids landing against a moving surface.
            if context.isEdgePageTurnInFlight || folderPaging.animator.isAnimating {
                context.pendingReleasePoint = point
                context.edgePagingDirection = nil
                return
            }

            cancelFolderItemDragEdgePaging(context)
            if folderPresentation.folderPanelFrame.contains(center) {
                completeFolderItemReorder(context, at: center)
            } else {
                cancelFolderItemDragBeforeExit(animated: true)
            }
            return
        }

        if let pendingFolderPress {
            animatePressed(on: pendingFolderPress.entry.iconLayer, isPressed: false)
        }
        dragInteraction.finish()
    }

    func folderItemPointerCancelled() {
        if let session = dragSession, session.sourceOrigin.folderID != nil {
            // cancelDragInteraction() owns Folder-extraction teardown. It now
            // retires the pointer owner after this cancellation callback exits.
            cancelDragInteraction()
            return
        }
        if let context = folderItemDragSession {
            cancelFolderItemDragEdgePaging(context)
            cancelFolderItemDragBeforeExit(animated: true)
            return
        }
        if let pendingFolderPress {
            animatePressed(on: pendingFolderPress.entry.iconLayer, isPressed: false)
        }
        pendingFolderPress = nil
        dragInteraction.finish()
    }

    private func beginFolderItemDrag(at point: CGPoint) {
        guard let pendingFolderPress, let sourceButton = pendingFolderPress.entry.button as? AppTileButton,
              let sourceTileParent = pendingFolderPress.entry.tileLayer.superlayer,
              let sourceFolder = resolvedFolder(id: pendingFolderPress.folderID),
              let projection = FolderDragProjection(
                  applications: sourceFolder.applications, source: sourceButton.application.id
              ), dragInteraction.beginDragging()
        else {
            return
        }

        let sourceTileIndex =
            sourceTileParent.sublayers?.firstIndex(where: { $0 === pendingFolderPress.entry.tileLayer })
                ?? (sourceTileParent.sublayers?.count ?? 0)
        let pointerOffset = CGVector(
            dx: pendingFolderPress.point.x - pendingFolderPress.entry.frames.cell.midX,
            dy: pendingFolderPress.point.y - pendingFolderPress.entry.frames.cell.midY
        )
        let proxy = makeDragProxy(for: pendingFolderPress.entry, initialPoint: pendingFolderPress.point)
        let context = FolderItemDragSession(
            folderID: pendingFolderPress.folderID, sourceEntry: pendingFolderPress.entry, proxyLayer: proxy,
            pointerOffset: pointerOffset, trackingButton: sourceButton,
            projection: projection, sourcePage: folderPaging.page,
            sourceTileParent: sourceTileParent,
            sourceTileIndex: sourceTileIndex
        )
        folderItemDragSession = context
        context.lastPointerPoint = point
        context.lastProxyCenter = CGPoint(x: point.x - context.pointerOffset.dx, y: point.y - context.pointerOffset.dy)

        // A Folder page turn may retire the presentation surface that
        // originally owned mouseDown. Preserve that exact AppKit button for
        // the entire drag and hide the source identity from any page surface
        // rebuilt while we travel across pages.
        dragInteraction.preserve(sourceButton)
        if case let .application(application) = pendingFolderPress.entry.item {
            folderHiddenApplicationID = application.id
        }

        // Proxy acquisition and source detachment happen in one display
        // transaction. The folder never renders a duplicate source app and
        // the detached source remains fully opaque for later release snapshots.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragOverlayLayer.addSublayer(proxy)
        pendingFolderPress.entry.tileLayer.opacity = 1
        pendingFolderPress.entry.tileLayer.removeFromSuperlayer()
        DragProxyPresentation.animateDragLift(
            proxy, from: pendingFolderPress.entry.frames.cell.center, to: point, offset: pointerOffset
        )
        CATransaction.commit()
    }

    func updateFolderItemDrag(at point: CGPoint) {
        guard let context = folderItemDragSession else {
            return
        }
        let center = CGPoint(x: point.x - context.pointerOffset.dx, y: point.y - context.pointerOffset.dy)
        context.lastPointerPoint = point
        context.lastProxyCenter = center

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        context.proxyLayer.position = center
        CATransaction.commit()

        // OPENLAUNCHPAD_FOLDER_DRAG_EDGE_PAGING_V18
        // During the short page transition, the drag proxy remains the
        // pointer-owned foreground object. Do not reinterpret transient
        // positions as extraction/reorder until the new page has settled.
        if context.isEdgePageTurnInFlight || folderPaging.animator.isAnimating {
            return
        }

        if updateFolderItemDragEdgePaging(at: center, context: context) {
            return
        }

        guard let geometry = folderReorderGeometry() else {
            promoteFolderItemDragToRoot(context, at: point)
            return
        }

        // Give edge paging a small horizontal ownership grace outside the
        // rounded panel. This prevents tiny pointer overshoot from turning a
        // deliberate page gesture into a Folder -> Root extraction. Vertical
        // exits remain immediate.
        if folderDragRetentionFrame(metrics: geometry.metrics).contains(center) {
            if folderPresentation.folderPanelFrame.contains(center) {
                updateFolderItemDragDestination(at: center, context: context)
            }
            return
        }

        cancelFolderItemDragEdgePaging(context)
        promoteFolderItemDragToRoot(context, at: point)
    }
}
