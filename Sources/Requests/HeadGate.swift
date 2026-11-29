// Whether the relay reads the personal board again. Every commit moves the
// board's HEAD, so a HEAD equal to the last read's means the board holds
// what that read saw, and its value can be reused without running Board.
public struct HeadGate<Value: Sendable>: Sendable {
  /// The HEAD of the last read that worked, or nil before one has.
  public private(set) var head: String?
  /// What that read gave, or nil before one has worked.
  public private(set) var value: Value?

  public init() {}

  /// Whether the board must be read at `head`: true unless the last read
  /// that worked was at the same HEAD.
  public func needsRead(at head: String) -> Bool { self.head != head }

  /// Keeps a read's value and HEAD when it worked. A failed read keeps the
  /// HEAD and value from before, so the next pass at the new HEAD reads again.
  public mutating func finish(at head: String, _ result: Result<Value, any Error>) {
    guard case .success(let value) = result else { return }
    self.head = head
    self.value = value
  }
}
