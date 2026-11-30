// A pending effect as the inbox and the request screen show it: the words
// Board builds from the record, since plugins supply no sentences of their own.
import Foundation
import SSHSig

/// One pending effect, with what the Mac read about it from the board.
public struct Request: Identifiable, Sendable {
  public let effect: Effect
  /// The board's git remote, such as `owner/board`.
  public let boardName: String
  /// When the pending effect was committed.
  public let asked: Date
  /// The bytes of the blob a put replaces, when the Mac could read them.
  public let priorContent: Data?
  /// The blob at the effect's path now, or nil when no file is there.
  public let current: String?
  /// The file at a plain action's path now, which the action would use. It is
  /// not part of what the owner signs.
  public let currentContent: Data?

  public init(
    effect: Effect, boardName: String, asked: Date, priorContent: Data?, current: String?,
    currentContent: Data? = nil
  ) {
    self.effect = effect
    self.boardName = boardName
    self.asked = asked
    self.priorContent = priorContent
    self.current = current
    self.currentContent = currentContent
  }

  public var id: String { effect.id }
  /// The plugin's name as the screens show it, escaped by `shown` as the
  /// statement shows it. Every word the screens take from the effect is
  /// escaped the same way, so nothing from the effect is drawn raw.
  public var plugin: String { shown(effect.plugin) }

  /// What the plugin asks to do.
  public enum Kind: Equatable, Sendable {
    /// A put that replaces the file at `prior`.
    case change
    /// A put where no file was.
    case add
    case remove
    /// A plugin's own op, named without the plugin, such as `post`.
    case action(String)
  }

  public var kind: Kind {
    switch effect.op {
    case "put": effect.prior == nil ? .add : .change
    case "rm": .remove
    default: .action(shown(String(effect.op.split(separator: ".", maxSplits: 1).last ?? "")))
    }
  }

  /// The kind of thing at the path, from its `$type`: `tasks/task/v2` is a
  /// task. A file with no type is a file.
  public var noun: String {
    let type = record?["$type"]?.string ?? frontMatter["$type"]
    let parts = type?.split(separator: "/") ?? []
    return parts.count == 3 ? shown(String(parts[1])) : "file"
  }

  /// The thing's name: its title, or else its file name in words. A round
  /// is named by what it counts, such as "Sign 2 answers". An action names
  /// the title of the record it shows, or else the last two segments of its
  /// path, such as `fix-sync report`.
  public var name: String {
    if isRound { return "Sign " + (round?.counted ?? "a round") }
    let segments = effect.path.split(separator: "/").map { shown(String($0)) }
    if case .action = kind {
      return shownTitle ?? segments.suffix(2).joined(separator: " ")
    }
    if let title = record?["title"]?.string ?? frontMatter["title"] { return title }
    let stem = ((segments.last ?? "") as NSString).deletingPathExtension
    let words = stem.replacingOccurrences(of: "-", with: " ").replacingOccurrences(
      of: "_", with: " ")
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  /// The request screen's title, such as "Change a Task", "Post a Review"
  /// or "Sign 2 Answers".
  public var heading: String {
    if isRound { return titled("Sign " + (round?.counted ?? "a round")) }
    return switch kind {
    case .change: "Change \(article(noun)) \(capitalized(noun))"
    case .add: "Add \(article(noun)) \(capitalized(noun))"
    case .remove: "Remove \(article(noun)) \(capitalized(noun))"
    case .action(let verb):
      "\(capitalized(verb)) \(article(shownNoun ?? singular)) \(capitalized(shownNoun ?? singular))"
    }
  }

  /// The inbox row's sentence, such as "tasks wants to change this task" or
  /// "changes asks you to sign 2 answers".
  public var sentence: String {
    if isRound { return "\(plugin) asks you to sign \(round?.counted ?? "a round")" }
    return switch kind {
    case .change: "\(plugin) wants to change this \(noun)"
    case .add: "\(plugin) wants to add this \(noun)"
    case .remove: "\(plugin) wants to remove this \(noun)"
    case .action(let verb):
      shownNoun.map { "\(plugin) asks you to \(verb) this \($0)" } ?? "\(plugin) asks to \(verb) it"
    }
  }

  /// Whether the request asks for a round: plugin `changes`, op
  /// `changes.round`.
  public var isRound: Bool { Round.isRound(effect) }

  /// The round the request asks the owner to sign, or nil when it is not a
  /// round or the phone cannot read its lines.
  public var round: Round? { Round(effect) }

  /// Whether the screen may offer to sign: false for a round whose lines the
  /// phone cannot read, so the owner never signs what the screen did not show.
  public var isSignable: Bool { !isRound || round != nil }

  /// What an action's shown record is, from its `$type`, or `plan` for the
  /// record `changes.approve` shows. Nil for an action that shows no record,
  /// or a record whose kind the phone does not know.
  var shownNoun: String? {
    guard case .action = kind, effect.record != nil else { return nil }
    if noun != "file" { return noun }
    return effect.plugin == "changes" && effect.op == "changes.approve" ? "plan" : nil
  }

  /// The title of an action's shown record: its `title`, or the
  /// `plan_title` of the record `changes.approve` shows.
  var shownTitle: String? {
    (effect.record?["title"]?.string ?? effect.record?["plan_title"]?.string).map(shown)
  }

  /// The fields of the record an action shows, each with its value, or nil
  /// when it shows no record.
  public var shownFields: [FieldRow]? {
    guard case .action = kind, let record = effect.record else { return nil }
    return FieldDiff.compare(.object([]), record).changed.filter { !$0.key.isEmpty }
  }

  /// The JSON of the record an action shows, pretty-printed with each line
  /// escaped as the statement shows it, when the record has no fields to
  /// list: a string, number, array or `{}`. Nil for a record with fields,
  /// which `shownFields` lists, and for an action that shows no record.
  public var shownJSON: String? {
    guard let rows = shownFields, rows.isEmpty, let record = effect.record else { return nil }
    return shownLines(record.pretty)
  }

  /// The text an action shows, each line escaped as the statement shows it.
  public var shownText: String? {
    guard case .action = kind, let text = effect.text else { return nil }
    return shownLines(text)
  }

  /// Whether the request opens on the sign screen, which has no thread and
  /// no reply field: a round, readable or not, or a plan approval
  /// (`changes.approve`), as the signed-off mockup draws them. Every other
  /// request, other actions that show content included, opens its thread.
  public var opensAlone: Bool {
    isRound || (effect.plugin == "changes" && effect.op == "changes.approve")
  }

  /// Whether an action shows a record or text, which its effect id covers.
  public var showsContent: Bool { effect.record != nil || effect.text != nil }

  /// Whether the file changed after the plugin asked, so an approval would
  /// not fit: the blob there now is not the one the put replaces, or the one
  /// the removal names.
  public var isStale: Bool {
    guard effect.op == "put" || (effect.op == "rm" && effect.prior != nil) else { return false }
    return current?.lowercased() != effect.prior?.lowercased()
  }

  /// Whether the put replaces a blob the Mac could not read.
  public var isPriorMissing: Bool { effect.prior != nil && priorContent == nil }

  /// The plugin's name as one thing: `tasks` names a task.
  var singular: String {
    plugin.hasSuffix("s") && !plugin.hasSuffix("ss") ? String(plugin.dropLast()) : plugin
  }

  /// The record a put writes, or for a removal the record it removes.
  var record: JSONValue? {
    effect.record ?? (effect.op == "rm" ? priorContent.flatMap { try? JSONValue.parse($0) } : nil)
  }

  /// The text a put writes, or for a removal the text it removes.
  var text: String? {
    effect.text
      ?? (effect.op == "rm" ? priorContent.map { String(decoding: $0, as: UTF8.self) } : nil)
  }

  /// The two-up rows of what a put changes in a text file or a record's
  /// JSON, every line added when there was no file, or nil for a plain action
  /// or when the replaced blob could not be read.
  public var lineRows: [DiffRow]? {
    if effect.op == "rm", let priorContent {
      return LineDiff.rows(String(decoding: priorContent, as: UTF8.self), "")
    }
    guard let content = effect.content else { return nil }
    if effect.prior == nil { return LineDiff.rows("", content) }
    guard let priorContent else { return nil }
    // A record is compared as Board prints it, so formatting alone shows no change.
    let old =
      effect.record != nil
      ? (try? JSONValue.parse(priorContent))?.pretty
      : nil
    return LineDiff.rows(old ?? String(decoding: priorContent, as: UTF8.self), content)
  }

  /// A record put's fields, compared with the record it replaces, or nil when
  /// the put writes text or the replaced blob is not a JSON record.
  public var fields: (changed: [FieldRow], same: [String])? {
    guard let record = effect.record else { return nil }
    guard effect.prior != nil else { return FieldDiff.compare(.object([]), record) }
    guard let priorContent, let old = try? JSONValue.parse(priorContent) else { return nil }
    return FieldDiff.compare(old, record)
  }

  /// The last segment of the path, which a plain action acts on: `report`.
  public var target: String {
    effect.path.split(separator: "/").last.map { shown(String($0)) } ?? ""
  }

  /// What approving allows, in one sentence the screen prints in bold.
  public var allows: String {
    if case .action(let verb) = kind {
      return "Approving lets \(plugin) \(verb) from this \(target) whenever it runs."
    }
    return "Approving lets \(plugin) write exactly this version."
  }

  /// What the approval does not cover, or why it can go stale.
  public var limits: String {
    if case .action = kind, showsContent {
      return "Approving covers exactly this content. If it changes, \(plugin) has to ask again."
    }
    if case .action(let verb) = kind {
      return
        "Your approval names the \(target), not its words. If the \(target) changes, \(plugin) can \(verb) the new words."
    }
    return
      "If the \(noun) changes first, this approval no longer fits and \(plugin) has to ask again."
  }

  /// The `key: value` lines between a text's opening `---` lines, with a
  /// quoted value read as a JSON string.
  var frontMatter: [String: String] {
    guard let text, text.hasPrefix("---\n") else { return [:] }
    var fields: [String: String] = [:]
    for line in text.dropFirst(4).split(separator: "\n", omittingEmptySubsequences: false) {
      if line == "---" { break }
      guard let colon = line.firstIndex(of: ":") else { continue }
      let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      let quoted = value.hasPrefix("\"") ? (try? JSONValue.parse(Data(value.utf8)))?.string : nil
      fields[String(line[..<colon])] = quoted ?? value
    }
    return fields
  }
}

private func capitalized(_ word: String) -> String {
  word.prefix(1).uppercased() + word.dropFirst()
}

/// `text` with each line escaped by `shown`, as the statement shows it.
private func shownLines(_ text: String) -> String {
  text.split(separator: "\n", omittingEmptySubsequences: false).map { shown(String($0)) }
    .joined(separator: "\n")
}

/// "an" before a noun that starts with a vowel, else "a".
private func article(_ noun: String) -> String {
  "aeiou".contains(noun.prefix(1).lowercased()) && !noun.isEmpty ? "an" : "a"
}

/// Each word capitalized except "and" and "a" after the first, as a
/// navigation title: "Sign 2 answers and decisions" is "Sign 2 Answers and
/// Decisions".
private func titled(_ words: String) -> String {
  words.split(separator: " ").enumerated().map { index, word in
    index > 0 && ["and", "a"].contains(word) ? String(word) : capitalized(String(word))
  }.joined(separator: " ")
}

/// The questions and requests waiting, each newest first, and the boards
/// they wait in.
public struct Inbox: Sendable {
  public let requests: [Request]
  /// Newest first, by path when two were asked at the same time.
  public let questions: [Question]

  public init(_ requests: [Request], questions: [Question] = []) {
    self.requests = requests.sorted { ($0.asked, $1.id) > ($1.asked, $0.id) }
    let distant = Date.distantPast
    self.questions = questions.sorted {
      ($0.askedDate ?? distant, $1.path) > ($1.askedDate ?? distant, $0.path)
    }
  }

  /// Each board with questions or requests waiting and how many, by name.
  public var boards: [(name: String, count: Int)] {
    let names = requests.map(\.boardName) + questions.map(\.boardName)
    return Dictionary(grouping: names, by: { $0 })
      .map { ($0.key, $0.value.count) }
      .sorted { $0.name < $1.name }
  }

  /// The requests in `board`, or in every board when it is nil.
  public func requests(in board: String?) -> [Request] {
    board.map { name in requests.filter { $0.boardName == name } } ?? requests
  }

  /// The questions in `board`, or in every board when it is nil.
  public func questions(in board: String?) -> [Question] {
    board.map { name in questions.filter { $0.boardName == name } } ?? questions
  }

  /// How many questions and requests wait in `board`, or in every board.
  public func count(in board: String?) -> Int {
    requests(in: board).count + questions(in: board).count
  }
}

/// When a request was asked, as a row shows it: the time today, "Yesterday",
/// or the date.
public func askedLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
  if calendar.isDate(date, inSameDayAs: now) {
    return date.formatted(
      Date.FormatStyle(
        date: .omitted, time: .shortened, locale: calendar.locale ?? .current, calendar: calendar,
        timeZone: calendar.timeZone))
  }
  if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
    calendar.isDate(date, inSameDayAs: yesterday)
  {
    return "Yesterday"
  }
  return date.formatted(
    Date.FormatStyle(
      date: .abbreviated, time: .omitted, locale: calendar.locale ?? .current, calendar: calendar,
      timeZone: calendar.timeZone))
}
