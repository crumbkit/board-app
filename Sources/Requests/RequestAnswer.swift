// The owner's answer to one request, as the phone writes it in an iCloud
// `Answer` record named `answer-<effect id>` (docs/sync-answers.md). An
// approval carries the armored SSH signature of the effect's statement, which
// Board checks; a refusal carries an optional reason.
import Foundation

public struct RequestAnswer: Sendable, Equatable {
  /// An armored SSH signature, never blank. The Mac passes it to Board as it
  /// is; Board checks it.
  public struct Signature: Sendable, Equatable {
    public let armored: String

    /// Nil when `armored` holds nothing but whitespace.
    public init?(_ armored: String) {
      guard !armored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
      self.armored = armored
    }
  }

  public enum Choice: Sendable, Equatable {
    case approve(signature: Signature)
    case refuse(reason: String?)
  }

  /// An `Answer` record that does not hold an answer this build can deliver.
  public struct Unreadable: Error, Equatable, Sendable {
    /// What the Mac does with the record.
    public enum Disposition: Equatable, Sendable {
      /// Neither run Board nor delete it: a newer build may read it.
      case hold
      /// Delete it unrun: no build can deliver it.
      case delete
    }

    /// The record's name, by which the Mac deletes it.
    public let name: String
    /// Why, in words, for the log.
    public let reason: String
    public let disposition: Disposition
  }

  /// The effect id it answers.
  public let id: String
  public let choice: Choice

  public init(id: String, choice: Choice) {
    self.id = id
    self.choice = choice
  }

  /// Parses an `Answer` record's string fields. The version is checked
  /// first: a record whose `v` this build cannot read is held, whatever else
  /// it holds. Then the record's name must be `answer-` and its `effect`, so
  /// it cannot answer another effect; a record that fails this is deleted.
  /// Last, the word must be `approve` with a signature, or `refuse`; any
  /// other record is held, since a newer phone may write a word this build
  /// does not know. An empty reason counts as none.
  public init(name: String, fields: [String: String]) throws(Unreadable) {
    func hold(_ reason: String) -> Unreadable {
      Unreadable(name: name, reason: reason, disposition: .hold)
    }
    if let reason = RecordVersion(fields: fields).reason { throw hold(reason) }
    guard let id = fields["effect"], name == "answer-" + id else {
      throw Unreadable(
        name: name, reason: "its name is not answer- and its effect id", disposition: .delete)
    }
    switch fields["answer"] {
    case "approve":
      guard let signature = fields["signature"].flatMap(Signature.init) else {
        throw hold("it approves with no signature")
      }
      self.init(id: id, choice: .approve(signature: signature))
    case "refuse":
      let reason = fields["reason"].flatMap { $0.isEmpty ? nil : $0 }
      self.init(id: id, choice: .refuse(reason: reason))
    case let word:
      throw hold("its answer is \(word.map { "“\($0)”" } ?? "missing")")
    }
  }

  /// The record's name.
  public var name: String { "answer-" + id }

  /// The record's string fields, which `init(name:fields:)` reads back.
  public var fields: [String: String] {
    var fields = ["effect": id, RecordVersion.key: RecordVersion.written]
    switch choice {
    case .approve(let signature):
      fields["answer"] = "approve"
      fields["signature"] = signature.armored
    case .refuse(let reason):
      fields["answer"] = "refuse"
      fields["reason"] = reason
    }
    return fields
  }

  /// The signature, for an approval.
  public var signature: Signature? {
    guard case .approve(let signature) = choice else { return nil }
    return signature
  }
}

/// The requests the phone answered and hides from its inbox. Each id keeps
/// the number of the last inbox read that started before its answer was
/// saved, since that read cannot show the answer. Once a read that started
/// later holds no `answer-<id>` record, the Mac has deleted the answer: it
/// recorded it and deleted the request too, or it deleted the answer alone
/// after a final refusal or because its name and effect disagree, and the
/// phone shows the request again. An answer the Mac holds stays, so its
/// request stays hidden (docs/sync-answers.md).
public struct SentAnswers: Sendable {
  private var sent: [String: Int] = [:]

  public init() {}

  /// Hides the request `id`, answered after inbox read number `read` started.
  public mutating func sent(_ id: String, afterRead read: Int) { sent[id] = read }

  public func hides(_ id: String) -> Bool { sent[id] != nil }

  /// Applies inbox read number `read`, which found the `Answer` records named
  /// in `answerRecords`.
  public mutating func apply(read: Int, answerRecords: Set<String>) {
    sent = sent.filter { id, after in read <= after || answerRecords.contains("answer-" + id) }
  }
}
