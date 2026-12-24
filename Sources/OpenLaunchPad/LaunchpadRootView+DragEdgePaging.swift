import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    enum DragEdgeMetrics {
        // OPENLAUNCHPAD_ADAPTIVE_EDGE_PAGING_ZONE_V11
        //
        // Keep edge paging proportional to the current logical display width.
        // Previously the 4% rule was capped at only 96pt, which meant a native
        // 3840pt-wide 4K display received the same narrow zone as much smaller
        // displays. A 192pt ceiling preserves the existing 4% behaviour on
        // normal displays while allowing large canvases to scale naturally.
        //
        // Examples:
        //   1710pt ->  68.4pt
        //   1920pt ->  76.8pt
        //   2560pt -> 102.4pt
        //   3008pt -> 120.3pt
        //   3440pt -> 137.6pt
        //   3840pt -> 153.6pt
        static let minimumWidth: CGFloat = 56
        static let maximumWidth: CGFloat = 192
        static let widthFraction: CGFloat = 0.04
        static let dwell: Duration = .milliseconds(400)
        static let pageDuration: CFTimeInterval = 0.45
    }

    func dragEdgeDirection(at point: CGPoint, metrics: GridMetrics) -> Int? {
        let edgeWidth = min(
            DragEdgeMetrics.maximumWidth,
            max(DragEdgeMetrics.minimumWidth, bounds.width * DragEdgeMetrics.widthFraction)
        )
        guard point.y >= metrics.contentFrame.minY, point.y <= metrics.contentFrame.maxY, point.x >= bounds.minX,
              point.x <= bounds.maxX
        else {
            return nil
        }
        if point.x <= bounds.minX + edgeWidth {
            return metrics.isRightToLeft ? 1 : -1
        }
        if point.x >= bounds.maxX - edgeWidth {
            return metrics.isRightToLeft ? -1 : 1
        }
        return nil
    }

    func updateDragEdgePaging(at point: CGPoint, session: LaunchpadDragSession) {
        guard let metrics = currentMetrics, !session.isEdgePageTransitionActive, !session.hasReleased else {
            return
        }
        let direction = dragEdgeDirection(at: point, metrics: metrics)
        // Existing pages may be traversed freely. Offer one temporary trailing
        // page, not an unbounded train of empty pages while the pointer rests.
        let existingCount = session.projectionBaselineDocument.normalizedForPageCapacity(metrics.itemsPerPage).pages
            .count
        guard let direction, (0 ... existingCount).contains(currentPage + direction) else {
            session.edgePagingTask?.cancel()
            session.edgePagingTask = nil
            session.edgePagingDirection = nil
            return
        }
        guard session.edgePagingDirection != direction || session.edgePagingTask == nil else {
            return
        }
        session.edgePagingTask?.cancel()
        session.edgePagingDirection = direction
        session.edgePagingTask = Task { @MainActor [weak self, weak session] in
            try? await Task.sleep(for: DragEdgeMetrics.dwell)
            guard !Task.isCancelled, let self, let session, dragSession === session, !session.hasReleased,
                  !session.isEdgePageTransitionActive, session.edgePagingDirection == direction,
                  let metrics = currentMetrics,
                  dragEdgeDirection(at: session.lastPointerPoint, metrics: metrics) == direction
            else {
                return
            }
            session.edgePagingTask = nil
            performDragEdgePageTurn(direction: direction, session: session)
        }
    }

    func projectedDocument(
        _ session: LaunchpadDragSession, location: DragPageLocation, metrics: GridMetrics
    ) -> LauncherLayoutDocument? {
        guard var draft = try? LauncherLayoutDraft(document: session.projectionBaselineDocument) else {
            return nil
        }
        do {
            try draft.moveRootItem(
                session.sourceEntry.item.id, toPage: location.page, at: location.index,
                pageCapacity: metrics.itemsPerPage
            )
            return draft.document
        } catch { return nil }
    }

    private func performDragEdgePageTurn(direction: Int, session: LaunchpadDragSession) {
        guard dragSession === session, !session.hasReleased, !session.isEdgePageTransitionActive,
              let metrics = currentMetrics, let outgoing = session.previewSurface ?? activeSurface
        else {
            return
        }
        let baseline = session.projectionBaselineDocument.normalizedForPageCapacity(metrics.itemsPerPage)
        let targetPage = currentPage + direction
        guard (0 ... baseline.pages.count).contains(targetPage) else {
            return
        }
        let targetItems = baseline.pages.indices.contains(targetPage) ? baseline.pages[targetPage] : []
        let sourceID = session.sourceEntry.item.id
        let targetCount = targetItems.filter { item in
            switch (item, sourceID) {
            case let (.application(ref), .application(id)): return ref.identity != id
            case let (.folder(folder), .folder(id)): return folder.id != id
            default: return true
            }
        }.count
        // Reserve an actual slot on a full page, so the dragged app stays here;
        // the previous final app overflows forward. A partial page may append.
        let location = DragPageLocation(
            page: targetPage, index: direction > 0 ? min(targetCount, metrics.itemsPerPage - 1) : 0
        )
        guard let document = projectedDocument(session, location: location, metrics: metrics) else {
            return
        }
        let projection = pageProjection(metrics: metrics, document: document)
        let scale = window?.backingScaleFactor ?? 1
        let incoming = makePageSurface(
            pageIndex: targetPage, items: projection.items, metrics: metrics, scale: scale, projection: projection
        )
        incoming.entries.first { $0.item.id == sourceID }?.tileLayer.removeFromSuperlayer()
        let generation = prepareDragEdgeSession(
            session,
            location: location,
            document: document,
            incoming: incoming,
            outgoing: outgoing
        )

        let transition = prepareDragEdgeTransition(
            outgoing: outgoing, incoming: incoming, metrics: metrics, direction: direction
        )
        let finish: @MainActor () -> Void = { [weak self, weak session] in
            guard let self, let session, dragSession === session, session.edgeGeneration == generation else {
                return
            }
            finishDragEdgeTransition(
                session, transition: transition, pageCount: projection.pageCount, scale: scale
            )
        }
        animateDragEdgeTransition(transition, finish: finish)
    }

    fileprivate struct DragEdgeTransition {
        let outgoing: LaunchpadPageSurface
        let incoming: LaunchpadPageSurface
        let metrics: GridMetrics
        let resting: CGPoint
        let distance: CGFloat
    }

    private func prepareDragEdgeTransition(
        outgoing: LaunchpadPageSurface, incoming: LaunchpadPageSurface, metrics: GridMetrics, direction: Int
    ) -> DragEdgeTransition {
        // Retire every other visible page tree before bringing in the projection.
        // The source button stays attached until mouseUp even on a return visit.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for surface in pageSurfaces.values where surface !== outgoing {
            surface.layer.removeAllAnimations()
            surface.layer.removeFromSuperlayer()
        }
        let resting = CGPoint(x: bounds.midX, y: bounds.midY)
        let visualDirection = CGFloat(metrics.isRightToLeft ? -direction : direction)
        let distance = visualDirection * bounds.width
        outgoing.layer.removeAllAnimations()
        outgoing.layer.frame = bounds
        outgoing.layer.opacity = 1
        outgoing.layer.isHidden = false
        incoming.layer.position = CGPoint(x: resting.x + distance, y: resting.y)
        rootLayer.insertSublayer(incoming.layer, below: fixedOverlayLayer)
        CATransaction.commit()

        return DragEdgeTransition(
            outgoing: outgoing, incoming: incoming, metrics: metrics, resting: resting, distance: distance
        )
    }

    private func finishDragEdgeTransition(
        _ session: LaunchpadDragSession, transition: DragEdgeTransition, pageCount: Int, scale: CGFloat
    ) {
        let outgoing = transition.outgoing
        let incoming = transition.incoming
        let resting = transition.resting
        let targetPage = incoming.pageIndex
        let metrics = transition.metrics
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoing.layer.removeAllAnimations()
        outgoing.layer.removeFromSuperlayer()
        incoming.layer.removeAllAnimations()
        incoming.layer.position = resting
        CATransaction.commit()
        if let stale = pageSurfaces[targetPage], stale !== incoming {
            if stale !== session.originalSurface {
                detachButtons(from: stale)
            }
            stale.layer.removeFromSuperlayer()
        }
        currentPage = targetPage
        activeSurface = incoming
        pageContentLayer = incoming.layer
        pageSurfaces[targetPage] = incoming
        session.previewSurface = incoming
        session.usesInPlacePreview = false
        session.isEdgePageTransitionActive = false
        session.edgeIncomingSurface = nil
        session.edgeOutgoingSurface = nil
        session.edgePagingDirection = nil
        updatePageIndicator(pageCount: pageCount, metrics: metrics, scale: scale)
        if let point = session.pendingCompletionPoint {
            session.pendingCompletionPoint = nil
            completeDragInteraction(at: point)
        } else {
            // Re-arm from this page; no exit/re-entry requirement.
            updateDragInteraction(at: session.lastPointerPoint)
        }
    }

    private func animateDragEdgeTransition(
        _ transition: DragEdgeTransition, finish: @escaping @MainActor () -> Void
    ) {
        let outgoing = transition.outgoing
        let incoming = transition.incoming
        let resting = transition.resting
        let distance = transition.distance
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
        let outgoingEnd = CGPoint(x: resting.x - distance, y: resting.y)
        outgoing.layer.position = outgoingEnd
        incoming.layer.position = resting
        outgoing.layer.add(animation(resting, outgoingEnd), forKey: "dragEdgePageOut")
        incoming.layer.add(animation(CGPoint(x: resting.x + distance, y: resting.y), resting), forKey: "dragEdgePageIn")
        CATransaction.commit()
    }

    private func prepareDragEdgeSession(
        _ session: LaunchpadDragSession, location: DragPageLocation, document: LauncherLayoutDocument,
        incoming: LaunchpadPageSurface, outgoing: LaunchpadPageSurface
    ) -> Int {
        clearDragIntent(session)
        session.previewLocation = location
        session.projectedDocument = document
        session.hasCrossedPages = true
        session.edgeGeneration &+= 1
        session.isEdgePageTransitionActive = true
        session.edgeIncomingSurface = incoming
        session.edgeOutgoingSurface = outgoing
        setDragTarget(.pageInsertion(page: location.page, index: location.index), session: session)

        return session.edgeGeneration
    }
}
