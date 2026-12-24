import AppCore
import AppKit
import LayoutCore
import QuartzCore

extension LaunchpadRootView {
    var layoutPreferences: UserLayoutPreferences {
        UserLayoutPreferences(isRightToLeft: userInterfaceLayoutDirection == .rightToLeft)
    }

    func pageProjection(metrics: GridMetrics, document: LauncherLayoutDocument? = nil)
        -> ResolvedLaunchpadPages {
        ResolvedLaunchpadItemFactory.makePages(
            document: document ?? layoutDocument, applications: applications, query: searchField.stringValue,
            pageCapacity: metrics.itemsPerPage
        )
    }

    func render() {
        guard !isPageTransitionActive, dragSession == nil, !isCommittingLayout, !isFinishingDragVisuals,
              !isResettingLayout
        else {
            return
        }

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1

        updateCanvasGeometry(scale: scale)

        let items = resolvedItems
        let metrics = solver.solve(display: displayContext, requested: layoutPreferences, itemCount: items.count)
        currentMetrics = metrics
        positionSearchField(in: metrics.searchReservedFrame)

        let configuration = PageSurfaceConfiguration(
            bounds: bounds, scale: scale, contentRevision: contentRevision, metrics: metrics
        )
        if configuration != renderedConfiguration {
            rebuildPageSurfaces(items: items, metrics: metrics, scale: scale, configuration: configuration)
        }

        let pageCount = pageProjection(metrics: metrics).pageCount
        currentPage = min(currentPage, max(0, pageCount - 1))
        let direction = pendingPageDirection
        pendingPageDirection = 0

        activatePageSurface(at: currentPage, direction: direction, scale: scale)
        updatePageIndicator(pageCount: pageCount, metrics: metrics, scale: scale)
        updateSelectionAppearance()

        if !isPageTransitionActive {
            stageAdjacentPageSurfaces(scale: scale)
            scheduleIconPrewarming(metrics: metrics, scale: scale)
            scheduleSessionHighQualityIconWarm(metrics: metrics, scale: scale)
        }
    }

    func rebuildPageSurfaces(
        items: [ResolvedLaunchpadItem], metrics: GridMetrics, scale: CGFloat, configuration: PageSurfaceConfiguration
    ) {
        cancelIconPrewarming()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        var retired = Set<ObjectIdentifier>()

        if let activeSurface {
            retired.insert(ObjectIdentifier(activeSurface))
            detachButtons(from: activeSurface)
            activeSurface.layer.removeAllAnimations()
            activeSurface.layer.opacity = 0
            activeSurface.layer.isHidden = true
            activeSurface.layer.removeFromSuperlayer()
        }

        for surface in pageSurfaces.values {
            guard retired.insert(ObjectIdentifier(surface)).inserted else {
                continue
            }
            detachButtons(from: surface)
            surface.layer.removeAllAnimations()
            surface.layer.opacity = 0
            surface.layer.isHidden = true
            surface.layer.removeFromSuperlayer()
        }

        CATransaction.commit()

        pageSurfaces.removeAll(keepingCapacity: true)
        activeSurface = nil

        let pageCount = pageProjection(metrics: metrics).pageCount
        for pageIndex in 0 ..< pageCount {
            pageSurfaces[pageIndex] = makePageSurface(
                pageIndex: pageIndex, items: items, metrics: metrics, scale: scale
            )
        }
        renderedConfiguration = configuration
    }

    private func activatePageSurface(at pageIndex: Int, direction: Int, scale: CGFloat) {
        guard let incomingSurface = pageSurfaces[pageIndex] else {
            return
        }
        let outgoingSurface = activeSurface

        if outgoingSurface === incomingSurface {
            attachButtons(to: incomingSurface, hidden: false)
            return
        }

        if let outgoingSurface {
            attachButtons(to: outgoingSurface, hidden: true)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        incomingSurface.layer.frame = bounds
        incomingSurface.layer.contentsScale = scale
        incomingSurface.layer.opacity = openFolderID == nil ? 1 : 0.10
        incomingSurface.layer.isHidden = false
        if incomingSurface.layer.superlayer == nil {
            rootLayer.insertSublayer(incomingSurface.layer, below: fixedOverlayLayer)
        }
        CATransaction.commit()

        pageContentLayer = incomingSurface.layer
        activeSurface = incomingSurface

        let transition = outgoingSurface.flatMap { _ in
            LaunchpadVisualStyle.pageTransition(direction: direction, displayWidth: bounds.width)
        }

        guard let outgoingSurface, let transition else {
            attachButtons(to: incomingSurface, hidden: false)
            setPageHitTargetsEnabled(true)
            return
        }

        beginPageTransition(
            from: outgoingSurface.layer, to: incomingSurface.layer, direction: direction, style: transition
        )
    }

    // OPENLAUNCHPAD_ULTRA_SMOOTH_PAGING_V1
    //
    // Keep currentPage and the immediate neighbours already attached one viewport
    // off-screen. A trackpad gesture then starts by changing only two CALayer
    // positions; it does not construct a page tree or churn the NSView hierarchy.
    func stageAdjacentPageSurfaces(scale: CGFloat) {
        // OPENLAUNCHPAD_PAGING_LONG_SESSION_PERF_V1
        //
        // Paging visuals and pointer hit-targets have different lifetimes:
        //
        // - CALayers: keep current +/- 1 staged for instant interactive paging.
        // - NSButtons/NSTrackingAreas: keep ONLY the current page attached.
        //
        // Previously every visited adjacent page's hidden buttons stayed in the
        // NSView hierarchy. Because each tile owns an NSTrackingArea, repeated
        // paging steadily increased AppKit hit-testing / tracking bookkeeping.
        guard interactivePageSwipe == nil, !pageTransitionAnimator.isAnimating else {
            return
        }

        let restingPosition = CGPoint(x: bounds.midX, y: bounds.midY)
        let width = max(1, bounds.width)

        // First update compositor topology only. Do not mix NSView hierarchy
        // mutation into the Core Animation transaction.
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (pageIndex, surface) in pageSurfaces {
            let pageDistance = pageIndex - currentPage

            if abs(pageDistance) <= 1 {
                surface.layer.removeAllAnimations()
                surface.layer.frame = bounds
                surface.layer.contentsScale = scale
                surface.layer.position = CGPoint(
                    x: restingPosition.x + CGFloat(pageDistance) * width, y: restingPosition.y
                )
                surface.layer.opacity = 1
                surface.layer.isHidden = false

                if surface.layer.superlayer == nil {
                    rootLayer.insertSublayer(surface.layer, below: fixedOverlayLayer)
                }
            } else {
                surface.layer.removeAllAnimations()
                surface.layer.removeFromSuperlayer()
            }
        }

        CATransaction.commit()

        // AppKit input topology is deliberately much smaller than the visual
        // topology. Incoming pages do not need buttons while they are sliding;
        // their icon/label CALayers are sufficient for rendering.
        for (pageIndex, surface) in pageSurfaces {
            if pageIndex == currentPage {
                attachButtons(to: surface, hidden: false)
            } else {
                detachButtons(from: surface)
            }
        }

        logStagedPageDiagnostics()
    }

    func attachButtons(to surface: LaunchpadPageSurface, hidden: Bool) {
        for entry in surface.entries {
            let button = entry.button
            if button.superview == nil {
                addSubview(button, positioned: .below, relativeTo: searchField)
            }
            button.frame = entry.frames.icon
            button.isEnabled = !hidden
            button.isHidden = hidden || openFolderID != nil
        }
    }

    func detachButtons(from surface: LaunchpadPageSurface) {
        for entry in surface.entries {
            entry.button.removeFromSuperview()
        }
    }

    func updatePageIndicator(pageCount: Int, metrics: GridMetrics, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pageIndicatorLayer.frame = metrics.pageIndicatorReservedFrame
        pageIndicatorLayer.string = (0 ..< pageCount).map { $0 == currentPage ? "●" : "○" }.joined(separator: "  ")
        pageIndicatorLayer.contentsScale = scale
        CATransaction.commit()
    }

    func addStatusText(_ text: String, to layer: CALayer, scale: CGFloat) {
        let statusLayer = CATextLayer()
        statusLayer.frame = CGRect(x: 0, y: bounds.midY - 12, width: bounds.width, height: 24)
        statusLayer.string = text
        statusLayer.alignmentMode = .center
        statusLayer.fontSize = 16
        statusLayer.foregroundColor = NSColor.white.withAlphaComponent(0.72).cgColor
        statusLayer.contentsScale = scale
        layer.addSublayer(statusLayer)
    }

    private func positionSearchField(in reservedFrame: CGRect) {
        let size = LaunchpadVisualStyle.searchFieldSize(forDisplayWidth: bounds.width)
        searchField.frame = CGRect(
            x: bounds.midX - size.width / 2, y: reservedFrame.midY - size.height / 2, width: size.width,
            height: size.height
        )
    }

    func invalidatePageSurfaceCache() {
        cancelIconPrewarming()
        contentRevision &+= 1
        renderedConfiguration = nil
        // Keep ownership until rebuildPageSurfaces retires every attached tree.
        // Clearing this cache here would abandon the staged adjacent pages in
        // rootLayer, accumulating stale layers after search or layout changes.
    }

    private func logStagedPageDiagnostics() {
        #if DEBUG
            if ProcessInfo.processInfo.environment["OPENLAUNCHPAD_PAGING_DIAGNOSTICS"] == "1" {
                let attachedTileButtons = pageSurfaces.values.reduce(into: 0) { total, surface in
                    total += surface.entries.reduce(into: 0) { pageTotal, entry in
                        if entry.button.superview != nil {
                            pageTotal += 1
                        }
                    }
                }

                let stagedPageLayers = pageSurfaces.values.reduce(into: 0) { total, surface in
                    if surface.layer.superlayer != nil {
                        total += 1
                    }
                }

                // Count from the actual compositor tree as well as the cache. A
                // dropped cache entry must not hide an attached, retired page tree.
                let trackedPageLayers = Set(pageSurfaces.values.map { ObjectIdentifier($0.layer) })
                let orphanPageTrees = (rootLayer.sublayers ?? []).filter {
                    $0 !== fixedBackgroundLayer && $0 !== fixedOverlayLayer
                        && !trackedPageLayers.contains(ObjectIdentifier($0)) && !($0.sublayers?.isEmpty ?? true)
                }.count

                print(
                    "[PagingPerf] current=\(currentPage) " + "buttons=\(attachedTileButtons) "
                        + "stagedLayers=\(stagedPageLayers) " + "orphanPageTrees=\(orphanPageTrees) "
                        + "pages=\(pageSurfaces.count)"
                )
            }
        #endif
    }
}
