import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    func updateDragIntent(_ session: LaunchpadDragSession) {
        let hits = dragHitTargets(session)
        let candidate = hits.merge ?? (hits.insertion == .outside ? nil : hits.insertion)
        let generation = session.intentState.generation
        let decision = session.intentState.update(
            candidate: candidate, at: CACurrentMediaTime(),
            // Movement toward an icon must reach its merge zone before a
            // gutter insertion can displace it. Stationary timer samples do not
            // restart the dwell, preserving deliberate reorder holds.
            restartDwell: candidate?.isInsertion == true && hits.isMovingTowardMerge
        )
        session.previousIntentIconFrame = draggedIconFrame(for: session)
        if generation != session.intentState.generation {
            session.intentTask?.cancel()
            session.intentTask = nil
            session.folderSpringOpenTask?.cancel()
            session.folderSpringOpenTask = nil
        }

        if session.hasReleased {
            // A quick drop still means insertion. Waiting for merge never
            // moves the target, but must not turn an early release into a no-op.
            let target: LauncherDropTarget
            if case let .ready(ready) = decision, !ready.isInsertion {
                target = ready
            } else {
                target = hits.insertion
            }
            applyDragPreviewTarget(target, session: session)
            return
        }

        switch decision {
        case .hold:
            // Do not materialize the insertion fallback while acquiring a
            // folder, even when this drag has not created its first preview.
            let heldTarget: LauncherDropTarget =
                session.previewLocation.map { .pageInsertion(page: $0.page, index: $0.index) } ?? .outside
            setDragTarget(candidate == nil ? .outside : heldTarget, session: session)
            scheduleDragIntent(session)
        case let .ready(target):
            session.intentTask?.cancel()
            session.intentTask = nil
            switch target {
            case .application, .folder:
                // Short dwell means “folder drop is ready”, not “open the folder”.
                // Keep the target locked/highlighted. A mouseUp now commits a
                // closed folder; only a continuous one-second hold spring-opens it.
                setDragTarget(target, session: session)
                scheduleFolderSpringOpen(target, session: session)
                return
            case .insertion, .pageInsertion, .outside:
                session.folderSpringOpenTask?.cancel()
                session.folderSpringOpenTask = nil
            }
            applyDragPreviewTarget(target, session: session)
        }
    }

    // OPENLAUNCHPAD_NATIVE_FOLDER_CREATION_V2
    @discardableResult func beginFolderCreationPreview(
        _ target: LauncherDropTarget, session: LaunchpadDragSession
    ) -> Bool {
        guard session.folderCreationPreview == nil, case let .application(sourceIdentity) = session.sourceEntry.item.id
        else {
            return false
        }

        let surface = session.previewSurface ?? activeSurface
        let targetFrame: CGRect? = {
            guard let surface else {
                return nil
            }
            return surface.entries.first { entry in
                switch target {
                case let .application(identity): return entry.item.id == .application(identity)
                case let .folder(folderID): return entry.item.id == .folder(folderID)
                case .insertion, .pageInsertion, .outside: return false
                }
            }.map { visibleIconFrame(for: $0) }
        }()

        let folderID: UUID
        do {
            switch target {
            case let .application(targetIdentity):
                folderID = UUID()
                try session.draft.mergeApplications(
                    source: sourceIdentity, target: targetIdentity, folderID: folderID, customTitle: "Untitled"
                )
            case let .folder(existingFolderID):
                folderID = existingFolderID
                try session.draft.addApplication(sourceIdentity, toFolder: existingFolderID)
            case .insertion, .pageInsertion, .outside: return false
            }
        } catch { return false }

        session.intentTask?.cancel()
        session.intentTask = nil
        session.folderSpringOpenTask?.cancel()
        session.folderSpringOpenTask = nil
        setDragTarget(target, session: session)
        session.folderCreationPreview = FolderCreationPreview(
            folderID: folderID, target: target, sourceIdentity: sourceIdentity
        )
        folderHiddenApplicationID = sourceIdentity

        folderPresentation.folderAnimationSourceFrame = targetFrame
        openFolderID = folderID
        folderPaging.selectPage(0, selectedIndex: -1)
        folderPaging.scrollGesture = PageScrollGesture()
        searchField.isHidden = true
        setPageHitTargetsEnabled(false, preserving: session.sourceEntry.button)
        setFolderBackgroundVisible(true, animated: true)
        renderFolderOverlay(animated: true)
        return true
    }

    func applyDragPreviewTarget(_ target: LauncherDropTarget, session: LaunchpadDragSession) {
        if case let .pageInsertion(page, index) = target, let metrics = currentMetrics {
            updateDragPreviewLayout(
                session, location: DragPageLocation(page: page, index: index), animated: true, metrics: metrics
            )
        }
        setDragTarget(target, session: session)
    }

    func setDragTarget(_ target: LauncherDropTarget, session: LaunchpadDragSession) {
        session.target = target
        _ = dragInteraction.update(target: target)
        updateDropHighlight(target)
    }

    func clearDragIntent(_ session: LaunchpadDragSession) {
        session.intentTask?.cancel()
        session.intentTask = nil
        session.folderSpringOpenTask?.cancel()
        session.folderSpringOpenTask = nil
        session.intentState.reset()
    }

    private func scheduleDragIntent(_ session: LaunchpadDragSession) {
        guard session.intentTask == nil, let deadline = session.intentState.deadline, !session.hasReleased else {
            return
        }
        let generation = session.intentState.generation
        session.intentTask = Task { @MainActor [weak self, weak session] in
            try? await Task.sleep(for: .seconds(max(0, deadline - CACurrentMediaTime())))
            guard !Task.isCancelled, let self, let session, dragSession === session, !session.hasReleased,
                  !session.isEdgePageTransitionActive, session.intentState.generation == generation
            else {
                return
            }

            session.intentTask = nil
            // Re-sample visible target geometry: an in-flight reflow may have
            // moved it since the last pointer event. Time alone cannot arm it.
            updateDragInteraction(at: session.lastPointerPoint)
        }
    }

    private func scheduleFolderSpringOpen(_ target: LauncherDropTarget, session: LaunchpadDragSession) {
        guard session.folderCreationPreview == nil, session.folderSpringOpenTask == nil, !session.hasReleased,
              !session.isEdgePageTransitionActive, session.intentState.isReady, session.intentState.candidate == target,
              let beganAt = session.intentState.beganAt, !target.isInsertion, target != .outside
        else {
            return
        }

        let generation = session.intentState.generation
        let deadline = beganAt + FolderSpringOpenMetrics.dwell
        session.folderSpringOpenTask = Task { @MainActor [weak self, weak session] in
            try? await Task.sleep(for: .seconds(max(0, deadline - CACurrentMediaTime())))
            guard !Task.isCancelled, let self, let session, dragSession === session, !session.hasReleased,
                  !session.isEdgePageTransitionActive, session.folderCreationPreview == nil,
                  session.intentState.generation == generation, session.intentState.isReady,
                  session.intentState.candidate == target, dragHitTargets(session).merge == target
            else {
                return
            }

            session.folderSpringOpenTask = nil
            _ = beginFolderCreationPreview(target, session: session)
        }
    }

    private enum FolderSpringOpenMetrics {
        // Total stable overlap before spring-loading the folder. The shorter
        // LauncherDragIntentState merge dwell only arms a closed-folder drop.
        // OPENLAUNCHPAD_FOLDER_SPRING_OPEN_DWELL_100_V2
        static let dwell: TimeInterval = 1.0
    }

    private func draggedIconFrame(for session: LaunchpadDragSession) -> CGRect {
        let frames = session.originalFramesByIdentifier[session.sourceEntry.item.id] ?? session.sourceEntry.frames
        // The dragged end follows this event, not last frame's presentation.
        // Immutable grab geometry also survives in-place reflow and page turns.
        let center = CGPoint(
            x: session.lastPointerPoint.x - session.pointerOffset.dx,
            y: session.lastPointerPoint.y - session.pointerOffset.dy
        )
        return frames.icon.offsetBy(dx: center.x - frames.cell.midX, dy: center.y - frames.cell.midY)
    }

    private func dragHitTargets(_ session: LaunchpadDragSession) -> DragTargetResolver.Result {
        guard let metrics = currentMetrics else {
            return DragTargetResolver.Result(insertion: .outside, merge: nil)
        }
        let source = session.sourceEntry
        let draggedFrame = draggedIconFrame(for: session)
        let insertion = dragInsertionTarget(session, draggedFrame: draggedFrame, metrics: metrics)

        guard case .application = source.item, let surface = session.previewSurface ?? activeSurface else {
            return DragTargetResolver.Result(insertion: insertion, merge: nil)
        }
        let targets = surface.entries.filter { $0.item.id != source.item.id && $0.tileLayer.superlayer != nil }.map {
            let iconFrame = visibleIconFrame(for: $0)
            let cellFrame = $0.frames.cell.offsetBy(
                dx: iconFrame.midX - $0.frames.icon.midX, dy: iconFrame.midY - $0.frames.icon.midY
            )
            return FolderMergeGeometry.Target(id: $0.item.id, iconFrame: iconFrame, cellFrame: cellFrame)
        }
        return DragTargetResolver.resolveMerge(
            insertion: insertion,
            motion: .init(icon: draggedFrame, previousIcon: session.previousIntentIconFrame),
            candidate: session.intentState.candidate, targets: targets
        )
    }

    private func dragInsertionTarget(_ session: LaunchpadDragSession, draggedFrame: CGRect, metrics: GridMetrics)
        -> LauncherDropTarget {
        let source = session.sourceEntry
        let point = draggedFrame.center
        let baseline = session.projectionBaselineDocument.normalizedForPageCapacity(metrics.itemsPerPage)
        let pageItems = baseline.pages.indices.contains(currentPage) ? baseline.pages[currentPage] : []
        let pageIDs = pageItems.map { item -> LauncherLayoutItemIdentifier in
            switch item {
            case let .application(reference): return .application(reference.identity)
            case let .folder(folder): return .folder(folder.id)
            }
        }
        guard metrics.contentFrame.contains(point),
              let rawSlot = (0 ..< metrics.itemsPerPage).first(where: {
                  metrics.cellFrame(forItemAt: $0)?.contains(point) == true
              })
        else {
            return .outside
        }
        let surface = session.previewSurface ?? session.originalSurface
        let sourceCenter = surface.entries.first(where: { $0.item.id == source.item.id })?.frames.cell.center
        let projection = pageProjection(metrics: metrics, document: baseline)
        let visibleIDs = projection.pages.indices.contains(currentPage) ? projection.pages[currentPage].map(\.id) : []
        let context = DragTargetResolver.InsertionContext(
            source: source.item.id, page: currentPage,
            activeDragPage: session.previewLocation?.page ?? session.sourcePage,
            sourceCenter: sourceCenter, pageIdentifiers: pageIDs, visibleIdentifiers: visibleIDs, metrics: metrics
        )
        return DragTargetResolver.resolveInsertion(rawSlot: rawSlot, draggedIcon: draggedFrame, context: context)
    }
}
