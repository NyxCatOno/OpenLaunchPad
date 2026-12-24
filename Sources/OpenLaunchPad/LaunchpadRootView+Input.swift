import AppCore
import AppKit

extension LaunchpadRootView {
    func handleMouseDown(_ event: NSEvent) {
        guard !isPageTransitionActive, dragSession == nil, !isFinishingDragVisuals, !isResettingLayout else {
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if openFolderID != nil {
            // The native title sits above the translucent panel. Treat it as an
            // interactive control before applying the "outside panel closes" rule.
            if folderPresentation.folderTitleEditor != nil {
                finishFolderTitleEditing(commit: true)
            } else if folderPresentation.folderTitleHitFrame.contains(point) {
                startFolderTitleEditing()
                return
            }

            if !folderPresentation.folderPanelFrame.contains(point) {
                closeFolder()
            }
            return
        }

        if let fallbackEntry = visibleRootEntry(at: point) {
            // Normally an AppTileButton/FolderTileButton receives this event.
            // Reaching the root means a transient hit-target lifecycle gap. Never
            // interpret a geometrically valid tile click as a background dismiss.
            if case let .folder(folder) = fallbackEntry.item {
                openFolder(folder.id, sourceFrame: visibleIconFrame(for: fallbackEntry))
            }
            return
        }

        requestClose()
    }

    // OPENLAUNCHPAD_VISIBLE_ROOT_ENTRY_ACCESS_REPAIR_V1
    private func visibleRootEntry(at point: CGPoint) -> LaunchpadPageEntry? {
        guard openFolderID == nil, let activeSurface else {
            return nil
        }
        return activeSurface.entries.first { entry in
            let frame = visibleIconFrame(for: entry).insetBy(dx: -4, dy: -4)
            return frame.contains(point)
        }
    }

    func handleKeyDown(_ event: NSEvent) {
        guard !isFinishingDragVisuals, !isResettingLayout else {
            return
        }

        if event.keyCode == 53, dragInteraction.state != .idle {
            cancelDragInteraction()
            return
        }
        if openFolderID != nil {
            handleFolderKeyDown(event)
            return
        }

        switch event.keyCode {
        case 53: requestClose()
        case 123: moveSelection(.left)
        case 124: moveSelection(.right)
        case 125: moveSelection(.down)
        case 126: moveSelection(.up)
        case 36, 76: activateSelectedItem()
        default: focusSearch(with: event)
        }
    }

    private func handleFolderKeyDown(_ event: NSEvent) {
        switch event.keyCode {
        case 53: closeFolder()
        case 123: moveFolderSelection(.left)
        case 124: moveFolderSelection(.right)
        case 125: moveFolderSelection(.down)
        case 126: moveFolderSelection(.up)
        case 36, 76: activateSelectedFolderItem()
        case 116: changeFolderPage(by: -1)
        case 121: changeFolderPage(by: 1)
        default: break
        }
    }

    func handleScrollWheel(_ event: NSEvent) {
        guard dragInteraction.state == .idle, !isCommittingLayout, !isFinishingDragVisuals, !isResettingLayout else {
            return
        }

        if openFolderID != nil {
            // OPENLAUNCHPAD_FOLDER_PAGING_FRAME_PACED_V15
            // Match root paging input semantics. Precise trackpad gestures are
            // direct-manipulation and are sampled onto the physical display's
            // refresh boundary. Wheel/phase-less input keeps the discrete path.
            if !event.phase.isEmpty || !event.momentumPhase.isEmpty {
                if folderPaging.inputGate.consumes(
                    phase: PageScrollPhase(event.phase), momentum: PageScrollMomentum(event.momentumPhase),
                    isAnimating: folderPaging.animator.isAnimating
                        || folderPaging.swipe?.phase == .settling
                ) {
                    return
                }
            }

            if handleInteractiveFolderPageSwipe(event) {
                return
            }

            if let direction = folderPaging.scrollGesture.consume(event) {
                changeFolderPage(by: direction)
            }
            return
        }

        // Finish the current transition without snapping back on a new gesture.
        // Keep rejecting that gesture's remainder even if settling ends midway.
        // Phase-less wheels must still update the discrete gesture's idle clock,
        // otherwise a long burst could be mistaken for a second page turn.
        if !event.phase.isEmpty || !event.momentumPhase.isEmpty {
            if pageSwipeInputGate.consumes(
                phase: PageScrollPhase(event.phase), momentum: PageScrollMomentum(event.momentumPhase),
                isAnimating: pageTransitionAnimator.isAnimating || interactivePageSwipe?.phase == .settling
            ) {
                return
            }
        }

        // Precise trackpad gestures use direct manipulation:
        // the page follows the fingers, then settles after release.
        if handleInteractivePageSwipe(event) {
            return
        }

        // Mouse wheels / phase-less events keep the discrete fallback.
        if let direction = pageScrollGesture.consume(event) {
            changePage(by: direction, queuesDuringTransition: false)
        }
    }

    private func focusSearch(with event: NSEvent) {
        let commandModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.isDisjoint(with: commandModifiers), let characters = event.characters,
              !characters.isEmpty, characters.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            super.keyDown(with: event)
            return
        }

        searchField.focus(in: window)
        searchField.insertText(characters)
    }

    func requestClose() {
        // The Folder -> root ownership handoff is not a user dismissal gesture.
        // Ignore any transient click-through/activation side effect until the
        // committed root surface owns both visuals and AppKit hit targets.
        guard !suppressesResignActiveDismissal else {
            return
        }
        cancelDragInteraction(animated: false)
        (window as? LaunchpadWindow)?.dismiss()
    }
}
