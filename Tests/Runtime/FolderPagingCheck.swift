import AppCore
import AppKit
import QuartzCore

@main struct FolderPagingCheck {
    @MainActor static func main() {
        _ = NSApplication.shared
        var assertions = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            assertions += 1
        }
        checkSelection(check)
        checkDragProjection(check)
        checkCancellation(check)
        checkSwipeLifecycle(check)
        print("FOLDER PAGING: \(assertions) assertions passed")
    }

    private static func checkDragProjection(_ check: (Bool, String) -> Void) {
        let apps = (0 ..< 8).map { index in
            ApplicationRecord(
                displayName: "App \(index)", bundleIdentifier: "test.paging.\(index)",
                bundleURL: URL(fileURLWithPath: "/Applications/\(index).app")
            )
        }
        guard let projection = FolderDragProjection(applications: apps, source: apps[1].id) else {
            preconditionFailure("Missing source")
        }
        func destination(_ direction: Int, _ page: Int) -> Int? {
            projection.destinationIndexForEdgeTurn(direction: direction, targetPage: page, capacity: 3)
        }
        check(destination(1, 1) == 5, "Forward turn ends at the last slot")
        check(destination(1, 2) == 7, "Short final page has no extra slot")
        check(destination(-1, 1) == 3, "Reverse turn starts at the first slot")
        check(destination(1, 3) == nil && destination(-1, -1) == nil, "Page turns stay in bounds")
        check(projection.applications(at: 7)?.last == apps[1], "The dragged item moves to the end")
        check(projection.applications(at: 1) == apps, "Reversing a preview uses the original order")
        check(projection.applications(at: 8) == nil, "Invalid destination is rejected")
        check(FolderDragProjection(applications: [], source: apps[1].id) == nil, "Missing source is rejected")
    }

    @MainActor private static func checkSelection(_ check: (Bool, String) -> Void) {
        let paging = FolderPagingController()
        paging.selectPage(2, selectedIndex: 17)
        paging.selectPage(3)
        check(paging.page == 3 && paging.selectedIndex == 17, "Drag page handoff preserves selection")
        paging.selectPage(1, selectedIndex: -1)
        check(paging.page == 1 && paging.selectedIndex == -1, "Explicit page navigation clears selection")
        paging.selectItem(8)
        check(paging.selectedIndex == 8 && paging.page == 1, "Keyboard selection does not silently change page")
        paging.clampPage(pageCount: 0)
        check(paging.page == 0, "Empty folders clamp to page zero")
        let container = CALayer()
        let layer = CALayer()
        container.addSublayer(layer)
        paging.viewportLayer = container
        let indicator = CATextLayer()
        container.addSublayer(indicator)
        paging.indicatorLayer = indicator
        paging.replaceCurrentSurface(layer: layer, presentations: [], applications: [])
        check(paging.surfaces.count == 1 && paging.contentLayer === layer, "Reorder replaces the current page cache")
        paging.resetTransition()
        paging.removeAllSurfaces(preserving: nil)
        check(paging.surfaces.isEmpty && layer.superlayer == nil, "Retired page layers leave the render tree")
        paging.releaseLayerReferences()
        check(paging.contentLayer == nil && paging.viewportLayer == nil, "Cleanup releases page layer references")
        check(paging.indicatorLayer == nil, "Cleanup releases the page indicator")
    }

    @MainActor private static func checkCancellation(_ check: (Bool, String) -> Void) {
        for width: CGFloat in [480, 900, 1400] {
            for direction in [-1, 1] {
                let paging = FolderPagingController()
                paging.selectPage(1, selectedIndex: 5)
                let outgoing = FolderPageSurface(pageIndex: 1, layer: CALayer(), presentations: [], applications: [])
                let incoming = FolderPageSurface(
                    pageIndex: 1 + direction, layer: CALayer(), presentations: [], applications: []
                )
                let resting = CGPoint(x: 700, y: 450)
                paging.swipe = InteractiveFolderPageSwipe(
                    outgoingSurface: outgoing, incomingSurface: incoming, targetPage: 1 + direction,
                    direction: direction, restingPosition: resting, width: width, timestamp: 1
                )
                outgoing.layer.position = CGPoint(x: resting.x + 20, y: resting.y)
                incoming.layer.add(CABasicAnimation(keyPath: "position"), forKey: "settle")
                let generation = paging.generation
                paging.cancelInteractiveSwipe()
                check(
                    paging.generation == generation + 1 && paging.swipe == nil, "Cancel invalidates delayed completion"
                )
                check(paging.page == 1 && paging.selectedIndex == 5, "Cancel preserves page and selection")
                check(outgoing.layer.position == resting && !outgoing.layer.isHidden, "Original page returns to rest")
                check(
                    incoming.layer.position.x == resting.x + CGFloat(direction) * width && incoming.layer.isHidden,
                    "Incoming page parks beyond the panel edge"
                )
                check(incoming.layer.animationKeys()?.isEmpty != false, "Cancel removes settling animations")
                paging.cancelInteractiveSwipe()
                check(paging.generation == generation + 1, "Repeated cancellation is a no-op")
            }
        }
    }

    @MainActor private static func checkSwipeLifecycle(_ check: (Bool, String) -> Void) {
        for direction in [-1, 1] {
            let paging = FolderPagingController()
            paging.selectPage(1, selectedIndex: 5)
            let viewport = CALayer()
            let outgoing = FolderPageSurface(pageIndex: 1, layer: CALayer(), presentations: [], applications: [])
            let incoming = FolderPageSurface(
                pageIndex: 1 + direction, layer: CALayer(), presentations: [], applications: []
            )
            let swipe = InteractiveFolderPageSwipe(
                outgoingSurface: outgoing, incomingSurface: incoming, targetPage: 1 + direction,
                direction: direction, restingPosition: CGPoint(x: 500, y: 300), width: 800, timestamp: 1
            )
            paging.beginSwipe(swipe, in: viewport)
            check(paging.swipe === swipe && incoming.layer.superlayer === viewport, "Owner stages incoming page")
            paging.updateSwipe(swipe, deltaX: -CGFloat(direction) * 100, timestamp: 1.01)
            check(swipe.translation == -CGFloat(direction) * 144, "Tracking preserves bounded gain")
            paging.presentSwipe(swipe)
            check(outgoing.layer.position.x == 500 + swipe.translation, "Owner presents tracking geometry")
            swipe.phase = .settling
            let translation = swipe.translation
            paging.updateSwipe(swipe, deltaX: 100, timestamp: 1.02)
            check(swipe.translation == translation, "Settling cannot accept tracking updates")
            check(paging.completeSwipe(swipe, commit: true), "Active swipe completes")
            check(paging.page == 1 + direction && paging.selectedIndex == -1, "Commit selects incoming page")
            check(paging.contentLayer === incoming.layer && paging.swipe == nil, "Commit transfers content ownership")
            check(!paging.completeSwipe(swipe, commit: false), "Repeated completion cannot reverse committed state")
            paging.beginSwipe(swipe, in: viewport)
            paging.cancelInteractiveSwipe()
            check(!paging.completeSwipe(swipe, commit: true), "Cancelled completion cannot change page")
        }
    }
}
