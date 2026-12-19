import Foundation

/// A value shared between Core Audio's threads and ours.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func get() -> Value { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: Value) { lock.lock(); value = v; lock.unlock() }
    func update(_ f: (inout Value) -> Void) { lock.lock(); f(&value); lock.unlock() }
}

/// Seconds since boot, for timing that sleep and clock changes don't disturb.
func uptime() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
