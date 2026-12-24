import AppCore
import AppKit

extension LaunchpadRootView {
    func requestUpdateCheck() {
        guard !isResettingLayout, dragSession == nil, !isCommittingLayout, !isFinishingDragVisuals,
              !suppressesResignActiveDismissal
        else {
            NSSound.beep()
            return
        }
        onUpdateCheckRequested?()
    }

    func confirmResetLaunchpad() {
        guard !isResettingLayout, !isPageTransitionActive, dragSession == nil, !isCommittingLayout,
              !isFinishingDragVisuals, let window
        else {
            NSSound.beep()
            return
        }

        isResettingLayout = true
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Reset Launchpad?"
        alert.informativeText = "This removes your custom app order and folders, then restores the default layout."
        alert.addButton(withTitle: "Reset Launchpad")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                guard response == .alertFirstButtonReturn else {
                    isResettingLayout = false
                    return
                }
                await resetLaunchpad()
            }
        }
    }

    private func resetLaunchpad() async {
        cancelDragInteraction(animated: false)
        closeFolder(animated: false)
        searchField.resetForPresentation()
        window?.makeFirstResponder(self)
        setPageHitTargetsEnabled(false)
        let discovery = await catalog.refreshOutcome()
        do {
            let resetDocument = try await layoutStore.reset(
                applications: discovery.applications, completeness: discovery.completeness
            )
            catalogRefreshTasks.cancelReview()
            applications = discovery.applications
            layoutDocument = resetDocument
            currentPage = 0
            selectedIndex = -1
            resetPageTransition()
            pageScrollGesture = PageScrollGesture()
            invalidatePageSurfaceCache()
            isResettingLayout = false
            setPageHitTargetsEnabled(true)
            window?.makeFirstResponder(self)
            needsLayout = true
        } catch {
            isResettingLayout = false
            setPageHitTargetsEnabled(true)
            presentResetFailure(error)
        }
    }

    private func presentResetFailure(_ error: Error) {
        guard let window else {
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Launchpad Couldn’t Be Reset"
        if error as? LauncherLayoutStoreError == .incompleteCatalogForReset {
            alert.informativeText =
                "The application scan was incomplete, so your current layout was kept unchanged. "
                    + "Try again in a moment."
        } else {
            alert.informativeText = "Your current layout was kept unchanged."
        }
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }
}
