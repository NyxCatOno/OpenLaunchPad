import AppCore
import AppKit
import LayoutCore

extension LaunchpadRootView {
    func clampedFolderDragPointToGrid(_ point: CGPoint, metrics: FolderGridMetrics) -> CGPoint {
        CGPoint(
            x: min(max(point.x, metrics.gridFrame.minX), metrics.gridFrame.maxX),
            y: min(max(point.y, metrics.gridFrame.minY), metrics.gridFrame.maxY)
        )
    }

    func updateFolderItemDragDestination(at center: CGPoint, context: FolderItemDragSession) {
        guard let destination = folderReorderTargetIndex(at: center, context: context),
              destination != context.destinationAbsoluteIndex
        else {
            return
        }

        let previousDestination = context.destinationAbsoluteIndex
        context.destinationAbsoluteIndex = destination
        if let geometry = folderReorderGeometry() {
            _ = dragInteraction.update(
                target: .pageInsertion(page: folderPaging.page, index: max(0, destination - geometry.pageStartIndex))
            )
        }
        previewFolderItemReorder(
            context, destinationAbsoluteIndex: destination, previousDestinationAbsoluteIndex: previousDestination
        )
    }

    struct FolderReorderGeometry {
        let folder: ResolvedLaunchpadFolder
        let metrics: FolderGridMetrics
        let pageStartIndex: Int
        let visibleCount: Int
    }

    func folderReorderGeometry() -> FolderReorderGeometry? {
        guard let openFolderID, let folder = resolvedFolder(id: openFolderID) else {
            return nil
        }

        let allMetrics = solver.solveFolder(
            display: displayContext, requested: layoutPreferences, itemCount: folder.applications.count
        )
        let pageStartIndex = folderPaging.page * allMetrics.itemsPerPage
        guard pageStartIndex < folder.applications.count else {
            return nil
        }
        let pageEndIndex = min(pageStartIndex + allMetrics.itemsPerPage, folder.applications.count)
        let visibleCount = pageEndIndex - pageStartIndex

        // OPENLAUNCHPAD_FOLDER_PAGE_LOCAL_LAYOUT_V16
        // The open Folder panel uses one stable full-folder lattice on every
        // page. Reorder hit-testing must use that exact same lattice too;
        // solving a second, smaller Folder for a partial page makes its cells
        // disagree with the visuals after page one.
        return FolderReorderGeometry(
            folder: folder, metrics: allMetrics, pageStartIndex: pageStartIndex, visibleCount: visibleCount
        )
    }

    func projectedFolder(_ context: FolderItemDragSession, destinationAbsoluteIndex: Int)
        -> ResolvedLaunchpadFolder? {
        guard let folder = resolvedFolder(id: context.folderID),
              let applications = context.projection.applications(at: destinationAbsoluteIndex)
        else {
            return nil
        }
        return ResolvedLaunchpadFolder(id: folder.id, title: folder.title, applications: applications)
    }

    private func stabilizedFolderReorderLocalSlot(
        rawSlot: Int, center: CGPoint, context: FolderItemDragSession, geometry: FolderReorderGeometry
    ) -> Int {
        let currentLocalIndex = context.destinationAbsoluteIndex - geometry.pageStartIndex
        guard (0 ..< geometry.visibleCount).contains(currentLocalIndex), rawSlot != currentLocalIndex,
              let rawCell = geometry.metrics.cellFrame(forItemAt: rawSlot)
        else {
            return rawSlot
        }

        return GridReorderInsertion.resolve(
            rawSlot: rawSlot, currentSlot: currentLocalIndex, draggedCenterX: center.x, targetCell: rawCell,
            isRightToLeft: geometry.metrics.isRightToLeft
        )
    }

    private func folderReorderTargetIndex(at center: CGPoint, context: FolderItemDragSession) -> Int? {
        guard let geometry = folderReorderGeometry(), geometry.folder.id == context.folderID,
              geometry.metrics.gridFrame.contains(center),
              let rawSlot = (0 ..< geometry.visibleCount).first(where: {
                  geometry.metrics.cellFrame(forItemAt: $0)?.contains(center) == true
              })
        else {
            return context.destinationAbsoluteIndex
        }

        let slot = stabilizedFolderReorderLocalSlot(
            rawSlot: rawSlot, center: center, context: context, geometry: geometry
        )
        return geometry.pageStartIndex + min(slot, geometry.visibleCount - 1)
    }

    func updateFolderDropPreview(_ context: FolderItemDragSession, at center: CGPoint) {
        if let destination = folderReorderTargetIndex(at: center, context: context) {
            let previousDestination = context.destinationAbsoluteIndex
            context.destinationAbsoluteIndex = destination
            previewFolderItemReorder(
                context, destinationAbsoluteIndex: destination, previousDestinationAbsoluteIndex: previousDestination
            )
        }
    }
}
