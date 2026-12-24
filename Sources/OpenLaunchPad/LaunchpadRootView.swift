import AppCore
import AppKit
import DisplayCore
import LayoutCore
import QuartzCore

@MainActor private final class LaunchpadCanvasView: NSView {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }
}

@MainActor final class LaunchpadRootView: NSView, NSTextFieldDelegate {
    let solver = LayoutConstraintSolver()
    let catalog = LaunchpadRootView.makeCatalog()
    let layoutStore = LauncherLayoutStore(fileURL: LaunchpadRuntimePaths.layoutFileURL)
    let iconCache = AppIconCache()
    let wallpaperView = NSView()
    private let canvasView = LaunchpadCanvasView()
    let rootLayer = CALayer()
    let fixedBackgroundLayer = CALayer()
    let fixedOverlayLayer = CALayer()
    let pageIndicatorLayer = CATextLayer()
    let dragOverlayLayer = CALayer()
    var pageContentLayer = CALayer()
    let pageTransitionAnimator = PageTransitionAnimator()
    let searchField = LaunchpadSearchField(frame: .zero)
    var displayContext: DisplayContext
    private lazy var applicationDirectoryMonitor = ApplicationDirectoryMonitor { [weak self] in
        Task { @MainActor [weak self] in await self?.refreshApplicationsFromDisk() }
    }

    var applications: [ApplicationRecord] = []
    var layoutDocument = LauncherLayoutDocument()
    var pageSurfaces: [Int: LaunchpadPageSurface] = [:]
    var activeSurface: LaunchpadPageSurface?
    var renderedConfiguration: PageSurfaceConfiguration?
    var contentRevision = 0
    var currentPage = 0
    var selectedIndex = -1
    var currentMetrics: GridMetrics?
    var pendingPageDirection = 0
    var pageScrollGesture = PageScrollGesture()
    var pageSwipeInputGate = PageSwipeInputGate()
    var interactivePageSwipe: InteractivePageSwipe?
    var interactivePageGeneration = 0

    // OPENLAUNCHPAD_VISIBLE_ALL_HQ_ICON_PREWARM_V4
    // One presentation-wide task fills the transient cache with full-size
    // icons after the first frame. It survives page transitions so opening a
    // folder later is a cache hit instead of a new decode burst.
    let iconPrewarmTasks = IconPrewarmTasks()

    let catalogRefreshTasks = CatalogRefreshTasks()

    var pagingDisplayLink: CADisplayLink?

    var isPageTransitionActive: Bool {
        pageTransitionAnimator.isAnimating || interactivePageSwipe != nil || folderPaging.animator.isAnimating
            || folderPaging.swipe != nil
    }

    let dragInteraction = DragInteractionCoordinator()
    let dragVisuals = DragVisualCoordinator()
    var pendingPress: PendingTilePress?
    var dragSession: LaunchpadDragSession?
    let dragCommit = DragCommitCoordinator<LaunchpadDragCommitContext>()
    let folderReorderCommit = DragCommitCoordinator<FolderItemDragSession>()
    var isCommittingLayout = false
    var isFinishingDragVisuals = false
    var isResettingLayout = false

    let folderPresentation = FolderPresentation()
    let folderPaging = FolderPagingController()

    var openFolderID: UUID?

    var folderHiddenApplicationID: ApplicationIdentity?

    // OPENLAUNCHPAD_FOLDER_INTERACTION_V1
    // Folder title editing is an AppKit control layered above the Core Animation
    // folder chrome. Folder-child dragging owns its gesture until the child
    // actually crosses the panel boundary, then hands the same mouse gesture to
    // the existing root drag/reflow state machine.
    var isCommittingFolderTitle = false
    var pendingFolderPress: PendingFolderTilePress?
    var folderItemDragSession: FolderItemDragSession?

    var suppressesResignActiveDismissal: Bool {
        dragInteraction.suppressesDismissal(
            hasFolderDrag: folderItemDragSession != nil, hasFolderCommit: openFolderID != nil && isCommittingLayout
        )
    }

    var onUpdateCheckRequested: (() -> Void)?

    private var hasLoadedApplications = false
    var isLoadingApplications = true

    // High-resolution icon/page/wallpaper resources exist only while the
    // launcher is being presented. The agent keeps model/layout state warm
    // while hidden, but does not retain Retina render trees or decoded icons.
    var presentationResourcesActive = false

    override var acceptsFirstResponder: Bool {
        true
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    // Both window levels display this exact, already-composited desktop image.
    // Independent visual-effect backdrops cannot agree at their shared edge.
    private(set) var desktopBackdropImage: NSImage?
    private(set) var desktopImage: NSImage?

    /// The window transition scales the complete foreground around the display
    /// center. Counter-scaling this full-screen wallpaper keeps the desktop
    /// spatially fixed while icons and controls converge or disperse.
    var presentationBackgroundLayer: CALayer? {
        wallpaperView.layer
    }

    func resetForNewPresentation() {
        searchField.resetForPresentation()
        window?.makeFirstResponder(self)
        searchDidChange()
    }

    func prepareForPresentation(displayContext: DisplayContext) {
        // Rehydrate at the display's real backing scale only when the launcher
        // is about to become visible. This preserves full Retina quality while
        // keeping the background agent independent of 1x/2x display cost.
        presentationResourcesActive = true

        if self.displayContext != displayContext {
            update(displayContext: displayContext)
        } else {
            updateWallpaper()
        }

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    init(frame frameRect: NSRect, displayContext: DisplayContext) {
        self.displayContext = displayContext
        super.init(frame: frameRect)
        wantsLayer = true
        configureCanvas()
        setAccessibilityRole(.group)
        setAccessibilityLabel("OpenLaunchPad")
        searchField.onTextChanged = { [weak self] in self?.searchDidChange() }
        searchField.onCancel = { [weak self] in self?.requestClose() }
        searchField.onCheckForUpdatesRequested = { [weak self] in self?.requestUpdateCheck() }
        searchField.onResetRequested = { [weak self] in self?.confirmResetLaunchpad() }
        addSubview(searchField)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        if window == nil {
            pagingDisplayLink?.invalidate()
            pagingDisplayLink = nil
        } else if pagingDisplayLink == nil {
            configurePagingDisplayLink()
        }

        guard window != nil, !hasLoadedApplications else {
            return
        }
        hasLoadedApplications = true
        window?.makeFirstResponder(self)
        applicationDirectoryMonitor.start()

        Task { [weak self] in
            guard let self else {
                return
            }
            await refreshApplicationsFromDisk()
            isLoadingApplications = false
            selectedIndex = -1
            resetPageTransition()
            invalidatePageSurfaceCache()
            needsLayout = true

            // The hidden agent warms page-one standalone icons plus only the
            // nine tiny preview children of each first-page folder. No render
            // tree or later-page icon is retained.
            scheduleIdleFirstPageIconWarm()
        }
    }

    override func layout() {
        super.layout()
        guard presentationResourcesActive else {
            return
        }
        render()
    }

    func update(displayContext: DisplayContext) {
        // A display move can change backingScaleFactor. Restart the session-wide
        // HQ warm so every cached icon is guaranteed to satisfy the new screen.
        iconPrewarmTasks.cancelPresentation()
        cancelDragInteraction(animated: false)
        closeFolder(animated: false)
        resetPageTransition()
        pageScrollGesture = PageScrollGesture()
        self.displayContext = displayContext
        frame = CGRect(origin: .zero, size: displayContext.frame.size)
        updateWallpaper()
        invalidatePageSurfaceCache()
        needsLayout = true
    }

    override func mouseDown(with event: NSEvent) {
        handleMouseDown(event)
    }

    override func keyDown(with event: NSEvent) {
        handleKeyDown(event)
    }

    override func scrollWheel(with event: NSEvent) {
        handleScrollWheel(event)
    }
}

extension LaunchpadRootView {
    private func configureCanvas() {
        // Host the provider's cached material pixels directly. NSImageView
        // draws the same image into an additional full-screen backing store.
        // Set the layer BEFORE wantsLayer to opt into AppKit layer hosting.
        wallpaperView.layer = CALayer()
        wallpaperView.wantsLayer = true
        wallpaperView.layerContentsRedrawPolicy = .never
        wallpaperView.layer?.contentsGravity = .resize
        wallpaperView.layer?.masksToBounds = true
        wallpaperView.setAccessibilityHidden(true)
        addSubview(wallpaperView)

        // Do not decode/render wallpaper pixels while the process is only an
        // idle agent. prepareForPresentation() hydrates them just before show.

        canvasView.wantsLayer = true
        canvasView.layer = rootLayer
        addSubview(canvasView)

        rootLayer.masksToBounds = true
        rootLayer.addSublayer(fixedBackgroundLayer)
        rootLayer.addSublayer(pageContentLayer)
        rootLayer.addSublayer(fixedOverlayLayer)

        pageIndicatorLayer.alignmentMode = .center
        pageIndicatorLayer.fontSize = 15.5
        pageIndicatorLayer.foregroundColor = NSColor.white.withAlphaComponent(0.86).cgColor
        fixedOverlayLayer.addSublayer(pageIndicatorLayer)
        fixedOverlayLayer.addSublayer(folderPresentation.folderOverlayLayer)
        fixedOverlayLayer.addSublayer(dragOverlayLayer)
        folderPresentation.folderOverlayLayer.isHidden = true
    }

    func releaseDesktopImages() {
        desktopImage = nil
        desktopBackdropImage = nil
    }

    private func updateWallpaper() {
        let images = DesktopWallpaperProvider.images(for: displayContext.displayID)
        desktopImage = images?.desktop
        desktopBackdropImage = images?.frosted
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wallpaperView.layer?.contents = images?.frosted.cgImage(forProposedRect: nil, context: nil, hints: nil)
        wallpaperView.layer?.contentsScale = displayContext.backingScaleFactor
        wallpaperView.layer?.backgroundColor = DesktopWallpaperProvider.fallbackColor.cgColor
        CATransaction.commit()
    }

    func updateCanvasGeometry(scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wallpaperView.frame = bounds
        if let wallpaperLayer = wallpaperView.layer {
            // Relayout can occur during an opening/closing reversal. Assigning
            // frame while the inverse scale is active changes the layer bounds
            // and breaks the shared wallpaper coordinates at the menu seam.
            wallpaperLayer.bounds = wallpaperView.bounds
            wallpaperLayer.position = CGPoint(
                x: wallpaperView.frame.minX + wallpaperView.frame.width * wallpaperLayer.anchorPoint.x,
                y: wallpaperView.frame.minY + wallpaperView.frame.height * wallpaperLayer.anchorPoint.y
            )
            wallpaperLayer.contentsScale = displayContext.backingScaleFactor
        }
        canvasView.frame = bounds
        rootLayer.frame = bounds
        rootLayer.contentsScale = scale
        fixedBackgroundLayer.frame = bounds
        fixedOverlayLayer.frame = bounds
        folderPresentation.folderOverlayLayer.frame = bounds
        dragOverlayLayer.frame = bounds
        pageIndicatorLayer.contentsScale = scale
        CATransaction.commit()
    }
}

private enum LaunchpadRuntimePaths {
    static var layoutFileURL: URL {
        guard let overridePath = ProcessInfo.processInfo.environment["OPENLAUNCHPAD_LAYOUT_PATH"], !overridePath.isEmpty
        else {
            return LauncherLayoutStore.defaultFileURL
        }
        return URL(fileURLWithPath: overridePath)
    }
}
