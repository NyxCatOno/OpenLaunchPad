import AppCore
import AppKit
import LayoutCore
import QuartzCore

/// Folder-local commit and rollback handoffs. Geometry and preview updates stay
/// with the active drag; transaction completion uses the shared commit policy.
extension LaunchpadRootView {
    func completeFolderItemReorder(_ context: FolderItemDragSession, at center: CGPoint) {
        guard folderItemDragSession === context else {
            return
        }
        updateFolderDropPreview(context, at: center)

        guard context.destinationAbsoluteIndex != context.projection.sourceIndex,
              let geometry = folderReorderGeometry(),
              geometry.folder.id == context.folderID,
              case let .application(sourceApplication) = context.sourceEntry.item
        else {
            cancelFolderItemDragBeforeExit(animated: true)
            return
        }

        let draft: LauncherLayoutDraft
        do {
            var candidate = try LauncherLayoutDraft(document: layoutDocument)
            try candidate.moveApplication(
                sourceApplication.id, inFolder: context.folderID,
                toIndex: savedFolderIndex(for: context, moving: sourceApplication.id, in: geometry.folder)
            )
            guard candidate.hasChanges else {
                cancelFolderItemDragBeforeExit(animated: true)
                return
            }
            draft = candidate
        } catch {
            NSSound.beep()
            cancelFolderItemDragBeforeExit(animated: true)
            return
        }

        let destinationLocalIndexForState = max(0, context.destinationAbsoluteIndex - geometry.pageStartIndex)
        _ = dragInteraction.update(
            target: .pageInsertion(page: folderPaging.page, index: destinationLocalIndexForState)
        )
        guard dragInteraction.beginCommit() else {
            cancelFolderItemDragBeforeExit(animated: true)
            return
        }

        cancelFolderItemDragEdgePaging(context)
        folderItemDragSession = nil
        pendingFolderPress = nil
        folderReorderCommit.begin(context)
        isCommittingLayout = true
        context.trackingButton.isEnabled = false
        context.trackingButton.isHidden = true

        beginFolderReorderLanding(context, geometry: geometry, draft: draft)
    }

    /// A saved folder may hold references to applications that are not installed
    /// right now, so a visible slot is not always the saved index.
    private func savedFolderIndex(
        for context: FolderItemDragSession, moving source: ApplicationIdentity, in folder: ResolvedLaunchpadFolder
    ) -> Int {
        let slot = context.destinationAbsoluteIndex
        let saved = layoutDocument.items.lazy.compactMap { item -> LauncherFolder? in
            guard case let .folder(candidate) = item, candidate.id == folder.id else {
                return nil
            }
            return candidate
        }.first
        guard let saved,
              let index = ResolvedLaunchpadInsertionIndex.resolve(
                  visibleSlot: slot, pageIdentifiers: saved.applications.map { .application($0.identity) },
                  visibleIdentifiers: folder.applications.map { .application($0.id) },
                  sourceIdentifier: .application(source)
              )
        else {
            return slot
        }
        return index
    }

    func animateFolderReorderLanding(_ context: FolderItemDragSession, to destinationCenter: CGPoint) -> (
        CFTimeInterval, CFTimeInterval
    ) {
        // Match the root-grid committed insertion landing exactly.
        // The old Folder-local 0.12 s ease-out made the dragged child snap
        // noticeably faster than the surrounding root-style reflow.
        let landingTransition = LaunchpadVisualStyle.dragCompletionTransition(kind: .insertion)
        let landingDuration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : landingTransition.duration
        let landingStartMediaTime = CACurrentMediaTime()

        CATransaction.begin()
        if landingDuration > 0 {
            CATransaction.setAnimationDuration(landingDuration)
            CATransaction.setAnimationTimingFunction(landingTransition.timingFunction)
        } else {
            CATransaction.setDisableActions(true)
        }
        context.proxyLayer.position = destinationCenter
        context.proxyLayer.setAffineTransform(.identity)
        context.proxyLayer.opacity = 1
        CATransaction.commit()

        return (landingStartMediaTime, landingDuration)
    }

    func persistFolderReorder(
        _ context: FolderItemDragSession, draft: LauncherLayoutDraft, landingStartMediaTime: CFTimeInterval,
        landingDuration: CFTimeInterval
    ) async {
        do {
            let committedDocument = try await layoutStore.commit(draft)

            folderReorderCommit.markPersistenceFinished(context)

            // A fast layout-store write must not remove the proxy before
            // the root-style landing animation has visibly completed.
            let elapsed = CACurrentMediaTime() - landingStartMediaTime
            let remaining = max(0, landingDuration - elapsed)
            if remaining > 0 {
                try? await Task.sleep(for: .seconds(remaining))
            }

            folderReorderCommit.markVisualsFinished(context)
            guard folderReorderCommit.consumeIfReady(context) else {
                return
            }

            presentCommittedFolderReorder(context, document: committedDocument)
        } catch {
            folderReorderCommit.finishImmediately(context)
            guard folderReorderCommit.consumeIfReady(context) else {
                return
            }
            _ = dragInteraction.beginRollback()
            await restoreLayout(afterFailedSaveFrom: draft.snapshot)
            folderPaging.selectPage(context.sourcePage)
            NSSound.beep()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            folderHiddenApplicationID = nil
            if openFolderID == context.folderID {
                renderFolderOverlay(animated: false)
            } else {
                needsLayout = true
                layoutSubtreeIfNeeded()
            }
            context.proxyLayer.removeAllAnimations()
            context.proxyLayer.removeFromSuperlayer()
            CATransaction.commit()
            retireFolderTrackingButtonAfterPointerCallback(context.trackingButton)
        }
        isCommittingLayout = false
        dragInteraction.finish()
    }
}

extension LaunchpadRootView {
    private func beginFolderReorderLanding(
        _ context: FolderItemDragSession, geometry: FolderReorderGeometry, draft: LauncherLayoutDraft
    ) {
        let destinationLocalIndex = context.destinationAbsoluteIndex - geometry.pageStartIndex
        let destinationCenter =
            folderPageItemFrames(
                localIndex: destinationLocalIndex, visibleCount: geometry.visibleCount, metrics: geometry.metrics
            )?.cell
            .center ?? context.proxyLayer.position

        let (landingStartMediaTime, landingDuration) = animateFolderReorderLanding(context, to: destinationCenter)

        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            await persistFolderReorder(
                context, draft: draft, landingStartMediaTime: landingStartMediaTime, landingDuration: landingDuration
            )
        }
    }

    private func presentCommittedFolderReorder(_ context: FolderItemDragSession, document: LauncherLayoutDocument) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutDocument = document
        invalidatePageSurfaceCache()
        if !adoptCommittedFolderReorder(context) {
            context.sourceEntry.tileLayer.removeFromSuperlayer()
            folderHiddenApplicationID = nil
            if openFolderID == context.folderID {
                renderFolderOverlay(animated: false)
            } else {
                needsLayout = true
                layoutSubtreeIfNeeded()
            }
            retireFolderTrackingButtonAfterPointerCallback(context.trackingButton)
        }
        // The destination owns the full-resolution artwork before
        // its proxy disappears, without implicit layer cross-fades.
        context.proxyLayer.removeAllAnimations()
        context.proxyLayer.removeFromSuperlayer()
        CATransaction.commit()
    }
}
