import AppCore
import AppKit
import QuartzCore

extension LaunchpadRootView {
    func releasePresentationResourcesForIdle() {
        guard presentationResourcesActive else {
            return
        }
        presentationResourcesActive = false

        // Stop work which could repopulate decoded icons after the cache is
        // emptied. The application/layout model remains resident and cheap.
        cancelIconPrewarming()
        iconPrewarmTasks.cancelPresentation()
        folderPresentation.cancelIconLoading()

        resetIdlePagingState()

        discardIdleInteractionState()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Detach every AppKit hit target before releasing the page objects.
        for surface in pageSurfaces.values {
            detachButtons(from: surface)
            surface.layer.removeAllAnimations()
            surface.layer.shouldRasterize = false
            surface.layer.removeFromSuperlayer()
        }

        // Preview/drag page trees can be attached directly to rootLayer and
        // are not necessarily present in pageSurfaces. Keep only the two fixed
        // structural layers while the launcher is idle.
        for layer in rootLayer.sublayers ?? [] where layer !== fixedBackgroundLayer && layer !== fixedOverlayLayer {
            layer.removeAllAnimations()
            layer.shouldRasterize = false
            layer.removeFromSuperlayer()
        }

        dragOverlayLayer.removeAllAnimations()
        dragOverlayLayer.sublayers?.forEach { layer in
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }

        pageIndicatorLayer.string = nil
        wallpaperView.layer?.contents = nil
        CATransaction.commit()

        pageSurfaces.removeAll(keepingCapacity: false)
        activeSurface = nil
        renderedConfiguration = nil
        currentMetrics = nil

        // pageContentLayer is merely a handle used by transition code. Give it
        // a tiny empty layer rather than retaining the previously active tree.
        pageContentLayer = CALayer()
        pageContentLayer.frame = bounds
        pageContentLayer.contentsScale = displayContext.backingScaleFactor

        releaseDesktopImages()

        // Keep only first-page standalone icons plus tiny 64px previews for
        // each first-page folder's nine visible children. Later-page icons and
        // full-size folder contents remain presentation-only.
        iconPrewarmTasks.cancelIdleFirstPage()
        iconCache.removeTransient()
        contentRevision &+= 1
        needsLayout = false
        scheduleIdleFirstPageIconWarm()
    }

    private func resetIdlePagingState() {
        pagingDisplayLink?.isPaused = true
        interactivePageGeneration &+= 1
        interactivePageSwipe = nil
        pendingPageDirection = 0
        pageScrollGesture = PageScrollGesture()
        pageSwipeInputGate = PageSwipeInputGate()
        pageTransitionAnimator.reset(contentLayer: pageContentLayer, canvasBounds: bounds)
    }

    private func discardIdleInteractionState() {
        // A dismissal may race with a drag/folder gesture. Do not animate a
        // rollback while hidden: discard transient presentation state and let
        // the next opening rebuild from the committed layout document.
        dragSession?.edgePagingTask?.cancel()
        dragSession?.proxyLayer.removeAllAnimations()
        dragSession?.proxyLayer.removeFromSuperlayer()
        dragSession = nil
        dragVisuals.discard()
        dragCommit.discard()
        folderReorderCommit.discard()
        pendingPress = nil
        pendingFolderPress = nil
        if let folderItemDragSession {
            cancelFolderItemDragEdgePaging(folderItemDragSession)
        }

        // A presentation can disappear while a drag is still active (display
        // change, launcher dismissal, termination). End the tracking state
        // silently before detaching the preserved AppKit mouse owner.
        dragInteraction.discardPointerForIdle()

        folderItemDragSession = nil
        dragInteraction.finish()
        isCommittingLayout = false
        isFinishingDragVisuals = false

        if openFolderID != nil {
            closeFolder(animated: false)
        }
        removeFolderButtons()
        cleanupFolderOverlay()
    }
}
