import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    func makePageSurface(
        pageIndex: Int, items: [ResolvedLaunchpadItem], metrics: GridMetrics, scale: CGFloat,
        projection: ResolvedLaunchpadPages? = nil
    ) -> LaunchpadPageSurface {
        let layer = CALayer()
        layer.frame = bounds
        layer.contentsScale = scale
        let surface = LaunchpadPageSurface(pageIndex: pageIndex, layer: layer)

        guard !items.isEmpty else {
            addStatusText(
                isLoadingApplications ? "Loading applications…" : "No matching applications", to: layer, scale: scale
            )
            return surface
        }

        let projection = projection ?? pageProjection(metrics: metrics)
        let range = projection.range(forPage: pageIndex)
        let startIndex = range.lowerBound
        let endIndex = range.upperBound
        guard startIndex < endIndex else {
            return surface
        }
        let visibleCount = endIndex - startIndex
        let centersSearchResults = isSearchActive

        for (localIndex, item) in items[startIndex ..< endIndex].enumerated() {
            let frames =
                centersSearchResults
                    ? metrics.centeredItemFrames(forItemAt: localIndex, visibleItemCount: visibleCount)
                    : metrics.itemFrames(forItemAt: localIndex)
            guard let frames else {
                continue
            }
            let entry = makePageEntry(
                item: item, absoluteIndex: startIndex + localIndex, frames: frames, metrics: metrics, scale: scale
            )
            layer.addSublayer(entry.tileLayer)
            surface.entries.append(entry)
        }
        return surface
    }

    private func makePageEntry(
        item: ResolvedLaunchpadItem, absoluteIndex: Int, frames: GridItemFrames, metrics: GridMetrics, scale: CGFloat
    ) -> LaunchpadPageEntry {
        let presentation: LaunchpadTilePresentation
        switch item {
        case let .application(application):
            presentation = .application(
                AppTilePresentationFactory.make(
                    AppTileRenderInput(
                        application: application, cellFrame: frames.cell, iconFrame: frames.icon,
                        labelFrame: frames.label, scale: scale, selected: absoluteIndex == selectedIndex,
                        icon: iconCache.cgImage(for: application, pointSize: metrics.iconSize, scale: scale)
                    )
                )
            )
        case let .folder(folder):
            let miniaturePointSize = AppTilePresentationFactory.folderMiniatureIconPointSize(
                forRootIconSize: metrics.iconSize
            )
            let childIcons = folder.applications.prefix(AppTilePresentationFactory.folderMaximumVisibleChildren)
                .compactMap { iconCache.cgImage(for: $0, pointSize: miniaturePointSize, scale: scale) }
            presentation = .folder(
                AppTilePresentationFactory.make(
                    FolderTileRenderInput(
                        folderID: folder.id, title: folder.title, cellFrame: frames.cell, iconFrame: frames.icon,
                        labelFrame: frames.label, scale: scale, selected: absoluteIndex == selectedIndex,
                        childIcons: childIcons, layoutDirection: userInterfaceLayoutDirection
                    )
                )
            )
        }

        let entry = LaunchpadPageEntry(
            item: item, absoluteIndex: absoluteIndex, frames: frames, presentation: presentation
        )
        configurePageEntry(entry)
        return entry
    }

    private func configurePageEntry(_ entry: LaunchpadPageEntry) {
        let button = entry.button
        button.frame = entry.frames.icon
        button.target = self
        if button is AppTileButton {
            button.action = #selector(applicationButtonPressed(_:))
        } else {
            button.action = #selector(folderButtonPressed(_:))
        }

        button.onHoverChanged = { [weak self, weak iconLayer = entry.iconLayer] isHovering in
            self?.animateHover(on: iconLayer, isHovering: isHovering)
        }
        button.onPointerDown = { [weak self, weak entry] event in self?.tilePointerDown(entry: entry, event: event) }
        button.onPointerDragged = { [weak self] update in self?.tilePointerDragged(update) }
        button.onPointerUp = { [weak self] release in self?.tilePointerUp(release) }
        button.onPointerCancelled = { [weak self] in self?.tilePointerCancelled() }
    }

    func animatePressed(on iconLayer: CALayer?, isPressed: Bool) {
        guard let iconLayer else {
            return
        }

        let targetOpacity: Float = isPressed ? 0.78 : 1.0

        let currentOpacity = iconLayer.presentation()?.opacity ?? iconLayer.opacity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.opacity = targetOpacity
        CATransaction.commit()

        let animation = CABasicAnimation(keyPath: "opacity")

        animation.fromValue = currentOpacity
        animation.toValue = targetOpacity

        animation.duration = isPressed ? 0.07 : 0.10

        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)

        iconLayer.add(animation, forKey: "iconPressedOpacity")
    }

    func animateHover(on iconLayer: CALayer?, isHovering: Bool) {
        guard let iconLayer else {
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.14)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        iconLayer.setAffineTransform(isHovering ? .init(scaleX: 1.045, y: 1.045) : .identity)
        CATransaction.commit()
    }

    func visibleIconFrame(for entry: LaunchpadPageEntry) -> CGRect {
        let visibleCenter = entry.tileLayer.presentation()?.position ?? entry.tileLayer.position
        return entry.frames.icon.offsetBy(
            dx: visibleCenter.x - entry.frames.cell.midX, dy: visibleCenter.y - entry.frames.cell.midY
        )
    }
}

extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}
