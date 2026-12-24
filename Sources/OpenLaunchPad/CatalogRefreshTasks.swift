import Foundation

/// Coalesces scans deferred during an interaction independently of the next
/// missing-app deadline. Neither waiting task retains the view.
@MainActor final class CatalogRefreshTasks {
    private var deferred: Task<Void, Never>?
    private var review: Task<Void, Never>?

    deinit {
        deferred?.cancel()
        review?.cancel()
    }

    func refreshWhenReady(
        isBlocked: @escaping @MainActor () -> Bool,
        refresh: @escaping @MainActor () async -> Void
    ) {
        guard deferred == nil else {
            return
        }
        deferred = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else {
                    return
                }
            } while isBlocked()
            self?.deferred = nil
            await refresh()
        }
    }

    func scheduleReview(after delay: TimeInterval?, refresh: @escaping @MainActor () async -> Void) {
        cancelReview()
        guard let delay else {
            return
        }
        review = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay + 1))
            guard !Task.isCancelled else {
                return
            }
            self?.review = nil
            await refresh()
        }
    }

    func cancelReview() {
        review?.cancel()
        review = nil
    }
}
