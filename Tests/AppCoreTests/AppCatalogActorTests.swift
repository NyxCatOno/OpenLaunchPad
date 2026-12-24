@testable import AppCore
import Foundation
import XCTest

final class AppCatalogActorTests: XCTestCase {
    func testHiddenFilesAndLinksDoNotSkipVisibleSiblingDirectories() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)

        // Directory enumeration order varies. Mix several hidden entries with
        // visible subfolders so a hidden file can precede a folder.
        var expected: Set<String> = []
        for index in 0 ..< 12 {
            let hiddenFile = root.appendingPathComponent(".Hidden-\(index)")
            try Data().write(to: hiddenFile)
            try files.createSymbolicLink(
                at: root.appendingPathComponent(".Link-\(index)"), withDestinationURL: hiddenFile
            )
            let name = "Visible\(index).app"
            let bundle = root.appendingPathComponent("Suite\(index)/\(name)/Contents")
            try files.createDirectory(at: bundle, withIntermediateDirectories: true)
            expected.insert(name)
        }

        let outcome = try StandardApplicationDiscoverySource(roots: [root]).discoverApplicationsWithCompleteness()

        XCTAssertEqual(outcome.completeness, .complete)
        XCTAssertEqual(outcome.applications.map(\.bundleURL.lastPathComponent).sorted(), expected.sorted())
    }

    func testDiscoveryIncludesHiddenApplicationLinkToVisibleBundle() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let root = temporary.appendingPathComponent("Applications")
        let target = temporary.appendingPathComponent("System/Safari.app")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let contents = target.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let metadata = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.apple.Safari", "CFBundleName": "Safari"],
            format: .xml, options: 0
        )
        try metadata.write(to: contents.appendingPathComponent("Info.plist"))
        let link = root.appendingPathComponent(".Safari.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".Hidden.app"), withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".Hidden/Nested.app"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent(".Broken.app"),
            withDestinationURL: temporary.appendingPathComponent("Missing.app")
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent(".HiddenTarget.app"),
            withDestinationURL: root.appendingPathComponent(".Hidden.app")
        )

        let applications = try StandardApplicationDiscoverySource(roots: [root]).discoverApplications()

        XCTAssertEqual(applications.map(\.bundleURL.path), [target.resolvingSymlinksInPath().path])
        XCTAssertEqual(applications.first?.displayName, "Safari")
        XCTAssertEqual(applications.first?.id, ApplicationIdentity(
            bundleIdentifier: "com.apple.Safari", bundleURL: link
        ))
    }

    func testRefreshDeduplicatesAndSortsApplications() async {
        let alpha = makeApplication(name: "Alpha", path: "/Applications/Alpha.app")
        let beta = makeApplication(name: "Beta", path: "/Applications/Beta.app")
        let duplicateBeta = makeApplication(name: "Beta", path: "/Users/test/Applications/Beta.app")
        let catalog = AppCatalogActor(sources: [StubSource(applications: [beta, alpha, duplicateBeta])])

        let applications = await catalog.refresh()

        XCTAssertEqual(applications, [alpha, beta])
    }

    func testRefreshExcludesConfiguredBundleIdentifiers() async {
        let launcher = makeApplication(
            name: "OpenLaunchPad",
            path: "/Applications/OpenLaunchPad.app",
            bundleIdentifier: "org.openlaunchpad.OpenLaunchPad"
        )
        let agent = makeApplication(
            name: "OpenLaunchPadAgent",
            path: "/Applications/OpenLaunchPadAgent.app",
            bundleIdentifier: "org.openlaunchpad.OpenLaunchPadAgent"
        )
        let catalog = AppCatalogActor(
            sources: [StubSource(applications: [launcher, agent])],
            // Bundle identifiers are matched case-insensitively.
            excludedBundleIdentifiers: ["ORG.OPENLAUNCHPAD.OPENLAUNCHPADAGENT"]
        )

        let applications = await catalog.refresh()
        let searchResults = await catalog.applications(matching: "OpenLaunchPad")

        XCTAssertEqual(applications, [launcher])
        XCTAssertEqual(searchResults, [launcher])
    }

    func testRefreshUsesStableIdentityAcrossMovesAndRenames() async {
        let original = makeApplication(
            name: "Original Name",
            path: "/Applications/Original.app",
            bundleIdentifier: "org.example.shared"
        )
        let movedAndRenamed = makeApplication(
            name: "New Name",
            path: "/Users/test/Applications/New.app",
            bundleIdentifier: "ORG.EXAMPLE.SHARED"
        )
        let catalog = AppCatalogActor(sources: [StubSource(applications: [original, movedAndRenamed])])

        let applications = await catalog.refresh()

        XCTAssertEqual(applications, [original])
    }

    func testSearchUsesStrictCaseInsensitiveLongestCommonSubstring() async {
        let applicationTools = makeApplication(
            name: "Application tools",
            path: "/Applications/Application tools.app",
            bundleIdentifier: "org.example.applicationtools"
        )
        let catalog = AppCatalogActor(sources: [
            StubSource(applications: [applicationTools]),
        ])
        await catalog.refresh()

        // Complete contiguous substrings: accepted.
        let appMatches = await catalog.applications(matching: "app")
        let licaMatches = await catalog.applications(matching: "LICA")
        let boundaryMatches = await catalog.applications(matching: "tion t")
        let toolMatches = await catalog.applications(matching: "tool")

        XCTAssertEqual(appMatches, [applicationTools])
        XCTAssertEqual(licaMatches, [applicationTools])
        XCTAssertEqual(boundaryMatches, [applicationTools])
        XCTAssertEqual(toolMatches, [applicationTools])

        // Non-contiguous / token-skipping / typo-like queries: rejected.
        let joinedTokenMatches = await catalog.applications(matching: "apptools")
        let skippedMiddleMatches = await catalog.applications(matching: "app to")
        let typoLikeMatches = await catalog.applications(matching: "licaion")

        XCTAssertTrue(joinedTokenMatches.isEmpty)
        XCTAssertTrue(skippedMiddleMatches.isEmpty)
        XCTAssertTrue(typoLikeMatches.isEmpty)
    }

    func testSearchDoesNotMatchHiddenBundleIdentifier() async {
        let canvas = makeApplication(
            name: "Canvas",
            path: "/Applications/Canvas.app",
            bundleIdentifier: "org.example.drawing"
        )
        let catalog = AppCatalogActor(sources: [
            StubSource(applications: [canvas]),
        ])
        await catalog.refresh()

        let matches = await catalog.applications(matching: "drawing")
        XCTAssertTrue(matches.isEmpty)
    }

    func testSearchRanksExactThenPrefixThenInteriorSubstring() async {
        let exact = makeApplication(
            name: "Safari",
            path: "/Applications/Safari.app"
        )
        let prefix = makeApplication(
            name: "Safari Preview",
            path: "/Applications/Safari Preview.app"
        )
        let interior = makeApplication(
            name: "My Safari Tool",
            path: "/Applications/My Safari Tool.app"
        )
        let catalog = AppCatalogActor(sources: [
            StubSource(applications: [interior, prefix, exact]),
        ])
        await catalog.refresh()

        let matches = await catalog.applications(matching: "SAFARI")
        XCTAssertEqual(matches, [exact, prefix, interior])
    }

    func testRefreshOutcomeIsPartialWhenAnySourceThrowsAndKeepsSuccessfulResults() async {
        let alpha = makeApplication(name: "Alpha", path: "/Applications/Alpha.app")
        let beta = makeApplication(name: "Beta", path: "/Applications/Beta.app")
        let catalog = AppCatalogActor(sources: [
            StubSource(applications: [beta]),
            ThrowingSource(),
            StubSource(applications: [alpha]),
        ])

        let outcome = await catalog.refreshOutcome()

        XCTAssertEqual(outcome.applications, [alpha, beta])
        XCTAssertEqual(outcome.completeness, .partial)
    }

    func testRefreshOutcomePropagatesPartialSourceWithoutDroppingItsApplications() async {
        let alpha = makeApplication(name: "Alpha", path: "/Applications/Alpha.app")
        let catalog = AppCatalogActor(sources: [
            StubOutcomeSource(applications: [alpha], completeness: .partial),
        ])

        let outcome = await catalog.refreshOutcome()

        XCTAssertEqual(outcome.applications, [alpha])
        XCTAssertEqual(outcome.completeness, .partial)
    }

    func testStandardDiscoveryTreatsMissingOptionalRootAsComplete() throws {
        let systemRoot = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let optionalUserRoot = URL(
            fileURLWithPath: "/Users/test/Applications",
            isDirectory: true
        )
        let alphaURL = systemRoot.appendingPathComponent("Alpha.app", isDirectory: true)
        let source = StandardApplicationDiscoverySource(
            roots: [systemRoot, optionalUserRoot],
            optionalRoots: [optionalUserRoot],
            directoryScanner: StubDirectoryScanner(outcomes: [
                systemRoot: .complete([alphaURL]),
                optionalUserRoot: .missing,
            ])
        )

        let outcome = try source.discoverApplicationsWithCompleteness()

        XCTAssertEqual(outcome.applications.map(\.displayName), ["Alpha"])
        XCTAssertEqual(outcome.completeness, .complete)
    }

    func testStandardDiscoveryMarksMissingRequiredRootAsPartial() throws {
        let systemRoot = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let source = StandardApplicationDiscoverySource(
            roots: [systemRoot],
            directoryScanner: StubDirectoryScanner(outcomes: [systemRoot: .missing])
        )

        let outcome = try source.discoverApplicationsWithCompleteness()

        XCTAssertTrue(outcome.applications.isEmpty)
        XCTAssertEqual(outcome.completeness, .partial)
    }

    func testStandardDiscoveryMarksExistingRootScanFailureAsPartial() throws {
        let systemRoot = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let alphaURL = systemRoot.appendingPathComponent("Alpha.app", isDirectory: true)
        let source = StandardApplicationDiscoverySource(
            roots: [systemRoot],
            directoryScanner: StubDirectoryScanner(outcomes: [
                systemRoot: .partial([alphaURL]),
            ])
        )

        let outcome = try source.discoverApplicationsWithCompleteness()

        XCTAssertEqual(outcome.applications.map(\.displayName), ["Alpha"])
        XCTAssertEqual(outcome.completeness, .partial)
    }

    private func makeApplication(
        name: String,
        path: String,
        bundleIdentifier: String? = nil
    ) -> ApplicationRecord {
        ApplicationRecord(
            displayName: name,
            bundleIdentifier: bundleIdentifier ?? "org.example.\(name.lowercased())",
            bundleURL: URL(fileURLWithPath: path)
        )
    }
}

private struct StubSource: AppDiscoverySource {
    let applications: [ApplicationRecord]

    func discoverApplications() throws -> [ApplicationRecord] {
        applications
    }
}

private struct StubOutcomeSource: AppDiscoverySource {
    let applications: [ApplicationRecord]
    let completeness: LauncherCatalogCompleteness

    func discoverApplications() throws -> [ApplicationRecord] {
        applications
    }

    func discoverApplicationsWithCompleteness() throws -> AppDiscoveryOutcome {
        AppDiscoveryOutcome(applications: applications, completeness: completeness)
    }
}

private struct ThrowingSource: AppDiscoverySource {
    func discoverApplications() throws -> [ApplicationRecord] {
        throw StubDiscoveryError.failed
    }
}

private enum StubDiscoveryError: Error {
    case failed
}

private struct StubDirectoryScanner: ApplicationRootScanning {
    let outcomes: [URL: ApplicationRootScanOutcome]

    func scanApplicationURLs(
        in root: URL,
        resourceKeys _: [URLResourceKey]
    ) -> ApplicationRootScanOutcome {
        outcomes[root] ?? .missing
    }
}
