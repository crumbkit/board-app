import Foundation
import Requests
import XCTest

/// What the Mac does with one of the phone's answers on one pass: run
/// `board answer`, then finish both records, delete the answer alone, or keep
/// it. The runner is a closure, so these tests drive passes without CloudKit
/// or Board.
final class AnswerDeliveryTests: XCTestCase {
  static let id = String(repeating: "ab", count: 32)
  static let armored = "-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\n-----END SSH SIGNATURE-----\n"

  func approval() throws -> RequestAnswer {
    RequestAnswer(
      id: Self.id, choice: .approve(signature: try XCTUnwrap(RequestAnswer.Signature(Self.armored)))
    )
  }

  func refused(_ code: String) -> AnswerDelivery.RunResult {
    .failed(
      stdout: Data(#"{"schema":"board/failure/v1","code":"\#(code)","message":"no"}"#.utf8),
      message: "board: exited 1")
  }

  // MARK: Classify

  /// Proves exit 0 classes as recorded.
  func testExitZeroIsRecorded() {
    XCTAssertEqual(AnswerDelivery.classify(.exited), .recorded)
  }

  /// Proves each refusal that the same answer would meet again classes as
  /// final, with its code.
  func testTheFinalCodesAreFinal() {
    for code in [
      "board::settings::not_found", "board::settings::unsigned", "board::cli::usage",
      "board::json::too_large",
    ] {
      XCTAssertEqual(AnswerDelivery.classify(refused(code)), .final(code: code))
    }
  }

  /// Proves the twin: a locked board, an unlisted code and output that is
  /// not a `board/failure/v1` all class as transient, so the answer is kept.
  func testEverythingElseIsTransient() {
    XCTAssertEqual(
      AnswerDelivery.classify(refused("board::put::locked")).transientCode, "board::put::locked")
    XCTAssertEqual(
      AnswerDelivery.classify(refused("board::put::something_new")).transientCode,
      "board::put::something_new")
    let timeout = AnswerDelivery.classify(.failed(stdout: Data(), message: "board: timed out"))
    XCTAssertEqual(timeout, .transient(code: nil, message: "board: timed out"))
    XCTAssertEqual(
      AnswerDelivery.classify(.failed(stdout: Data("oops".utf8), message: "x")).transientCode, nil)
    XCTAssertEqual(
      AnswerDelivery.classify(.failed(stdout: Data("oops".utf8), message: "x")).action, .keep)
  }

  // MARK: Arguments

  /// Proves an approval sends the signature on stdin and asks for JSON.
  func testAnApprovalSendsItsSignatureOnStdin() throws {
    let command = AnswerDelivery.command(for: try approval())
    XCTAssertEqual(
      command.arguments,
      ["--personal", "answer", Self.id, "approve", "--signature", "-", "--json"])
    XCTAssertEqual(command.input, Data(Self.armored.utf8))
  }

  /// Proves a refusal sends its reason, or none, and no stdin.
  func testARefusalSendsItsReason() {
    let with = AnswerDelivery.command(for: .init(id: Self.id, choice: .refuse(reason: "Later")))
    XCTAssertEqual(
      with.arguments, ["--personal", "answer", Self.id, "refuse", "--reason=Later", "--json"])
    XCTAssertNil(with.input)
    let without = AnswerDelivery.command(for: .init(id: Self.id, choice: .refuse(reason: nil)))
    XCTAssertEqual(without.arguments, ["--personal", "answer", Self.id, "refuse", "--json"])
  }

  // MARK: Passes

  /// Proves a transient failure keeps the answer, and the next pass's retry
  /// lands and finishes both records.
  func testATransientFailureIsRetriedAndLands() async throws {
    let answer = try approval()
    var runs = 0
    let first = await AnswerDelivery.step(answer, standing: .pending) { arguments, input in
      runs += 1
      XCTAssertEqual(input, Data(Self.armored.utf8))
      return self.refused("board::put::locked")
    }
    XCTAssertEqual(first.action, .keep)
    XCTAssertEqual(
      first, .delivered(.transient(code: "board::put::locked", message: "board: exited 1")))
    let second = await AnswerDelivery.step(answer, standing: .pending) { _, _ in
      runs += 1
      return .exited
    }
    XCTAssertEqual(second, .delivered(.recorded))
    XCTAssertEqual(second.action, .finishBoth)
    XCTAssertEqual(runs, 2)
  }

  /// Proves a final refusal deletes the answer alone, so the request stays
  /// and the phone shows it again.
  func testAFinalRefusalDeletesTheAnswerAlone() async throws {
    let step = await AnswerDelivery.step(try approval(), standing: .pending) { _, _ in
      self.refused("board::settings::unsigned")
    }
    XCTAssertEqual(step, .delivered(.final(code: "board::settings::unsigned")))
    XCTAssertEqual(step.action, .deleteAnswer)
  }

  /// Proves the twin: a recorded answer finishes the answer and the request.
  func testARecordedAnswerFinishesBoth() async throws {
    let step = await AnswerDelivery.step(try approval(), standing: .pending) { _, _ in .exited }
    XCTAssertEqual(step.action, .finishBoth)
  }

  /// Proves an answer whose effect a clean read does not list is deleted
  /// without running Board.
  func testAnAnswerWithNoPendingEffectIsDeletedUnrun() async throws {
    var runs = 0
    let step = await AnswerDelivery.step(try approval(), standing: .notPending) { _, _ in
      runs += 1
      return .exited
    }
    XCTAssertEqual(step, .notPending)
    XCTAssertEqual(step.action, .deleteAnswer)
    XCTAssertEqual(runs, 0)
  }

  /// Proves an answer whose effect the read missed is neither delivered nor
  /// deleted.
  func testAHeldAnswerIsKeptUnrun() async throws {
    var runs = 0
    let step = await AnswerDelivery.step(try approval(), standing: .held) { _, _ in
      runs += 1
      return .exited
    }
    XCTAssertEqual(step, .held)
    XCTAssertEqual(step.action, .keep)
    XCTAssertEqual(runs, 0)
  }

  /// Proves a read with a gap keeps the answer to an effect it missed, and a
  /// later clean pass that reads the effect delivers it.
  func testAGapThenACleanPassDeliversTheAnswer() async throws {
    let answer = try approval()
    var gappy = BoardRead<Int>()
    gappy.add("other", 1)
    gappy.miss(effect: Self.id)
    let first = gappy.merged(with: nil)
    XCTAssertEqual(first.held, [Self.id])
    var runs = 0
    let pass1 = await AnswerDelivery.step(answer, standing: first.standing(of: Self.id)) { _, _ in
      runs += 1
      return .exited
    }
    XCTAssertEqual(pass1.action, .keep)
    XCTAssertEqual(runs, 0)

    var clean = BoardRead<Int>()
    clean.add("other", 1)
    clean.add(Self.id, 2)
    let second = clean.merged(with: nil)
    let pass2 = await AnswerDelivery.step(answer, standing: second.standing(of: Self.id)) { _, _ in
      runs += 1
      return .exited
    }
    XCTAssertEqual(pass2, .delivered(.recorded))
    XCTAssertEqual(runs, 1)
  }

  /// Proves the twin: an effect absent from a read with no gap is not kept,
  /// so its Request record is deleted and its answer deleted without
  /// running Board.
  func testAnEffectAbsentFromACleanReadIsNotPending() async throws {
    var clean = BoardRead<Int>()
    clean.add("other", 1)
    let read = clean.merged(with: [Self.id: 2])
    XCTAssertEqual(read.held, [])
    XCTAssertNil(read.items[Self.id])
    XCTAssertEqual(read.standing(of: Self.id), .notPending)
    var runs = 0
    let step = await AnswerDelivery.step(try approval(), standing: read.standing(of: Self.id)) {
      _, _ in
      runs += 1
      return .exited
    }
    XCTAssertEqual(step.action, .deleteAnswer)
    XCTAssertEqual(runs, 0)
  }

  // MARK: Whole passes

  /// Runs one pass the way the relay does and returns what it did, in order.
  func pass(
    _ answers: [RequestAnswer], held: [RequestAnswer.Unreadable] = [],
    deleted: [RequestAnswer.Unreadable] = [],
    standing: @escaping (String) -> AnswerDelivery.Standing = { _ in .pending },
    result: AnswerDelivery.RunResult = .exited
  ) async throws -> [String] {
    var events: [String] = []
    try await AnswerDelivery.pass(
      answers, held: held, deleted: deleted, standing: standing,
      run: { arguments, _ in
        events.append("run \(arguments[2])")
        return result
      },
      hold: { events.append("hold \($0.name)") },
      delete: { events.append("delete \($0.name)") },
      finish: { id, action in events.append("finish \(id) \(action)") },
      stepped: { step, id in events.append("step \(id) \(step.action)") })
    return events
  }

  /// The reason `RequestAnswer(name:fields:)` gives for a record it refuses.
  func unreadable(_ name: String, _ fields: [String: String]) throws -> RequestAnswer.Unreadable {
    do {
      _ = try RequestAnswer(name: name, fields: fields)
    } catch { return error }
    struct Parsed: Error {}
    XCTFail("the record \(name) parsed")
    throw Parsed()
  }

  /// Proves a pass runs Board for no held record and deletes none: an
  /// unknown version and an unknown word are only reported.
  func testAPassNeitherRunsNorDeletesAHeldRecord() async throws {
    let newer = try unreadable("answer-new", ["v": "2", "effect": "new", "answer": "approve"])
    let word = try unreadable("answer-word", ["effect": "word", "answer": "withdraw"])
    let events = try await pass([], held: [newer, word])
    XCTAssertEqual(events, ["hold answer-new", "hold answer-word"])
  }

  /// Proves the twin: a pass deletes a record whose name and effect disagree
  /// without running Board for it, and still runs Board for the good answer
  /// in the same pass, finishing it only afterwards.
  func testAPassDeletesAMismatchedRecordAndDeliversAGoodAnswer() async throws {
    let bad = try unreadable("answer-bad", ["effect": "other", "answer": "refuse"])
    XCTAssertEqual(bad.disposition, .delete)
    let events = try await pass([try approval()], deleted: [bad])
    XCTAssertEqual(
      events,
      [
        "delete answer-bad", "run \(Self.id)", "step \(Self.id) finishBoth",
        "finish \(Self.id) finishBoth",
      ])
  }

  /// Proves a pass classes Board's result before it deletes anything: a
  /// transient failure finishes with keep, which deletes nothing.
  func testAPassKeepsAnAnswerBoardDidNotTake() async throws {
    let events = try await pass([try approval()], result: refused("board::put::locked"))
    XCTAssertEqual(
      events, ["run \(Self.id)", "step \(Self.id) keep", "finish \(Self.id) keep"])
  }

  /// Proves a pass runs no Board for a held answer or one whose effect is no
  /// longer pending, and deletes only the second.
  func testAPassRunsNoBoardForAHeldOrGoneEffect() async throws {
    let gone = RequestAnswer(id: "gone", choice: .refuse(reason: nil))
    let events = try await pass(
      [try approval(), gone], standing: { $0 == Self.id ? .held : .notPending })
    XCTAssertEqual(
      events,
      [
        "step \(Self.id) keep", "finish \(Self.id) keep", "step gone deleteAnswer",
        "finish gone deleteAnswer",
      ])
  }

  /// Proves crash point 4: `board answer` times out after Board committed,
  /// so the first pass keeps the answer, and the retry that Board refuses
  /// with `board::settings::not_found` deletes the answer alone.
  func testATimeoutAfterACommitEndsWithTheRetryRefused() async throws {
    let answer = try approval()
    let timeout = AnswerDelivery.RunResult.failed(stdout: Data(), message: "board: timed out")
    let first = try await pass([answer], result: timeout)
    XCTAssertEqual(first.last, "finish \(Self.id) keep")
    let second = try await pass([answer], result: refused("board::settings::not_found"))
    XCTAssertEqual(
      second,
      ["run \(Self.id)", "step \(Self.id) deleteAnswer", "finish \(Self.id) deleteAnswer"])
  }

  /// Proves the twin of crash point 4: when the next read no longer lists the
  /// effect, the retry deletes the answer without running Board.
  func testATimeoutAfterACommitEndsWithTheEffectGone() async throws {
    let answer = try approval()
    let timeout = AnswerDelivery.RunResult.failed(stdout: Data(), message: "board: timed out")
    _ = try await pass([answer], result: timeout)
    let second = try await pass([answer], standing: { _ in .notPending })
    XCTAssertEqual(
      second, ["step \(Self.id) deleteAnswer", "finish \(Self.id) deleteAnswer"])
  }

  // MARK: Logging

  /// Proves a transient failure is logged when it starts and when its code
  /// changes, not on every pass, and a pass that ends it lets the next one
  /// log again.
  func testATransientFailureIsLoggedWhenItStartsOrChanges() {
    var log = TransientLog()
    XCTAssertTrue(log.note(Self.id, code: "board::put::locked"))
    XCTAssertFalse(log.note(Self.id, code: "board::put::locked"))
    XCTAssertTrue(log.note(Self.id, code: nil))
    XCTAssertFalse(log.note(Self.id, code: nil))
    XCTAssertTrue(log.note("other", code: nil))
    log.clear(Self.id)
    XCTAssertTrue(log.note(Self.id, code: nil))
  }

  /// Proves a final refusal is always logged with its code, a transient one
  /// once per code, and a recorded answer not at all.
  func testTheLogLinesForEachOutcome() {
    var log = TransientLog()
    let locked = AnswerDelivery.Step.delivered(
      .transient(code: "board::put::locked", message: "busy"))
    XCTAssertEqual(
      log.line(for: locked, id: Self.id),
      "board answer \(Self.id) failed, so the answer is kept and tried again: busy")
    XCTAssertNil(log.line(for: locked, id: Self.id))
    XCTAssertNil(log.line(for: .delivered(.recorded), id: Self.id))
    XCTAssertNotNil(log.line(for: locked, id: Self.id))
    let final = AnswerDelivery.Step.delivered(.final(code: "board::settings::unsigned"))
    XCTAssertEqual(log.line(for: final, id: Self.id)?.contains("board::settings::unsigned"), true)
    XCTAssertNotNil(log.line(for: final, id: Self.id))
    XCTAssertNil(log.line(for: .held, id: Self.id))
  }

  // MARK: Delete order

  /// Proves a recorded answer's request is deleted in a call before its
  /// answer's, so a phone read between them never finds the answer gone and
  /// the request still there, which would show a recorded request again.
  func testFinishingBothDeletesTheRequestBeforeTheAnswer() {
    XCTAssertEqual(
      AnswerDelivery.Action.finishBoth.deletions(of: "e1"), [["e1"], ["answer-e1"]])
  }

  /// Proves the twins: a final refusal deletes the answer alone, and a
  /// transient failure deletes nothing.
  func testOtherActionsDeleteTheAnswerAloneOrNothing() {
    XCTAssertEqual(AnswerDelivery.Action.deleteAnswer.deletions(of: "e1"), [["answer-e1"]])
    XCTAssertEqual(AnswerDelivery.Action.keep.deletions(of: "e1"), [])
  }
}
