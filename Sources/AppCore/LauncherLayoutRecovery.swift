import Foundation

/// Transient recovery state for one saved layout. Only complete scans can
/// establish that an app is missing or consume a remembered folder.
struct LauncherLayoutRecovery: Sendable {
    let grace: TimeInterval
    private var missing: MissingApplicationLedger
    private var folders = SplitFolderLedger()

    init(grace: TimeInterval) {
        self.grace = grace
        missing = MissingApplicationLedger(grace: grace)
    }

    mutating func reconcile(
        _ document: LauncherLayoutDocument,
        with applications: [ApplicationRecord],
        completeness: LauncherCatalogCompleteness,
        now: TimeInterval
    ) -> LauncherLayoutReconciliationResult {
        let scan = LauncherLayoutReconciler.reconcile(document, with: applications, completeness: completeness)
        guard completeness == .complete else {
            return LauncherLayoutReconciliationResult(
                document: scan.document, report: scan.report, reviewDelay: missing.timeUntilReview(at: now)
            )
        }

        let available = Set(applications.map(\.id))
        // Split folders no longer have references in the document. Carry their
        // missing members through scans without restarting individual deadlines.
        let pending = folders.pendingMembers(reserved: missing.reserved(at: now))
        let absent = Set(scan.report.removedApplications).union(pending.subtracting(available))
        missing.record(missing: absent, at: now)
        let reserved = missing.reserved(at: now)
        let result = reserved.isEmpty ? scan : LauncherLayoutReconciler.reconcile(
            document, with: applications, completeness: completeness, reserving: reserved
        )
        var shown = result.document
        shown.pages = folders.apply(to: shown.pages, available: available, reserved: reserved)
        return LauncherLayoutReconciliationResult(
            document: shown, report: result.report, reviewDelay: missing.timeUntilReview(at: now)
        )
    }
}
