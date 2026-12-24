import Foundation

public protocol LauncherLayoutMigration: Sendable {
    var sourceVersion: Int { get }
    var destinationVersion: Int { get }

    func migrate(_ data: Data) throws -> Data
}

public enum LauncherLayoutCodingError: Error, Equatable, Sendable {
    case unsupportedSchemaVersion(Int)
    case missingMigration(fromVersion: Int)
    case invalidMigrationStep(sourceVersion: Int, expectedVersion: Int, actualVersion: Int)
}

public struct LauncherLayoutCodec: Sendable {
    private struct Header: Decodable {
        let schemaVersion: Int
    }

    struct DecodedDocument: Sendable {
        let document: LauncherLayoutDocument
        let wasMigrated: Bool
    }

    private let migrationsBySourceVersion: [Int: any LauncherLayoutMigration]

    public init(migrations: [any LauncherLayoutMigration] = []) {
        var indexedMigrations: [Int: any LauncherLayoutMigration] = [1: PageLayoutMigration()]
        for migration in migrations where indexedMigrations[migration.sourceVersion] == nil {
            indexedMigrations[migration.sourceVersion] = migration
        }
        migrationsBySourceVersion = indexedMigrations
    }

    public func decode(_ data: Data) throws -> LauncherLayoutDocument {
        try decodeDocument(data).document
    }

    public func encode(_ document: LauncherLayoutDocument) throws -> Data {
        try LauncherLayoutValidator.validate(document)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(document)
    }

    func decodeDocument(_ originalData: Data) throws -> DecodedDocument {
        let decoder = JSONDecoder()
        var data = originalData
        var version = try decoder.decode(Header.self, from: data).schemaVersion
        let currentVersion = LauncherLayoutDocument.currentSchemaVersion

        guard version <= currentVersion else {
            throw LauncherLayoutCodingError.unsupportedSchemaVersion(version)
        }

        var wasMigrated = false
        while version < currentVersion {
            guard let migration = migrationsBySourceVersion[version] else {
                throw LauncherLayoutCodingError.missingMigration(fromVersion: version)
            }
            let expectedVersion = version + 1
            guard migration.destinationVersion == expectedVersion else {
                throw LauncherLayoutCodingError.invalidMigrationStep(
                    sourceVersion: version,
                    expectedVersion: expectedVersion,
                    actualVersion: migration.destinationVersion
                )
            }

            data = try migration.migrate(data)
            let migratedVersion = try decoder.decode(Header.self, from: data).schemaVersion
            guard migratedVersion == expectedVersion else {
                throw LauncherLayoutCodingError.invalidMigrationStep(
                    sourceVersion: version,
                    expectedVersion: expectedVersion,
                    actualVersion: migratedVersion
                )
            }
            version = migratedVersion
            wasMigrated = true
        }

        let document = try decoder.decode(LauncherLayoutDocument.self, from: data)
        try LauncherLayoutValidator.validate(document)
        return DecodedDocument(document: document, wasMigrated: wasMigrated)
    }
}

public enum LauncherLayoutTransactionDisposition: Sendable {
    case commit
    case rollback
}

public enum LauncherLayoutStoreError: Error, Equatable, Sendable {
    case revisionConflict(expected: UInt64, actual: UInt64)
    case revisionOverflow
    case incompleteCatalogForReset
}

public actor LauncherLayoutStore {
    public nonisolated let fileURL: URL

    private let fileIO: any LauncherLayoutFileIO
    private let codec: LauncherLayoutCodec
    private var cachedDocument: LauncherLayoutDocument?
    private var recovery: LauncherLayoutRecovery

    /// Long enough for an updater or a manual reinstall to finish.
    public static let defaultMissingApplicationGrace: TimeInterval = 600

    public init(
        fileURL: URL = LauncherLayoutStore.defaultFileURL,
        fileIO: any LauncherLayoutFileIO = AtomicLauncherLayoutFileIO(),
        codec: LauncherLayoutCodec = LauncherLayoutCodec(),
        missingApplicationGrace: TimeInterval = LauncherLayoutStore.defaultMissingApplicationGrace
    ) {
        self.fileURL = fileURL
        self.fileIO = fileIO
        self.codec = codec
        recovery = LauncherLayoutRecovery(grace: missingApplicationGrace)
    }

    public nonisolated static var defaultFileURL: URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        do {
            return try resolveDefaultFileURL(applicationSupport: applicationSupport)
        } catch {
            // Keep the existing layout usable if copying to the new directory fails.
            return legacyFileURLs(applicationSupport: applicationSupport).first {
                FileManager.default.fileExists(atPath: $0.path)
            } ?? currentFileURL(applicationSupport: applicationSupport)
        }
    }

    nonisolated static func resolveDefaultFileURL(applicationSupport: URL) throws -> URL {
        let currentURL = currentFileURL(applicationSupport: applicationSupport)
        guard !FileManager.default.fileExists(atPath: currentURL.path) else {
            return currentURL
        }
        if let legacyURL = legacyFileURLs(applicationSupport: applicationSupport).first(where: {
            FileManager.default.fileExists(atPath: $0.path)
        }) {
            try FileManager.default.createDirectory(
                at: currentURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            do {
                try FileManager.default.copyItem(at: legacyURL, to: currentURL)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // Another reader already copied the layout. Never overwrite it.
            }
        }
        return currentURL
    }

    // The subdirectory avoids colliding with the original OpenLaunchpad layout
    // on case-insensitive volumes. Legacy files remain untouched.
    private nonisolated static func currentFileURL(applicationSupport: URL) -> URL {
        applicationSupport.appendingPathComponent("OpenLaunchPad", isDirectory: true)
            .appendingPathComponent("Layout", isDirectory: true)
            .appendingPathComponent("LauncherLayout.json", isDirectory: false)
    }

    private nonisolated static func legacyFileURLs(applicationSupport: URL) -> [URL] {
        ["OpenLaunch", "LaunchPane", "OpenLaunchpad"].map {
            applicationSupport.appendingPathComponent($0, isDirectory: true)
                .appendingPathComponent("LauncherLayout.json", isDirectory: false)
        }
    }

    public func load() throws -> LauncherLayoutDocument {
        if let cachedDocument {
            return cachedDocument
        }

        guard let data = try fileIO.readData(at: fileURL) else {
            let document = LauncherLayoutDocument()
            cachedDocument = document
            return document
        }

        let decoded = try codec.decodeDocument(data)
        if decoded.wasMigrated {
            try fileIO.preservePreMigrationData(data, at: fileURL)
            try fileIO.writeDataAtomically(codec.encode(decoded.document), to: fileURL)
        }
        cachedDocument = decoded.document
        return decoded.document
    }

    @discardableResult
    public func reload() throws -> LauncherLayoutDocument {
        cachedDocument = nil
        return try load()
    }

    public func transact(
        expectedRevision: UInt64,
        _ mutation: @Sendable (inout LauncherLayoutDocument) throws -> LauncherLayoutTransactionDisposition
    ) throws -> LauncherLayoutDocument {
        let currentDocument = try load()
        guard currentDocument.revision == expectedRevision else {
            throw LauncherLayoutStoreError.revisionConflict(
                expected: expectedRevision,
                actual: currentDocument.revision
            )
        }

        var candidate = currentDocument
        let disposition = try mutation(&candidate)
        guard disposition == .commit, candidate.pages != currentDocument.pages else {
            return currentDocument
        }

        return try commit(candidate, replacing: currentDocument)
    }

    public func commit(_ draft: LauncherLayoutDraft) throws -> LauncherLayoutDocument {
        let currentDocument = try load()
        guard currentDocument.revision == draft.snapshot.revision else {
            throw LauncherLayoutStoreError.revisionConflict(
                expected: draft.snapshot.revision,
                actual: currentDocument.revision
            )
        }
        guard draft.state == .active, draft.hasChanges else {
            return currentDocument
        }
        return try commit(draft.document, replacing: currentDocument)
    }

    /// Applies a catalog scan to the saved layout. `now` is the system uptime,
    /// which does not advance while the Mac sleeps and no update can progress.
    public func reconcileAndCommit(
        applications: [ApplicationRecord],
        completeness: LauncherCatalogCompleteness = .complete,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) throws -> LauncherLayoutReconciliationResult {
        let currentDocument = try load()

        // An empty revision-zero document represents a missing persisted layout.
        // Seed the native Utilities folder once; every later reconciliation keeps
        // the user's saved pages, folders, and ordering authoritative.
        if currentDocument.revision == 0, currentDocument.items.isEmpty {
            if completeness == .partial {
                // Show the partial catalog for this launch, but do not persist
                // it as the default. A later complete scan can then create the
                // complete Utilities folder.
                return LauncherLayoutReconciler.reconcile(
                    currentDocument,
                    with: applications,
                    completeness: completeness
                )
            }
            let initialDocument = LauncherDefaultLayoutBuilder.makeDocument(
                applications: applications,
                revision: currentDocument.revision
            )
            let report = LauncherLayoutReconciliationReport(
                addedApplications: applications.map(\.id)
            )
            guard initialDocument.pages != currentDocument.pages else {
                return LauncherLayoutReconciliationResult(
                    document: currentDocument,
                    report: report
                )
            }
            let committedDocument = try commit(initialDocument, replacing: currentDocument)
            return LauncherLayoutReconciliationResult(
                document: committedDocument,
                report: report
            )
        }

        // Stage the ledgers alongside the document. A failed save must leave
        // both the layout and the retry information at the same revision.
        var pending = recovery
        let result = pending.reconcile(currentDocument, with: applications, completeness: completeness, now: now)
        let saved = try commitIfChanged(result.document, replacing: currentDocument)
        recovery = pending
        return LauncherLayoutReconciliationResult(
            document: saved, report: result.report, reviewDelay: result.reviewDelay
        )
    }

    /// Replaces every customized page/folder with the canonical default layout.
    /// The caller must provide a complete discovery result: resetting from a
    /// partial catalog could permanently discard applications that are only
    /// temporarily unavailable.
    public func reset(
        applications: [ApplicationRecord],
        completeness: LauncherCatalogCompleteness
    ) throws -> LauncherLayoutDocument {
        guard completeness == .complete else {
            throw LauncherLayoutStoreError.incompleteCatalogForReset
        }
        let currentDocument = try load()
        let candidate = LauncherDefaultLayoutBuilder.makeDocument(
            applications: applications,
            revision: currentDocument.revision
        )
        let saved = try commitIfChanged(candidate, replacing: currentDocument)
        // A confirmed reset also discards recovery history when no write was needed.
        recovery = LauncherLayoutRecovery(grace: recovery.grace)
        return saved
    }

    private func commitIfChanged(
        _ candidate: LauncherLayoutDocument,
        replacing currentDocument: LauncherLayoutDocument
    ) throws -> LauncherLayoutDocument {
        guard candidate.pages != currentDocument.pages else {
            return currentDocument
        }
        return try commit(candidate, replacing: currentDocument)
    }

    private func commit(
        _ candidate: LauncherLayoutDocument,
        replacing currentDocument: LauncherLayoutDocument
    ) throws -> LauncherLayoutDocument {
        let (nextRevision, overflow) = currentDocument.revision.addingReportingOverflow(1)
        guard !overflow else {
            throw LauncherLayoutStoreError.revisionOverflow
        }

        var committedDocument = candidate
        committedDocument.setRevision(nextRevision)
        try LauncherLayoutValidator.validate(committedDocument)
        let data = try codec.encode(committedDocument)
        try fileIO.writeDataAtomically(data, to: fileURL)
        cachedDocument = committedDocument
        return committedDocument
    }
}

/// The former flat order is retained as one logical page; actual display
/// capacity is applied later by normalizedForPageCapacity, never guessed here.
private struct PageLayoutMigration: LauncherLayoutMigration {
    let sourceVersion = 1
    let destinationVersion = 2

    func migrate(_ data: Data) throws -> Data {
        let document = try JSONDecoder().decode(LauncherLayoutDocument.self, from: data)
        return try JSONEncoder().encode(document)
    }
}
