import Foundation

/// Runs a `nonisolated deinit`'s main-actor cleanup in place.
///
/// `isolated deinit` runs through `swift_task_deinitOnExecutor`, which aborts
/// before iOS 26.4 when the last release happens inside a task-local scope,
/// such as a store's dependency scope (swiftlang/swift#88036; see
/// `ConnectionMonitor`). The owners using this are only released on the main
/// thread; a release anywhere else skips the cleanup instead of trapping.
nonisolated func cleanUpOnMain(_ cleanup: @MainActor () -> Void) {
  guard Thread.isMainThread else { return }
  MainActor.assumeIsolated(cleanup)
}
