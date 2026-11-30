// A round: the answers and decisions an agent asks the owner to sign as one
// `changes.round` effect. Board builds each item's line; the phone shows each
// line whole, exactly as signed, and checks nothing in it, because Board
// rebuilds every item from the current records before a gate counts it.
import SSHSig

/// The items of a `changes.round` effect, in the order Board listed them.
public struct Round: Equatable, Sendable {
  /// One answer or decision, as the effect's record holds it.
  public struct Item: Equatable, Sendable {
    /// `plans/answer/v1`, `plans/answer/v2` or `plans/decision/v1`.
    public let type: String?
    /// The root of the board that holds the record.
    public let board: String?
    /// The record's path in that board.
    public let path: String?
    /// The SHA-256 of the record's canonical JSON.
    public let digest: String?
    /// For an answer, the SHA-256 of the question it names.
    public let question: String?
    /// What the owner reads, such as `chose [a]: Yes / words: ... / by: ...`.
    public let line: String
    /// The card's label, such as "Answer 1 of 2".
    public let kind: String

    /// One run of the line: a label such as `words:` or the text after it.
    public struct Part: Equatable, Sendable {
      public let text: String
      public let isLabel: Bool
    }

    /// The line cut into its labels and the text between them. Joined, the
    /// parts are the line exactly, so bolding a label never changes what the
    /// owner reads. A label counts only at the start of the line or after
    /// ` / `, so prose that happens to hold `by:` elsewhere stays plain.
    public var parts: [Part] {
      var parts: [Part] = []
      var text = ""
      var rest = Substring(line)
      var atStart = true
      while !rest.isEmpty {
        if atStart, let label = Self.label(at: rest) {
          if !text.isEmpty { parts.append(Part(text: text, isLabel: false)) }
          text = ""
          parts.append(Part(text: String(label), isLabel: true))
          rest = rest.dropFirst(label.count)
          atStart = false
        } else if rest.hasPrefix(" / ") {
          text += " / "
          rest = rest.dropFirst(3)
          atStart = true
        } else {
          text.append(rest.removeFirst())
          atStart = false
        }
      }
      if !text.isEmpty { parts.append(Part(text: text, isLabel: false)) }
      return parts
    }

    /// The labels Board's line format uses, from crumbkit/board's
    /// docs/architecture/writes/rounds/README.md. `chose` carries the option's
    /// id in brackets.
    private static let labels = [
      "approves", "clears", "refs", "words", "blocks", "by", "asked", "decides", "urls", "text",
    ]

    private static func label(at text: Substring) -> Substring? {
      if text.hasPrefix("chose ["), let close = text.firstIndex(of: "]") {
        let after = text.index(after: close)
        if after < text.endIndex, text[after] == ":" { return text[...after] }
        return nil
      }
      for name in labels where text.hasPrefix(name + ":") {
        return text.prefix(name.count + 1)
      }
      return nil
    }
  }

  public let items: [Item]

  /// Whether the effect asks for a round: plugin `changes`, op `changes.round`.
  public static func isRound(_ effect: Effect) -> Bool {
    effect.plugin == "changes" && effect.op == "changes.round"
  }

  /// The round the effect shows, or nil when it is not a round or its record
  /// is not `{"round": [...]}` with at least one item and a string `line` in
  /// each. A record with any other field is refused too, since the screen
  /// would not show it.
  public init?(_ effect: Effect) {
    guard Self.isRound(effect), case .object(let members)? = effect.record, members.count == 1,
      members[0].key == "round", case .array(let values) = members[0].value, !values.isEmpty
    else { return nil }
    var items: [Item] = []
    for (index, value) in values.enumerated() {
      guard case .object = value, let line = value["line"]?.string else { return nil }
      let type = value["type"]?.string
      items.append(
        Item(
          type: type, board: value["board"]?.string, path: value["path"]?.string,
          digest: value["digest"]?.string, question: value["question"]?.string, line: line,
          kind: "\(Self.noun(type).capitalizedFirst) \(index + 1) of \(values.count)"))
    }
    self.items = items
  }

  private static func noun(_ type: String?) -> String {
    if type?.hasPrefix("plans/answer/") == true { return "answer" }
    if type == "plans/decision/v1" { return "decision" }
    return "item"
  }

  /// What the round counts, such as "2 answers", "1 decision" or
  /// "2 answers and decisions".
  public var counted: String {
    let nouns = Set(items.map { Self.noun($0.type) })
    let plural = items.count != 1
    let noun =
      switch nouns {
      case ["answer"]: plural ? "answers" : "answer"
      case ["decision"]: plural ? "decisions" : "decision"
      case ["answer", "decision"]: "answers and decisions"
      default: plural ? "items" : "item"
      }
    return "\(items.count) \(noun)"
  }

  /// The note above the cards, which says whose records these are and why
  /// signing them matters.
  public var intro: String {
    let nouns = Set(items.map { Self.noun($0.type) })
    let one = items.count == 1
    let what =
      switch nouns {
      case ["answer"]: one ? "an answer you gave" : "answers you gave"
      case ["decision"]: one ? "a decision you made" : "decisions you made"
      case ["answer", "decision"]: "answers you gave and decisions you made"
      default: one ? "a record you wrote" : "records you wrote"
      }
    return one
      ? "This is \(what). Signing tells Board it is yours, so its owner checks count it."
      : "These are \(what). Signing tells Board they are yours, so its owner checks count them."
  }

  /// The sign button's title for the device's biometry: "Sign with Touch ID"
  /// on a Touch ID device such as the iPhone Duo, "Sign with Face ID" on a
  /// Face ID iPhone, and "Sign" on a device with none.
  public static func signTitle(_ biometry: Biometry?) -> String {
    biometry.map { "Sign with \($0.name)" } ?? "Sign"
  }
}

extension String {
  var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
