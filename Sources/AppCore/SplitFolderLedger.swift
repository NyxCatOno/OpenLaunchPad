import Foundation

/// Folders taken apart because only one of their applications is available.
///
/// The remaining application takes the folder's place at once, and the missing
/// ones leave the layout, so they take no slot. If one returns within `grace`,
/// the folder is put back where the remaining application is, with its
/// identifier, title, and order. The memory is not saved: after a restart, a
/// returning application is added at the end like a new one.
struct SplitFolderLedger: Sendable {
    private struct Entry: Sendable {
        var folder: LauncherFolder
        let remaining: ApplicationIdentity
    }

    private var folders: [UUID: Entry] = [:]

    /// Discard expired members before this scan can report them as new apps.
    mutating func pendingMembers(reserved: Set<ApplicationIdentity>) -> Set<ApplicationIdentity> {
        var pending: Set<ApplicationIdentity> = []
        for (id, var entry) in folders {
            let remaining = entry.remaining
            entry.folder.applications.removeAll { $0.identity != remaining && !reserved.contains($0.identity) }
            guard entry.folder.applications.count > 1 else {
                folders[id] = nil
                continue
            }
            folders[id] = entry
            for member in entry.folder.applications where member.identity != remaining {
                pending.insert(member.identity)
            }
        }
        return pending
    }

    mutating func apply(
        to pages: [[LauncherLayoutItem]],
        available: Set<ApplicationIdentity>,
        reserved: Set<ApplicationIdentity>
    ) -> [[LauncherLayoutItem]] {
        var pages = pages
        for (id, entry) in folders.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let topLevel = Set(Self.topLevelApplications(in: pages))
            let occupied = pages.joined().compactMap { item -> LauncherFolder? in
                guard case let .folder(folder) = item else {
                    return nil
                }
                return folder
            }
            guard topLevel.contains(entry.remaining), !occupied.contains(where: { $0.id == id }) else {
                folders[id] = nil
                continue
            }
            var restored = entry.folder
            let present = Set(restored.applications.map(\.identity)).intersection(topLevel).intersection(available)
            guard present.count >= 2 else {
                continue
            }
            // A partial scan can append a temporarily visible member at the
            // root. Reclaim it unless the user placed it inside another folder.
            let nested = Set(occupied.flatMap(\.applications).map(\.identity))
            let members = present.union(reserved.subtracting(nested))
            restored.applications.removeAll { !members.contains($0.identity) }
            pages = Self.restore(restored, at: entry.remaining, in: pages)
            folders[id] = nil
        }
        return split(pages, available: available)
    }

    private mutating func split(
        _ pages: [[LauncherLayoutItem]],
        available: Set<ApplicationIdentity>
    ) -> [[LauncherLayoutItem]] {
        pages.map { page in
            page.map { item in
                guard case let .folder(folder) = item,
                      let remaining = Self.onlyAvailable(in: folder, available: available)
                else {
                    return item
                }
                folders[folder.id] = Entry(folder: folder, remaining: remaining.identity)
                return .application(remaining)
            }
        }
    }

    private static func onlyAvailable(
        in folder: LauncherFolder,
        available: Set<ApplicationIdentity>
    ) -> LauncherApplicationReference? {
        let references = folder.applications.filter { available.contains($0.identity) }
        return references.count == 1 ? references[0] : nil
    }

    private static func topLevelApplications(in pages: [[LauncherLayoutItem]]) -> [ApplicationIdentity] {
        pages.flatMap(\.self).compactMap { item in
            guard case let .application(reference) = item else {
                return nil
            }
            return reference.identity
        }
    }

    private static func restore(
        _ folder: LauncherFolder,
        at remaining: ApplicationIdentity,
        in pages: [[LauncherLayoutItem]]
    ) -> [[LauncherLayoutItem]] {
        let members = Set(folder.applications.map(\.identity))
        return pages.map { page in
            page.compactMap { candidate in
                guard case let .application(reference) = candidate, members.contains(reference.identity) else {
                    return candidate
                }
                return reference.identity == remaining ? .folder(folder) : nil
            }
        }
    }
}
