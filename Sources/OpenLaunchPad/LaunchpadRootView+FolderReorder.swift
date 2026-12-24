import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    func previewFolderItemReorder(
        _ context: FolderItemDragSession, destinationAbsoluteIndex: Int, previousDestinationAbsoluteIndex: Int? = nil,
        animated: Bool = true
    ) {
        guard let geometry = folderReorderGeometry(),
              let projectedApplications = context.projection.applications(at: destinationAbsoluteIndex),
              case let .application(sourceApplication) = context.sourceEntry.item
        else {
            return
        }

        let pageStart = geometry.pageStartIndex
        let pageEnd = min(pageStart + geometry.metrics.itemsPerPage, projectedApplications.count)
        guard pageStart <= pageEnd else {
            return
        }
        let pageApplications = Array(projectedApplications[pageStart ..< pageEnd])
        let targetLocalIndexByIdentity = Dictionary(
            uniqueKeysWithValues: pageApplications.enumerated().map { ($0.element.id, $0.offset) }
        )

        let previousAbsoluteIndex = previousDestinationAbsoluteIndex ?? context.destinationAbsoluteIndex
        let transition = LaunchpadVisualStyle.dragReflowTransition(
            movedForward: destinationAbsoluteIndex > previousAbsoluteIndex
        )
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let reflowBatchMediaTime = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for presentation in folderPresentation.folderPresentations {
            let identity = presentation.button.application.id
            if identity == sourceApplication.id {
                presentation.tileLayer.opacity = 0
                presentation.button.isHidden = true
                continue
            }
            guard let targetLocalIndex = targetLocalIndexByIdentity[identity],
                  let targetFrames = folderPageItemFrames(
                      localIndex: targetLocalIndex, visibleCount: pageApplications.count, metrics: geometry.metrics
                  )
            else {
                continue
            }

            updateFolderReorderTile(
                presentation,
                frames: targetFrames,
                animated: shouldAnimate,
                transition: transition,
                startTime: reflowBatchMediaTime
            )
        }

        CATransaction.commit()
    }

    func restoreFolderItemReorderPreview(_ context: FolderItemDragSession, animated: Bool) {
        let previousDestination = context.destinationAbsoluteIndex
        context.destinationAbsoluteIndex = context.projection.sourceIndex
        previewFolderItemReorder(
            context, destinationAbsoluteIndex: context.projection.sourceIndex,
            previousDestinationAbsoluteIndex: previousDestination, animated: animated
        )
    }

    /// Adopt the already-visible reorder instead of replacing the folder's
    /// panel, icon bitmaps, and raster caches at the end of the landing.
    /// Called inside the same disabled-actions transaction that retires the proxy.
    func adoptCommittedFolderReorder(_ context: FolderItemDragSession) -> Bool {
        guard openFolderID == context.folderID, let geometry = folderReorderGeometry(),
              let surface = folderPaging.surfaces[folderPaging.page], surface.layer.superlayer != nil,
              let expected = context.projection.applications(at: context.destinationAbsoluteIndex),
              geometry.folder.applications.map(\.id) == expected.map(\.id)
        else {
            return false
        }

        let applications = Array(
            geometry.folder.applications[geometry.pageStartIndex ..< geometry.pageStartIndex + geometry.visibleCount]
        )
        let folderID = context.folderID
        let byIdentity = Dictionary(
            uniqueKeysWithValues: folderPresentation.folderPresentations.map { ($0.button.application.id, $0) }
        )
        let presentations = applications.compactMap { byIdentity[$0.id] }
        let frames = applications.indices.compactMap {
            folderPageItemFrames(localIndex: $0, visibleCount: applications.count, metrics: geometry.metrics)
        }
        guard presentations.count == applications.count, frames.count == applications.count else {
            return false
        }

        retireOffscreenFolderReorderPages()
        folderHiddenApplicationID = nil
        for (index, presentation) in presentations.enumerated() {
            let application = applications[index]
            let itemFrames = frames[index]
            let absoluteIndex = geometry.pageStartIndex + index
            restoreCommittedFolderTile(
                presentation,
                in: surface,
                frames: itemFrames,
                restoresIcon: application.id == context.trackingButton.application.id
            )
            rebindFolderPointerDown(
                presentation, folderID: folderID, application: application, absoluteIndex: absoluteIndex,
                frames: itemFrames
            )
            revealCommittedFolderButton(presentation.button)
        }
        updateCommittedFolderSurface(
            surface,
            presentations: presentations,
            applications: applications,
            geometry: geometry
        )

        finishFolderTrackingAfterReorder(context, presentations: presentations)
        return true
    }

    private func retireOffscreenFolderReorderPages() {
        // Offscreen pages still describe the old order; retire only those.
        for (page, cached) in folderPaging.surfaces where page != folderPaging.page {
            detachFolderButtons(from: cached)
            cached.layer.removeAllAnimations()
            cached.layer.removeFromSuperlayer()
        }
    }

    private func rebindFolderPointerDown(
        _ presentation: AppTilePresentation, folderID: UUID, application _: ApplicationRecord, absoluteIndex: Int,
        frames: GridItemFrames
    ) {
        // Closures created when the folder opened capture the old slot.
        // Rebind the committed geometry before allowing the next drag.
        presentation.button.onPointerDown = { [weak self, weak presentation] event in
            guard let self, let presentation else {
                return
            }
            folderItemPointerDown(
                folderID: folderID, absoluteIndex: absoluteIndex, frames: frames,
                presentation: presentation, event: event
            )
        }
    }

    private func finishFolderTrackingAfterReorder(
        _ context: FolderItemDragSession, presentations: [AppTilePresentation]
    ) {
        if presentations.contains(where: { $0.button === context.trackingButton }) {
            // Same-page reorder keeps the original button as a live target.
            context.trackingButton.endPointerTrackingWithoutCallback()
            dragInteraction.preserve(nil)
            dragInteraction.endExtraction()
        } else {
            context.sourceEntry.tileLayer.removeFromSuperlayer()
            retireFolderTrackingButtonAfterPointerCallback(context.trackingButton)
        }
    }

    private func animateFolderReorderMove(
        _ layer: CALayer, from visiblePosition: CGPoint, to targetPosition: CGPoint,
        transition: LaunchpadVisualStyle.DragReflowTransition, startTime: CFTimeInterval
    ) {
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: visiblePosition)
        move.toValue = NSValue(point: targetPosition)
        move.duration = transition.duration
        move.timingFunction = transition.timingFunction
        move.beginTime = layer.convertTime(startTime, from: nil)
        layer.add(move, forKey: "dragReflowPosition")
    }

    private func restoreCommittedFolderTile(
        _ presentation: AppTilePresentation, in surface: FolderPageSurface,
        frames: GridItemFrames, restoresIcon: Bool
    ) {
        if presentation.tileLayer.superlayer !== surface.layer {
            surface.layer.addSublayer(presentation.tileLayer)
        }
        presentation.tileLayer.position = frames.cell.center
        presentation.tileLayer.opacity = 1
        if restoresIcon {
            presentation.iconLayer.removeAnimation(forKey: "iconPressedOpacity")
            presentation.iconLayer.opacity = 1
            presentation.iconLayer.setAffineTransform(.identity)
        }
        presentation.button.frame = frames.icon
    }

    private func revealCommittedFolderButton(_ button: AppTileButton) {
        if button.superview == nil {
            addSubview(button)
        }
        button.isEnabled = true
        button.isHidden = false
    }

    private func updateFolderReorderTile(
        _ presentation: AppTilePresentation, frames targetFrames: GridItemFrames, animated shouldAnimate: Bool,
        transition: LaunchpadVisualStyle.DragReflowTransition, startTime reflowBatchMediaTime: CFTimeInterval
    ) {
        let visiblePosition = presentation.tileLayer.presentation()?.position ?? presentation.tileLayer.position
        presentation.tileLayer.removeAnimation(forKey: "dragReflowPosition")
        presentation.tileLayer.position = targetFrames.cell.center
        presentation.tileLayer.opacity = 1
        presentation.button.frame = targetFrames.icon

        guard shouldAnimate, visiblePosition != targetFrames.cell.center else {
            return
        }
        animateFolderReorderMove(
            presentation.tileLayer,
            from: visiblePosition,
            to: targetFrames.cell.center,
            transition: transition,
            startTime: reflowBatchMediaTime
        )
    }

    private func updateCommittedFolderSurface(
        _ surface: FolderPageSurface, presentations: [AppTilePresentation], applications: [ApplicationRecord],
        geometry: FolderReorderGeometry
    ) {
        folderPresentation.folderPresentations = presentations
        folderPaging.replaceCurrentSurface(
            layer: surface.layer, presentations: presentations, applications: applications
        )
        updateFolderSelectionAppearance(itemsPerPage: geometry.metrics.itemsPerPage)
        stageAdjacentFolderPageSurfaces(
            folder: geometry.folder, metrics: geometry.metrics,
            scale: window?.backingScaleFactor ?? displayContext.backingScaleFactor
        )
    }
}
