import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    // OPENLAUNCHPAD_FOLDER_DRAG_EDGE_PAGING_V18
    // Folder-local drag paging deliberately uses the Folder panel rather than
    // the full display. The hot zone scales with the panel so native 4K gets a
    // comfortably larger target while smaller displays keep the same feel.
    private enum FolderDragEdgePagingMetrics {
        static let minimumWidth: CGFloat = 88
        static let maximumWidth: CGFloat = 176
        static let widthFraction: CGFloat = 0.08
        static let minimumExitGrace: CGFloat = 18
        static let maximumExitGrace: CGFloat = 30
        static let exitGraceFraction: CGFloat = 0.015
        static let dwell: Duration = .milliseconds(350)
        static let settlePoll: Duration = .milliseconds(8)
    }

    private func folderDragEdgeWidth(metrics: FolderGridMetrics) -> CGFloat {
        min(
            FolderDragEdgePagingMetrics.maximumWidth,
            max(
                FolderDragEdgePagingMetrics.minimumWidth,
                metrics.panelFrame.width * FolderDragEdgePagingMetrics.widthFraction
            )
        )
    }

    private func folderDragHorizontalExitGrace(metrics: FolderGridMetrics) -> CGFloat {
        min(
            FolderDragEdgePagingMetrics.maximumExitGrace,
            max(
                FolderDragEdgePagingMetrics.minimumExitGrace,
                metrics.panelFrame.width * FolderDragEdgePagingMetrics.exitGraceFraction
            )
        )
    }

    func folderDragRetentionFrame(metrics: FolderGridMetrics) -> CGRect {
        let grace = folderDragHorizontalExitGrace(metrics: metrics)
        return CGRect(
            x: metrics.panelFrame.minX - grace, y: metrics.panelFrame.minY, width: metrics.panelFrame.width + grace * 2,
            height: metrics.panelFrame.height
        )
    }

    private func folderDragEdgeDirection(at center: CGPoint, metrics: FolderGridMetrics) -> Int? {
        let panel = metrics.panelFrame
        let grace = folderDragHorizontalExitGrace(metrics: metrics)
        guard center.y >= panel.minY, center.y <= panel.maxY, center.x >= panel.minX - grace,
              center.x <= panel.maxX + grace
        else {
            return nil
        }

        let edgeWidth = folderDragEdgeWidth(metrics: metrics)
        if center.x <= panel.minX + edgeWidth {
            return metrics.isRightToLeft ? 1 : -1
        }
        if center.x >= panel.maxX - edgeWidth {
            return metrics.isRightToLeft ? -1 : 1
        }
        return nil
    }

    func cancelFolderItemDragEdgePaging(_ context: FolderItemDragSession) {
        context.edgePagingGeneration &+= 1
        context.edgePagingTask?.cancel()
        context.edgePagingTask = nil
        context.edgePagingDirection = nil
        context.isEdgePageTurnInFlight = false
    }

    @discardableResult func updateFolderItemDragEdgePaging(
        at center: CGPoint, context: FolderItemDragSession
    ) -> Bool {
        guard folderItemDragSession === context, let geometry = folderReorderGeometry(),
              geometry.folder.id == context.folderID, !context.isEdgePageTurnInFlight,
              !folderPaging.animator.isAnimating, folderPaging.swipe == nil
        else {
            return false
        }

        guard let direction = folderDragEdgeDirection(at: center, metrics: geometry.metrics) else {
            if context.edgePagingTask != nil || context.edgePagingDirection != nil {
                cancelFolderItemDragEdgePaging(context)
            }
            return false
        }

        let targetPage = folderPaging.page + direction
        guard (0 ..< geometry.metrics.pageCount).contains(targetPage) else {
            if context.edgePagingTask != nil || context.edgePagingDirection != nil {
                cancelFolderItemDragEdgePaging(context)
            }
            return false
        }

        guard context.edgePagingDirection != direction || context.edgePagingTask == nil else {
            return true
        }

        cancelFolderItemDragEdgePaging(context)
        context.edgePagingDirection = direction
        let generation = context.edgePagingGeneration
        context.edgePagingTask = Task { @MainActor [weak self, weak context] in
            try? await Task.sleep(for: FolderDragEdgePagingMetrics.dwell)
            guard !Task.isCancelled, let self, let context, folderItemDragSession === context,
                  context.edgePagingGeneration == generation, context.edgePagingDirection == direction,
                  !context.isEdgePageTurnInFlight, !self.folderPaging.animator.isAnimating,
                  let geometry = folderReorderGeometry(),
                  folderDragEdgeDirection(at: context.lastProxyCenter, metrics: geometry.metrics) == direction
            else {
                return
            }

            performFolderItemDragEdgePageTurn(direction: direction, context: context)
        }
        return true
    }

    private func performFolderItemDragEdgePageTurn(direction: Int, context: FolderItemDragSession) {
        guard folderItemDragSession === context, let geometry = folderReorderGeometry(),
              geometry.folder.id == context.folderID, let viewportLayer = folderPaging.viewportLayer,
              !folderPaging.animator.isAnimating, folderPaging.swipe == nil,
              let outgoing = folderPaging.surfaces[folderPaging.page]
        else {
            return
        }

        let targetPage = folderPaging.page + direction
        guard (0 ..< geometry.metrics.pageCount).contains(targetPage),
              let destinationAbsoluteIndex = context.projection.destinationIndexForEdgeTurn(
                  direction: direction, targetPage: targetPage, capacity: geometry.metrics.itemsPerPage
              ),
              let projected = projectedFolder(context, destinationAbsoluteIndex: destinationAbsoluteIndex)
        else {
            cancelFolderItemDragEdgePaging(context)
            return
        }

        let scale = window?.backingScaleFactor ?? displayContext.backingScaleFactor
        let built = makeFolderPageLayer(
            folder: projected, metrics: geometry.metrics, pageIndex: targetPage, scale: scale
        )
        let incoming = FolderPageSurface(
            pageIndex: targetPage, layer: built.layer, presentations: built.presentations,
            applications: built.applications
        )
        hideFolderDragSource(in: incoming, context: context)

        let previousDestination = context.destinationAbsoluteIndex
        let generation = prepareFolderDragEdgeSession(
            context,
            destinationIndex: destinationAbsoluteIndex,
            page: targetPage,
            metrics: geometry.metrics,
            outgoing: outgoing
        )

        let transition = prepareFolderDragEdgeTransition(
            outgoing: outgoing, incoming: incoming, metrics: geometry.metrics, direction: direction,
            viewportLayer: viewportLayer
        )
        let finish: @MainActor () -> Void = { [weak self, weak context] in
            guard let self, let context, folderItemDragSession === context,
                  context.edgePagingGeneration == generation
            else {
                return
            }
            finishFolderDragEdgeTransition(
                context, transition: transition, previousDestination: previousDestination
            )
        }
        animateFolderDragEdgeTransition(transition, finish: finish)
    }

    fileprivate struct FolderDragEdgeTransition {
        let outgoing: FolderPageSurface
        let incoming: FolderPageSurface
        let metrics: FolderGridMetrics
        let resting: CGPoint
        let width: CGFloat
        let visualDirection: CGFloat
    }

    private func prepareFolderDragEdgeTransition(
        outgoing: FolderPageSurface, incoming: FolderPageSurface, metrics: FolderGridMetrics, direction: Int,
        viewportLayer: CALayer
    ) -> FolderDragEdgeTransition {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let stalePageIndices = folderPaging.surfaces.compactMap { pageIndex, surface in
            surface === outgoing ? nil : pageIndex
        }
        for pageIndex in stalePageIndices {
            guard let surface = folderPaging.surfaces.removeValue(forKey: pageIndex) else {
                continue
            }
            detachFolderButtons(from: surface)
            surface.layer.removeAllAnimations()
            surface.layer.removeFromSuperlayer()
        }
        let resting = metrics.panelFrame.center
        let width = max(1, metrics.panelFrame.width)
        let visualDirection = CGFloat(metrics.isRightToLeft ? -direction : direction)
        outgoing.layer.removeAllAnimations()
        outgoing.layer.position = resting
        outgoing.layer.opacity = 1
        outgoing.layer.isHidden = false
        incoming.layer.removeAllAnimations()
        incoming.layer.position = CGPoint(x: resting.x + visualDirection * width, y: resting.y)
        incoming.layer.opacity = 1
        incoming.layer.isHidden = false
        if incoming.layer.superlayer == nil {
            viewportLayer.addSublayer(incoming.layer)
        }
        CATransaction.commit()

        return FolderDragEdgeTransition(
            outgoing: outgoing, incoming: incoming, metrics: metrics, resting: resting, width: width,
            visualDirection: visualDirection
        )
    }

    private func finishFolderDragEdgeTransition(
        _ context: FolderItemDragSession, transition: FolderDragEdgeTransition, previousDestination: Int
    ) {
        let outgoing = transition.outgoing
        let incoming = transition.incoming
        let resting = transition.resting
        let metrics = transition.metrics
        let targetPage = incoming.pageIndex
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoing.layer.removeAllAnimations()
        outgoing.layer.removeFromSuperlayer()
        incoming.layer.removeAllAnimations()
        incoming.layer.position = resting
        incoming.layer.isHidden = false
        CATransaction.commit()

        detachFolderButtons(from: outgoing)
        folderPaging.surfaces.removeAll(keepingCapacity: true)
        folderPaging.surfaces[targetPage] = incoming
        folderPaging.selectPage(targetPage)
        folderPresentation.folderPresentations = incoming.presentations
        contextualizeFolderDragSurfaceButtons(incoming, context: context)
        updateFolderPageIndicator(pageCount: metrics.pageCount)

        context.edgePagingTask = nil
        context.edgePagingDirection = nil
        context.isEdgePageTurnInFlight = false

        previewFolderItemReorder(
            context, destinationAbsoluteIndex: context.destinationAbsoluteIndex,
            previousDestinationAbsoluteIndex: previousDestination, animated: false
        )

        if let releasePoint = context.pendingReleasePoint {
            context.pendingReleasePoint = nil
            let releaseCenter = CGPoint(
                x: releasePoint.x - context.pointerOffset.dx, y: releasePoint.y - context.pointerOffset.dy
            )
            if folderDragRetentionFrame(metrics: metrics).contains(releaseCenter) {
                completeFolderItemReorder(
                    context, at: clampedFolderDragPointToGrid(releaseCenter, metrics: metrics)
                )
            } else {
                cancelFolderItemDragBeforeExit(animated: true)
            }
            return
        }

        updateFolderItemDrag(at: context.lastPointerPoint)
    }

    private func animateFolderDragEdgeTransition(
        _ transition: FolderDragEdgeTransition, finish: @escaping @MainActor () -> Void
    ) {
        let outgoing = transition.outgoing
        let incoming = transition.incoming
        let resting = transition.resting
        let width = transition.width
        let visualDirection = transition.visualDirection
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            finish()
            return
        }

        let timing = CAMediaTimingFunction(controlPoints: 0.24, 0.12, 0.28, 1)
        func animation(_ start: CGPoint, _ end: CGPoint) -> CABasicAnimation {
            let result = CABasicAnimation(keyPath: "position")
            result.fromValue = NSValue(point: start)
            result.toValue = NSValue(point: end)
            result.duration = DragEdgeMetrics.pageDuration
            result.timingFunction = timing
            return result
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { Task { @MainActor in finish() } }
        let outgoingEnd = CGPoint(x: resting.x - visualDirection * width, y: resting.y)
        outgoing.layer.position = outgoingEnd
        incoming.layer.position = resting
        outgoing.layer.add(animation(resting, outgoingEnd), forKey: "folderDragEdgePageOut")
        incoming.layer.add(
            animation(CGPoint(x: resting.x + visualDirection * width, y: resting.y), resting),
            forKey: "folderDragEdgePageIn"
        )
        CATransaction.commit()
    }

    func hideFolderDragSource(in incoming: FolderPageSurface, context: FolderItemDragSession) {
        if case let .application(sourceApplication) = context.sourceEntry.item,
           let sourcePresentation = incoming.presentations.first(where: {
               $0.button.application.id == sourceApplication.id
           }) {
            sourcePresentation.tileLayer.opacity = 0
            sourcePresentation.button.isHidden = true
        }
    }

    private func contextualizeFolderDragSurfaceButtons(
        _ surface: FolderPageSurface, context: FolderItemDragSession
    ) {
        for presentation in surface.presentations {
            presentation.button.isHidden = true
            if presentation.button !== context.trackingButton {
                presentation.button.removeFromSuperview()
            }
        }
    }

    private func prepareFolderDragEdgeSession(
        _ context: FolderItemDragSession, destinationIndex: Int, page: Int,
        metrics: FolderGridMetrics, outgoing: FolderPageSurface
    ) -> Int {
        context.edgePagingTask = nil
        context.edgePagingDirection = nil
        context.isEdgePageTurnInFlight = true
        context.hasCrossedPages = true
        context.edgePagingGeneration &+= 1
        context.destinationAbsoluteIndex = destinationIndex

        let pageStart = page * metrics.itemsPerPage
        _ = dragInteraction.update(
            target: .pageInsertion(page: page, index: max(0, destinationIndex - pageStart))
        )

        folderPresentation.cancelIconLoading()
        for presentation in outgoing.presentations {
            presentation.button.isHidden = true
        }

        return context.edgePagingGeneration
    }
}
