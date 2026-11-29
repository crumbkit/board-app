// Whether the relay reads the personal board again. Every commit moves the
// board's HEAD, so a HEAD equal to the last read's means no commit has landed
// since, and that read's value is reused without running Board. Board itself
// reads the board's working tree, not HEAD, so a file written there without a
// commit, such as a question or a reply put in by hand, reaches the relay
// only with the next commit. Board's own writes commit, so they move HEAD.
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

/// The items one read of the board gave, by id, and what it could not read.
/// A read with a gap, such as an effect whose `git show` failed or a request
/// whose thread neither Board call gave, still has its items to show, but its
/// `result` is a failure, so a `HeadGate` does not keep it.
public struct BoardRead<Item: Sendable>: Sendable {
  /// The read missed the items `gaps` names.
  public struct Incomplete: Error, Equatable {
    public let gaps: [String]

    public init(gaps: [String]) { self.gaps = gaps }
  }

  public private(set) var items: [String: Item] = [:]
  /// What could not be read, in words, in the order it was missed.
  public private(set) var gaps: [String] = []

  public init() {}

  public mutating func add(_ id: String, _ item: Item) { items[id] = item }

  public mutating func miss(_ what: String) { gaps.append(what) }

  /// The items when nothing was missed, or else `Incomplete`.
  public var result: Result<[String: Item], any Error> {
    gaps.isEmpty ? .success(items) : .failure(Incomplete(gaps: gaps))
  }
}
