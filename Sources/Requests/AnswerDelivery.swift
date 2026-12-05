// What the Mac does with one of the phone's answers on one pass
// (docs/sync-answers.md). It runs `board answer --json` only for an effect
// still pending, classes the result, and says which records to delete. An
// answer is deleted only once Board has recorded it, refused it with a code
// the same answer would meet again, or its effect has left
// `effects/pending/` in a read with no gap for it.
import Foundation

public enum AnswerDelivery {
  /// How a `board` run ended, as the runner reports it.
  public enum RunResult: Sendable {
    case exited
    /// Standard output, where `board --json` prints a refusal, and the
    /// failure in words.
    case failed(stdout: Data, message: String)
  }

  /// Board's result for one answer.
  public enum Outcome: Equatable, Sendable {
    /// Board committed the seen record.
    case recorded
    /// Board refused it with a code the same answer would meet again.
    case final(code: String)
    /// Anything else, such as a timeout, a locked board, output that is not
    /// a `board/failure/v1` or a code not in `finalCodes`. The code is nil
    /// when Board printed no refusal.
    case transient(code: String?, message: String)

    public var action: Action {
      switch self {
      case .recorded: .finishBoth
      case .final: .deleteAnswer
      case .transient: .keep
      }
    }

    public var transientCode: String? {
      guard case .transient(let code, _) = self else { return nil }
      return code
    }
  }

  /// Where the answer's effect stands in this pass's read.
  public enum Standing: Equatable, Sendable {
    case pending
    /// The read missed it and no earlier read had it.
    case held
    /// A read with no gap for it did not list it.
    case notPending
  }

  /// Which records the relay deletes.
  public enum Action: Equatable, Sendable {
    /// The answer and its request.
    case finishBoth
    /// The answer alone; the request, if still pending, is shown again.
    case deleteAnswer
    /// Neither; the next pass tries again.
    case keep

    /// The names of the records to delete for the effect `id`, one list per
    /// CloudKit call, in order. Each call runs only after the one before it
    /// worked. The request goes before its answer, so a phone read between
    /// the two calls never finds the answer gone and the request still
    /// there, which would show a request Board already recorded.
    public func deletions(of id: String) -> [[String]] {
      switch self {
      case .finishBoth: [[id], ["answer-" + id]]
      case .deleteAnswer: [["answer-" + id]]
      case .keep: []
      }
    }
  }

  /// What one pass did with one answer.
  public enum Step: Equatable, Sendable {
    case notPending
    case held
    case delivered(Outcome)

    public var action: Action {
      switch self {
      case .notPending: .deleteAnswer
      case .held: .keep
      case .delivered(let outcome): outcome.action
      }
    }
  }

  /// The refusals that the same answer would meet again: the effect is not
  /// pending, the approval's signature does not verify, the arguments are
  /// wrong, or the input is too large.
  public static let finalCodes: Set<String> = [
    "board::settings::not_found", "board::settings::unsigned", "board::cli::usage",
    "board::json::too_large",
  ]

  public static func classify(_ result: RunResult) -> Outcome {
    switch result {
    case .exited:
      return .recorded
    case .failed(let stdout, let message):
      guard let refusal = try? BoardFailure(json: stdout) else {
        return .transient(code: nil, message: message)
      }
      if finalCodes.contains(refusal.code) { return .final(code: refusal.code) }
      return .transient(code: refusal.code, message: message)
    }
  }

  /// The arguments for `board`, and standard input: an approval's signature
  /// goes on stdin.
  public static func command(for answer: RequestAnswer) -> (arguments: [String], input: Data?) {
    var arguments = ["--personal", "answer", answer.id]
    var input: Data?
    switch answer.choice {
    case .approve(let signature):
      arguments += ["approve", "--signature", "-"]
      input = Data(signature.armored.utf8)
    case .refuse(let reason):
      arguments += ["refuse"]
      if let reason { arguments += ["--reason=" + reason] }
    }
    return (arguments + ["--json"], input)
  }

  /// Decides one answer for one pass. Board runs only when the effect is
  /// pending.
  public static func step(
    _ answer: RequestAnswer, standing: Standing,
    run: (_ arguments: [String], _ input: Data?) async -> RunResult
  ) async -> Step {
    switch standing {
    case .notPending: return .notPending
    case .held: return .held
    case .pending:
      let command = command(for: answer)
      return .delivered(classify(await run(command.arguments, command.input)))
    }
  }

  /// One pass over the phone's answers, as the relay runs it. It reports
  /// each held record and leaves it, unrun and in place. It deletes each
  /// record `RequestAnswer(name:fields:)` marked for delete, unrun. Then for
  /// each answer it decides its step, reports it, and only then deletes the
  /// records the step names. A delete that throws ends the pass; the answers
  /// left are tried on the next one.
  public static func pass(
    _ answers: [RequestAnswer], held: [RequestAnswer.Unreadable],
    deleted: [RequestAnswer.Unreadable],
    standing: (String) -> Standing,
    run: (_ arguments: [String], _ input: Data?) async -> RunResult,
    hold: (RequestAnswer.Unreadable) -> Void,
    delete: (RequestAnswer.Unreadable) async throws -> Void,
    finish: (_ id: String, _ action: Action) async throws -> Void,
    stepped: (_ step: Step, _ id: String) -> Void
  ) async throws {
    for record in held { hold(record) }
    for record in deleted { try await delete(record) }
    for answer in answers {
      let step = await step(answer, standing: standing(answer.id), run: run)
      stepped(step, answer.id)
      try await finish(answer.id, step.action)
    }
  }
}

/// Which answers' transient failures the relay has logged, so it logs one
/// when it starts or its code changes, not on every pass.
public struct TransientLog: Sendable {
  private var codes: [String: String] = [:]

  public init() {}

  /// Notes a transient failure of the answer to `id`. True when it should be
  /// logged. A nil code is a failure with no Board refusal.
  public mutating func note(_ id: String, code: String?) -> Bool {
    let key = code ?? ""
    defer { codes[id] = key }
    return codes[id] != key
  }

  /// Forgets the answer, once it leaves the transient state.
  public mutating func clear(_ id: String) { codes[id] = nil }

  /// The line the relay logs for one pass of the answer to `id`, or nil: a
  /// final refusal always, a transient failure when it starts or its code
  /// changes.
  public mutating func line(for step: AnswerDelivery.Step, id: String) -> String? {
    guard case .delivered(let outcome) = step else {
      clear(id)
      return nil
    }
    switch outcome {
    case .recorded:
      clear(id)
      return nil
    case .final(let code):
      clear(id)
      return "Board refused the answer to \(id) for good (\(code)), so it was deleted"
    case .transient(let code, let message):
      guard note(id, code: code) else { return nil }
      return "board answer \(id) failed, so the answer is kept and tried again: \(message)"
    }
  }
}
