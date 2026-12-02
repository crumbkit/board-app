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
  /// The ids of the effects whose files could not be read, in order.
  public private(set) var missedEffects: [String] = []

  public init() {}

  public mutating func add(_ id: String, _ item: Item) { items[id] = item }

  public mutating func miss(_ what: String) { gaps.append(what) }

  /// The file of the effect `id` could not be read, so the read cannot say
  /// whether it is still pending.
  public mutating func miss(effect id: String) {
    missedEffects.append(id)
    gaps.append("effects/pending/\(id).json")
  }

  /// The id a file's name claims: `<id>` in `effects/pending/<id>.json`.
  public static func effectID(file: String) -> String {
    var name = Substring(file)
    if name.hasPrefix("effects/pending/") { name = name.dropFirst("effects/pending/".count) }
    if name.hasSuffix(".json") { name = name.dropLast(".json".count) }
    return String(name)
  }

  /// The effect file `file` could not be read, so its effect is missed under
  /// the id its name claims.
  public mutating func miss(effectFile file: String) { miss(effect: Self.effectID(file: file)) }

  /// Checks a committed effect file against `id`, the id its bytes hash to,
  /// or nil when they could not be parsed. True when the file is named by
  /// that id, so the read may list it. Otherwise the file is missed under the
  /// id its name claims, so an answer to that id is held, never deleted as
  /// one whose effect is no longer pending.
  public mutating func check(effectFile file: String, id: String?) -> Bool {
    if let id, file == "effects/pending/\(id).json" { return true }
    miss(effectFile: file)
    return false
  }

  /// The read's items, with each missed effect's item carried from `last`,
  /// the items of the last read that worked. A missed effect `last` lacks is
  /// held: the relay keeps its Request record and its answer this pass.
  public func merged(with last: [String: Item]?) -> PendingRead<Item> {
    var items = self.items
    var held: Set<String> = []
    for id in missedEffects where items[id] == nil {
      if let item = last?[id] { items[id] = item } else { held.insert(id) }
    }
    return PendingRead(items: items, held: held)
  }

  /// The items when nothing was missed, or else `Incomplete`.
  public var result: Result<[String: Item], any Error> {
    gaps.isEmpty ? .success(items) : .failure(Incomplete(gaps: gaps))
  }
}

/// The pending requests one pass works with: the items to share and deliver
/// answers for, and the missed effects to hold.
public struct PendingRead<Item: Sendable>: Sendable {
  public let items: [String: Item]
  /// Effects the read missed that no earlier read had. Their Request
  /// records stay, and their answers are neither delivered nor deleted.
  public let held: Set<String>

  public init(items: [String: Item], held: Set<String> = []) {
    self.items = items
    self.held = held
  }

  /// Whether the zone keeps the Request record named `id`: its effect is
  /// pending or held. `share` deletes every other Request record.
  public func keeps(_ id: String) -> Bool { items[id] != nil || held.contains(id) }

  public func standing(of id: String) -> AnswerDelivery.Standing {
    if items[id] != nil { return .pending }
    return held.contains(id) ? .held : .notPending
  }
}
