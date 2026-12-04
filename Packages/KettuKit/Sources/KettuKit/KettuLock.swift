import os

/// Lock-protected value wrapper compatible with iOS 16.0+ and Swift 6 strict concurrency.
public struct KettuMutex<Value>: @unchecked Sendable {
  private let lock: OSAllocatedUnfairLock<Value>

  public init(_ initialValue: Value) {
    self.lock = OSAllocatedUnfairLock(uncheckedState: initialValue)
  }

  @discardableResult
  public func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
    try lock.withLockUnchecked(body)
  }

  public func withLockIfAvailable<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result? {
    try lock.withLockIfAvailableUnchecked(body)
  }
}

/// Lock-backed integer counter compatible with iOS 16.0+ and Swift 6 strict concurrency.
public struct KettuAtomicInt: Sendable {
  private let lock: OSAllocatedUnfairLock<Int>

  public init(_ initialValue: Int) {
    self.lock = OSAllocatedUnfairLock(initialState: initialValue)
  }

  public func load() -> Int {
    lock.withLock { $0 }
  }

  public func store(_ value: Int) {
    lock.withLock { $0 = value }
  }

  @discardableResult
  public func add(_ delta: Int) -> (oldValue: Int, newValue: Int) {
    lock.withLock { state in
      let old = state
      let next = old + delta
      state = next
      return (old, next)
    }
  }

  @discardableResult
  public func wrappingAdd(_ delta: Int) -> (oldValue: Int, newValue: Int) {
    lock.withLock { state in
      let old = state
      let next = old &+ delta
      state = next
      return (old, next)
    }
  }
}
