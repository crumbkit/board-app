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

  /// An `Answer` record that does not hold an answer the Mac can deliver.
  public struct Malformed: Error, Equatable, Sendable {
    /// The record's name, by which the Mac deletes it.
    public let name: String
    /// Why, in words, for the log.
    public let reason: String
  }

  /// The effect id it answers.
  public let id: String
  public let choice: Choice

  public init(id: String, choice: Choice) {
    self.id = id
    self.choice = choice
  }

  /// Parses an `Answer` record's string fields. The record's name must be
  /// `answer-` and its `effect`, so it cannot answer another effect. The word
  /// must be `approve` with a signature, or `refuse`; an empty reason counts
  /// as none.
  public init(name: String, fields: [String: String]) throws(Malformed) {
    func malformed(_ reason: String) -> Malformed { Malformed(name: name, reason: reason) }
    guard let id = fields["effect"], name == "answer-" + id else {
      throw malformed("its name is not answer- and its effect id")
    }
    switch fields["answer"] {
    case "approve":
      guard let signature = fields["signature"].flatMap(Signature.init) else {
        throw malformed("it approves with no signature")
      }
      self.init(id: id, choice: .approve(signature: signature))
    case "refuse":
      let reason = fields["reason"].flatMap { $0.isEmpty ? nil : $0 }
      self.init(id: id, choice: .refuse(reason: reason))
    case let word:
      throw malformed("its answer is \(word.map { "“\($0)”" } ?? "missing")")
    }
  }

  /// The record's name.
  public var name: String { "answer-" + id }

  /// The record's string fields, which `init(name:fields:)` reads back.
  public var fields: [String: String] {
    var fields = ["effect": id]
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
