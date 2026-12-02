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

  /// Proves an approval record with no signature is malformed, so it never
  /// reaches Board.
  func testAnApprovalWithNoSignatureIsMalformed() {
    XCTAssertThrowsError(
      try RequestAnswer(name: Self.name, fields: fields(["answer": "approve"]))
    ) {
      XCTAssertEqual(($0 as? RequestAnswer.Malformed)?.name, Self.name)
    }
  }

  /// Proves an approval record whose signature is blank is malformed too.
  func testAnApprovalWithABlankSignatureIsMalformed() {
    XCTAssertThrowsError(
      try RequestAnswer(name: Self.name, fields: fields(["answer": "approve", "signature": " \n"])))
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

  /// Proves a word other than approve or refuse is malformed.
  func testAnUnknownWordIsMalformed() {
    XCTAssertThrowsError(
      try RequestAnswer(name: Self.name, fields: fields(["answer": "withdraw"]))
    ) {
      XCTAssertEqual(($0 as? RequestAnswer.Malformed)?.name, Self.name)
    }
    XCTAssertThrowsError(try RequestAnswer(name: Self.name, fields: fields([:])))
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

  /// Proves a record whose name is not `answer-` and its effect id is
  /// malformed, so it cannot answer another effect.
  func testARecordNamedForAnotherEffectIsMalformed() {
    XCTAssertThrowsError(
      try RequestAnswer(
        name: "answer-" + String(repeating: "cd", count: 32),
        fields: fields(["answer": "refuse"])))
  }

  /// Proves the fields the phone writes parse back to the same answer.
  func testTheFieldsThePhoneWritesParseBack() throws {
    let signature = try XCTUnwrap(RequestAnswer.Signature(Self.armored))
    for answer in [
      RequestAnswer(id: Self.id, choice: .approve(signature: signature)),
      RequestAnswer(id: Self.id, choice: .refuse(reason: "Later")),
      RequestAnswer(id: Self.id, choice: .refuse(reason: nil)),
    ] {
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

  /// Proves the twin: once a read that started after the save holds no
  /// `answer-<id>` record, because the Mac deleted the answer after a final
  /// refusal or as malformed, the phone shows the request again.
  func testAnAnsweredRequestIsShownAgainOnceItsAnswerIsDeleted() {
    var sent = SentAnswers()
    sent.sent(Self.id, afterRead: 3)
    sent.sent("other", afterRead: 3)
    sent.apply(read: 4, answerRecords: ["answer-other"])
    XCTAssertFalse(sent.hides(Self.id))
    XCTAssertTrue(sent.hides("other"))
  }
}
