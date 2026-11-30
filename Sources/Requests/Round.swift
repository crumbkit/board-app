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
    /// For an answer, the path of the question it names, in the board that
    /// holds the answer. A round Board wrote before it named the path has
    /// none.
    public let questionPath: String?
    /// What the owner reads, such as `chose [a]: Yes / words: ... / by: ...`.
    public let line: String
    /// The card's label, such as "Answer 1 of 2".
    public let kind: String

    /// Every other field of the item, such as `chosen` on an answer or
    /// `bound` on a decision, in the record's order. They are signed with the
    /// rest, so Details lists them. A field of the seven above that is not a
    /// string is listed here too, so nothing in the item goes unshown.
    public let others: [Field]

    /// One field of an item: its key and its value as the statement shows
    /// it, a string's text or else its JSON, with hidden characters escaped.
    public struct Field: Equatable, Sendable {
      public let key: String
      public let value: String
    }

    /// The rows Details shows, each value ready to draw: the board, the
    /// record's path, its digest and the question, escaped by `shown`, then
    /// every other field as `Round.displayed` gives it, which is already
    /// escaped and keeps a long value's line breaks. The question's row is
    /// "Question" with its path when the item names one; the digest is
    /// signed too, so it then follows the other fields under its key,
    /// `question`. An item with no path shows "Question digest" instead. A
    /// named field the item lacks has no row.
    public var details: [Field] {
      let digestLast = questionPath != nil
      let named: [(String, String?)] = [
        ("Board", board), ("Path", path), ("Digest", digest),
        digestLast ? ("Question", questionPath) : ("Question digest", question),
      ]
      let last: [(String, String?)] = digestLast ? [("question", question)] : []
      func rows(_ fields: [(String, String?)]) -> [Field] {
        fields.compactMap { name, value in value.map { Field(key: name, value: shown($0)) } }
      }
      return rows(named) + others + rows(last)
    }

    /// One run of the line: a label such as `words:` or the text after it.
    public struct Part: Equatable, Sendable {
      public let text: String
      public let isLabel: Bool
    }

    /// The line as the signed statement shows it: control and format
    /// characters, such as a right-to-left override or a zero-width space,
    /// escaped by `shown`. The screen draws this, never the raw line, so it
    /// cannot show reordered or hidden text.
    public var shownLine: String { shown(line) }

    /// The shown line cut into the label that starts it and the rest. Joined,
    /// the parts are `shownLine` exactly, so bolding never changes what the
    /// owner reads. Board writes the labels after each ` / ` too, but an agent
    /// writes the text between them, which may itself hold ` / by: `. The
    /// phone cannot tell a label Board wrote from one an agent typed, so it
    /// bolds only the first label and leaves the rest of the line plain.
    public var parts: [Part] {
      let text = Substring(shownLine)
      guard let label = Self.label(at: text) else {
        return [Part(text: String(text), isLabel: false)]
      }
      let rest = text.dropFirst(label.count)
      return [Part(text: String(label), isLabel: true)]
        + (rest.isEmpty ? [] : [Part(text: String(rest), isLabel: false)])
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
      guard case .object(let fields) = value, let line = value["line"]?.string else { return nil }
      let type = value["type"]?.string
      let named = ["type", "board", "path", "digest", "question", "question_path", "line"]
      let others = fields.filter { !(named.contains($0.key) && $0.value.string != nil) }
        .map { Item.Field(key: shown($0.key), value: Self.displayed($0.value)) }
      items.append(
        Item(
          type: type, board: value["board"]?.string, path: value["path"]?.string,
          digest: value["digest"]?.string, question: value["question"]?.string,
          questionPath: value["question_path"]?.string, line: line,
          kind: "\(Self.noun(type).capitalizedFirst) \(index + 1) of \(values.count)",
          others: others))
    }
    self.items = items
  }

  /// A value as the statement shows it: a string's text, or else its JSON
  /// pretty-printed, each line escaped by `shown`.
  static func displayed(_ value: JSONValue) -> String {
    if let text = value.string { return shown(text) }
    return value.pretty.split(separator: "\n", omittingEmptySubsequences: false)
      .map { shown(String($0)) }.joined(separator: "\n")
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
    buttonTitle("Sign", biometry)
  }

  /// A signing button's title, `verb` with the device's biometry, such as
  /// "Approve with Touch ID", or `verb` alone on a device with none.
  public static func buttonTitle(_ verb: String, _ biometry: Biometry?) -> String {
    biometry.map { "\(verb) with \($0.name)" } ?? verb
  }
}

extension String {
  var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
