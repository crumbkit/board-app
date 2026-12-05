import Foundation
import Requests
import XCTest

/// The phone's answer to one request, as it travels in an iCloud `Answer`
/// record. These tests do not run CloudKit or Board.
final class RequestAnswerTests: XCTestCase {
  static let id = String(repeating: "ab", count: 32)
  static let name = "answer-" + id
  static let armored = "-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\n-----END SSH SIGNATURE-----\n"

  func fields(_ extra: [String: String]) -> [String: String] {
    ["effect": Self.id].merging(extra) { $1 }
  }

  /// The reason a record is held or deleted, or nil when it parses.
  func unreadable(_ name: String, _ fields: [String: String]) -> RequestAnswer.Unreadable? {
    do {
      _ = try RequestAnswer(name: name, fields: fields)
      return nil
    } catch { return error }
  }

  /// Proves an approval record with no signature is held, so it never
  /// reaches Board and is not deleted.
  func testAnApprovalWithNoSignatureIsHeld() {
    let refusal = unreadable(Self.name, fields(["answer": "approve"]))
    XCTAssertEqual(refusal?.name, Self.name)
    XCTAssertEqual(refusal?.disposition, .hold)
  }

  /// Proves an approval record whose signature is blank is held too.
  func testAnApprovalWithABlankSignatureIsHeld() {
    XCTAssertEqual(
      unreadable(Self.name, fields(["answer": "approve", "signature": " \n"]))?.disposition, .hold)
  }

  /// Proves a record with a version this build cannot read is held, though
  /// it is otherwise a valid approval.
  func testAnUnknownVersionIsHeld() {
    let refusal = unreadable(
      Self.name, fields(["v": "2", "answer": "approve", "signature": Self.armored]))
    XCTAssertEqual(refusal?.disposition, .hold)
    XCTAssertEqual(refusal?.reason, "its version is “2”")
  }

  /// Proves the twin: the same approval with `v` "1", or with no `v`, parses.
  func testVersionOneOrNoVersionParses() throws {
    for extra in [["v": "1"], [:]] {
      let answer = try RequestAnswer(
        name: Self.name,
        fields: fields(extra.merging(["answer": "approve", "signature": Self.armored]) { $1 }))
      XCTAssertEqual(answer.signature?.armored, Self.armored)
    }
  }

  /// Proves the version is checked before the name: a record with an unknown
  /// version and a name for another effect is held, not deleted, because
  /// this build cannot trust how a newer one names its records.
  func testAnUnknownVersionWithAMismatchedNameIsHeld() {
    let refusal = unreadable(
      "answer-" + String(repeating: "cd", count: 32), fields(["v": "2", "answer": "refuse"]))
    XCTAssertEqual(refusal?.disposition, .hold)
  }

  /// Proves the twin: an approval record with a signature parses, and keeps
  /// the signature as the phone wrote it.
  func testAnApprovalWithASignatureParses() throws {
    let answer = try RequestAnswer(
      name: Self.name, fields: fields(["answer": "approve", "signature": Self.armored]))
    XCTAssertEqual(answer.id, Self.id)
    XCTAssertEqual(answer.signature?.armored, Self.armored)
    XCTAssertEqual(
      answer.choice, .approve(signature: try XCTUnwrap(RequestAnswer.Signature(Self.armored))))
  }

  /// Proves an approval cannot be built without a signature: a blank one is
  /// no signature.
  func testABlankSignatureCannotBeBuilt() {
    XCTAssertNil(RequestAnswer.Signature(""))
    XCTAssertNil(RequestAnswer.Signature("  \n"))
    XCTAssertNotNil(RequestAnswer.Signature(Self.armored))
  }

  /// Proves a word other than approve or refuse, or none, is held, since a
  /// newer phone may write a word this build does not know.
  func testAnUnknownWordIsHeld() {
    let refusal = unreadable(Self.name, fields(["answer": "withdraw"]))
    XCTAssertEqual(refusal?.name, Self.name)
    XCTAssertEqual(refusal?.disposition, .hold)
    XCTAssertEqual(unreadable(Self.name, fields([:]))?.disposition, .hold)
  }

  /// Proves the twin: a refusal parses with a reason and without one, and an
  /// empty reason counts as none.
  func testARefusalParsesWithAndWithoutAReason() throws {
    XCTAssertEqual(
      try RequestAnswer(name: Self.name, fields: fields(["answer": "refuse", "reason": "Not now"]))
        .choice,
      .refuse(reason: "Not now"))
    XCTAssertEqual(
      try RequestAnswer(name: Self.name, fields: fields(["answer": "refuse"])).choice,
      .refuse(reason: nil))
    XCTAssertEqual(
      try RequestAnswer(name: Self.name, fields: fields(["answer": "refuse", "reason": ""])).choice,
      .refuse(reason: nil))
  }

  /// Proves a version 1 record whose name is not `answer-` and its effect
  /// id is deleted, so it cannot answer another effect and does not stay.
  func testARecordNamedForAnotherEffectIsDeleted() {
    let refusal = unreadable(
      "answer-" + String(repeating: "cd", count: 32), fields(["v": "1", "answer": "refuse"]))
    XCTAssertEqual(refusal?.disposition, .delete)
    XCTAssertEqual(refusal?.reason, "its name is not answer- and its effect id")
  }

  /// Proves the twin: the same record with the matching name parses.
  func testARecordNamedForItsEffectParses() {
    XCTAssertNil(unreadable(Self.name, fields(["v": "1", "answer": "refuse"])))
  }

  /// Proves the fields the phone writes parse back to the same answer.
  func testTheFieldsThePhoneWritesParseBack() throws {
    let signature = try XCTUnwrap(RequestAnswer.Signature(Self.armored))
    for answer in [
      RequestAnswer(id: Self.id, choice: .approve(signature: signature)),
      RequestAnswer(id: Self.id, choice: .refuse(reason: "Later")),
      RequestAnswer(id: Self.id, choice: .refuse(reason: nil)),
    ] {
      XCTAssertEqual(answer.fields["v"], "1")
      XCTAssertEqual(try RequestAnswer(name: answer.name, fields: answer.fields), answer)
    }
  }

  // MARK: Answers the phone sent

  /// Proves a request the phone answered stays hidden while the zone still
  /// holds its answer, and while a read that started before the save cannot
  /// see the answer yet.
  func testAnAnsweredRequestStaysHiddenWhileItsAnswerWaits() {
    var sent = SentAnswers()
    sent.sent(Self.id, afterRead: 3)
    XCTAssertTrue(sent.hides(Self.id))
    sent.apply(read: 3, answerRecords: [])
    XCTAssertTrue(sent.hides(Self.id))
    sent.apply(read: 4, answerRecords: [Self.name])
    XCTAssertTrue(sent.hides(Self.id))
    XCTAssertFalse(sent.hides("other"))
  }

  /// Proves an answer the Mac holds keeps its request hidden on the phone,
  /// read after read, because the Mac never deletes a held record.
  func testAHeldAnswerKeepsItsRequestHidden() {
    var sent = SentAnswers()
    sent.sent(Self.id, afterRead: 3)
    for read in 4...10 { sent.apply(read: read, answerRecords: [Self.name]) }
    XCTAssertTrue(sent.hides(Self.id))
  }

  /// Proves the twin: once a read that started after the save holds no
  /// `answer-<id>` record, because the Mac deleted the answer after a final
  /// refusal or because its name and effect disagree, the phone shows the
  /// request again.
  func testAnAnsweredRequestIsShownAgainOnceItsAnswerIsDeleted() {
    var sent = SentAnswers()
    sent.sent(Self.id, afterRead: 3)
    sent.sent("other", afterRead: 3)
    sent.apply(read: 4, answerRecords: ["answer-other"])
    XCTAssertFalse(sent.hides(Self.id))
    XCTAssertTrue(sent.hides("other"))
  }
}
