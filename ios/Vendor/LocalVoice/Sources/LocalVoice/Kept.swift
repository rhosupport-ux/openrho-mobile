import Foundation

/// One loaded thing for as long as anyone holds it: loading a voice takes seconds, so a reading or a talk takes it
/// when it opens and gives it back when it closes.
public final class Kept<T: AnyObject> {
    private let load: () throws -> T
    private let lock = NSLock()
    private var value: T?
    private var holders = 0

    public init(_ load: @escaping () throws -> T) {
        self.load = load
    }

    /// Loads on the first call, so not on the main thread.
    public func open() throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let loaded = try value ?? load()
        value = loaded
        holders += 1
        return loaded
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if holders == 0 { return }
        holders -= 1
        if holders == 0 { value = nil }
    }
}
