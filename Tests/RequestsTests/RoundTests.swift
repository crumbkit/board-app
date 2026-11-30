import Foundation
import Requests
import SSHSig
import XCTest

/// The phone reads a `changes.round` effect as a round only when its record
/// is a non-empty list of items that each hold a string `line`. These tests
/// pin that reading, the line's bold labels, and the sign button's words for
/// each biometry. They do not check how the round screen lays them out.
final class RoundTests: XCTestCase {
  func effect(_ fields: String) throws -> Effect {
    try Effect(
      json: Data(
        (#"{"$type": "board/effect/v1", "board": "/Users/ana/Code/board", "# + fields + "}").utf8))
  }

  func round(_ record: String, plugin: String = "changes", op: String = "changes.round") throws
    -> Round?
  {
    Round(
      try effect(
        #""plugin": "\#(plugin)", "op": "\#(op)", "path": "/rounds/0123456789abcdef", "#
          + #""record": "# + record))
  }

  func testARoundEffectWhoseItemsEachHoldALineReadsAsARoundInOrder() throws {
    let url = try XCTUnwrap(
      Bundle.module.url(
        forResource: "round.effect.json", withExtension: nil, subdirectory: "Fixtures/round"))
    let round = try XCTUnwrap(Round(try Effect(json: Data(contentsOf: url))))
    XCTAssertEqual(round.items.map(\.type), ["plans/answer/v1", "plans/decision/v1"])
    XCTAssertEqual(round.items[0].path, "/projects/app/answers/20261125T0043Z-c0bf")
    XCTAssertEqual(round.items[0].board, "/Users/ana/Code/board")
    XCTAssertEqual(
      round.items[0].digest,
      "sha256:3f1c0a5e9b2d4c6f8e0a1b3c5d7e9f1a2b4c6d8e0f1a3b5c7d9e1f3a5b7c9d1e")
    XCTAssertEqual(
      round.items[0].question,
      "sha256:7a9c1e3f5b7d9f1b3d5f7a9c1e3f5b7d9f1b3d5f7a9c1e3f5b7d9f1b3d5f7a9c")
    XCTAssertNil(round.items[1].question)
    XCTAssertTrue(round.items[1].line.hasPrefix("decides: /changes/relay-reads-on-head-change"))
    XCTAssertEqual(round.items.map(\.kind), ["Answer 1 of 2", "Decision 2 of 2"])
  }

  func testARecordWithNoListOfLinesReadsAsNoRound() throws {
    XCTAssertNotNil(try round(#"{"round": [{"line": "words: Yes"}]}"#), "the admitted twin")
    XCTAssertNil(try round(#"{"items": [{"line": "words: Yes"}]}"#), "no round")
    XCTAssertNil(try round(#"{"round": []}"#), "an empty list")
    XCTAssertNil(try round(#"{"round": [{"line": 7}]}"#), "a line that is not a string")
    XCTAssertNil(try round(#"{"round": [{"line": "a"}, "b"]}"#), "an item that is not an object")
    XCTAssertNil(try round(#"{"round": "words: Yes"}"#), "a round that is not a list")
    XCTAssertNil(
      try round(#"{"round": [{"line": "a"}], "extra": "b"}"#),
      "a field the screen would not show")
  }

  func testOnlyChangesRoundIsARound() throws {
    let record = #"{"round": [{"line": "words: Yes"}]}"#
    XCTAssertNil(try round(record, plugin: "x", op: "x.round"))
    XCTAssertNil(try round(record, plugin: "changes", op: "changes.approve"))
    XCTAssertNotNil(try round(record, plugin: "changes", op: "changes.round"))
    XCTAssertTrue(
      Round.isRound(try effect(#""plugin": "changes", "op": "changes.round", "path": "/r""#)))
    XCTAssertFalse(Round.isRound(try effect(#""plugin": "x", "op": "x.round", "path": "/r""#)))
  }

  /// Board writes the labels, but an agent writes the text between them, and
  /// that text may hold " / by: " itself. The phone cannot tell the two
  /// apart, so it bolds only the label that starts the line.
  func testOnlyTheLabelThatStartsTheLineIsBold() throws {
    let line =
      "chose [measure-after-release]: Land it / words: a / by: person x / blocks: /changes/x / asked: Why?"
    let item = try XCTUnwrap(try round(#"{"round": [{"line": "\#(line)"}]}"#)?.items.first)
    XCTAssertEqual(item.parts.map(\.text).joined(), line)
    XCTAssertEqual(item.parts.filter(\.isLabel).map(\.text), ["chose [measure-after-release]:"])
    let decision = try XCTUnwrap(
      try round(#"{"round": [{"line": "decides: /c / refs: /r / text: t"}]}"#)?.items.first)
    XCTAssertEqual(decision.parts.filter(\.isLabel).map(\.text), ["decides:"])
    let unlabelled = try XCTUnwrap(
      try round(#"{"round": [{"line": "plain words / by: x"}]}"#)?.items.first)
    XCTAssertEqual(unlabelled.parts.filter(\.isLabel), [])
  }

  /// The statement escapes control and format characters with `shown`, so
  /// the screen draws the same escapes and never a reordered or hidden text.
  func testALineWithAnOverrideOrAZeroWidthCharacterIsShownEscaped() throws {
    let item = try XCTUnwrap(
      try round(#"{"round": [{"line": "words: abc\u202edef\u200bg"}]}"#)?.items.first)
    XCTAssertEqual(item.shownLine, #"words: abc\u{202e}def\u{200b}g"#)
    XCTAssertEqual(item.parts.map(\.text).joined(), item.shownLine)
    XCTAssertEqual(item.parts.first?.text, "words:")
  }

  func testAPlainLineIsShownUnchanged() throws {
    let item = try XCTUnwrap(
      try round(#"{"round": [{"line": "words: caf\u00e9 — “quoted”"}]}"#)?.items.first)
    XCTAssertEqual(item.shownLine, "words: café — “quoted”")
    XCTAssertEqual(item.shownLine, item.line)
  }

  /// An item's fields beyond the six the screen names are signed too, so
  /// Details lists them: `chosen` on an answer and `bound` on a decision.
  func testAnItemsOtherFieldsAreListedForDetails() throws {
    let url = try XCTUnwrap(
      Bundle.module.url(
        forResource: "round.effect.json", withExtension: nil, subdirectory: "Fixtures/round"))
    let fixture = try XCTUnwrap(Round(try Effect(json: Data(contentsOf: url))))
    XCTAssertEqual(fixture.items[0].others.map(\.key), ["chosen"])
    XCTAssertEqual(
      fixture.items[0].others.first?.value, "Keep the current rule, biometryCurrentSet.")
    XCTAssertEqual(fixture.items[1].others.map(\.key), ["bound"])
    let bound = try XCTUnwrap(fixture.items[1].others.first?.value)
    XCTAssertTrue(bound.contains("/changes/relay-reads-on-head-change/plans/20261129T2143Z.md"))
    XCTAssertTrue(bound.contains("sha256:c3e5a7c9"))
    let plain = try XCTUnwrap(
      try round(#"{"round": [{"type": "plans/answer/v1", "path": "/p", "line": "a"}]}"#)?.items
        .first)
    XCTAssertEqual(plain.others, [], "the twin with only the six fields lists nothing more")
  }

  /// Details draws each row's value as it is: the six named fields escaped
  /// once, and every other field as `Round.displayed` gives it, already
  /// escaped, so a value that spans lines keeps its line breaks.
  func testDetailsRowsKeepAMultiLineValuesLineBreaks() throws {
    let url = try XCTUnwrap(
      Bundle.module.url(
        forResource: "round.effect.json", withExtension: nil, subdirectory: "Fixtures/round"))
    let fixture = try XCTUnwrap(Round(try Effect(json: Data(contentsOf: url))))
    let rows = fixture.items[1].details
    XCTAssertEqual(rows.map(\.key), ["Board", "Path", "Digest", "bound"])
    let bound = try XCTUnwrap(rows.last?.value)
    XCTAssertTrue(bound.contains("\n"), "real line breaks")
    XCTAssertFalse(bound.contains(#"\n"#), "no literal backslash-n")
    XCTAssertTrue(bound.hasPrefix("[\n  {"))
    let odd = try XCTUnwrap(
      try round(#"{"round": [{"path": "/p\u202e", "line": "a"}]}"#)?.items.first)
    XCTAssertEqual(odd.details.map(\.value), [#"/p\u{202e}"#], "a named field escaped once")
    XCTAssertEqual(
      fixture.items[0].details.map(\.key),
      ["Board", "Path", "Digest", "Question", "chosen", "question"])
  }

  /// Board writes an answer's question path as `question_path`, so the phone
  /// reads it by name and no longer lists it among the other fields.
  func testAnAnswerItemWithAStringQuestionPathReadsItAsQuestionPath() throws {
    let url = try XCTUnwrap(
      Bundle.module.url(
        forResource: "round.effect.json", withExtension: nil, subdirectory: "Fixtures/round"))
    let fixture = try XCTUnwrap(Round(try Effect(json: Data(contentsOf: url))))
    XCTAssertEqual(fixture.items[0].questionPath, "/projects/app/questions/20261125T0040Z-7a9c")
    XCTAssertEqual(fixture.items[0].others.map(\.key), ["chosen"])
    XCTAssertNil(fixture.items[1].questionPath, "the twin: a decision names no question")
    let item = try XCTUnwrap(
      try round(
        #"{"round": [{"type": "plans/answer/v1", "question_path": "/q", "line": "a"}]}"#)?.items
        .first)
    XCTAssertEqual(item.questionPath, "/q")
    XCTAssertEqual(item.others, [])
  }

  /// A round Board wrote before it named the question's path has no
  /// `question_path`, and one that is not a string is listed with the other
  /// fields as its JSON, as any named field that is not a string is.
  func testAnItemWithoutAStringQuestionPathHasNoneAndListsANonStringOne() throws {
    let plain = try XCTUnwrap(
      try round(#"{"round": [{"type": "plans/answer/v1", "line": "a"}]}"#)?.items.first)
    XCTAssertNil(plain.questionPath)
    XCTAssertEqual(plain.others, [])
    let odd = try XCTUnwrap(
      try round(#"{"round": [{"question_path": 7, "line": "a"}]}"#)?.items.first)
    XCTAssertNil(odd.questionPath)
    XCTAssertEqual(odd.others.map(\.key), ["question_path"])
    XCTAssertEqual(odd.others.map(\.value), ["7"])
  }

  /// Details shows the question's path as "Question" where the digest's row
  /// was, and keeps the signed digest after the other fields under its key.
  /// A round with no path shows "Question digest" as before.
  func testDetailsShowTheQuestionsPathAndKeepItsDigestLast() throws {
    let digest = "sha256:" + String(repeating: "e", count: 64)
    let named = try XCTUnwrap(
      try round(
        #"{"round": [{"question": "\#(digest)", "question_path": "/q\u202e", "chosen": "c", "line": "a"}]}"#
      )?.items.first)
    XCTAssertEqual(named.details.map(\.key), ["Question", "chosen", "question"])
    XCTAssertEqual(named.details.map(\.value), [#"/q\u{202e}"#, "c", digest])
    let unnamed = try XCTUnwrap(
      try round(#"{"round": [{"question": "\#(digest)", "chosen": "c", "line": "a"}]}"#)?.items
        .first)
    XCTAssertEqual(unnamed.details.map(\.key), ["Question digest", "chosen"])
    XCTAssertEqual(unnamed.details.first?.value, digest)
  }

  func testTheIntroductionSaysWhoseRecordsTheyAre() throws {
    let answer = #"{"type": "plans/answer/v1", "line": "a"}"#
    let decision = #"{"type": "plans/decision/v1", "line": "d"}"#
    XCTAssertEqual(
      try round(#"{"round": [\#(answer), \#(answer)]}"#)?.intro,
      "These are answers you gave. Signing tells Board they are yours, so its owner checks count them."
    )
    XCTAssertEqual(
      try round(#"{"round": [\#(decision)]}"#)?.intro,
      "This is a decision you made. Signing tells Board it is yours, so its owner checks count it.")
    XCTAssertEqual(
      try round(#"{"round": [\#(answer), \#(decision)]}"#)?.intro,
      "These are answers you gave and decisions you made. Signing tells Board they are yours, so its owner checks count them."
    )
  }

  func testTheSignButtonNamesTouchIDOnATouchIDDevice() {
    XCTAssertEqual(Round.signTitle(.touchID), "Sign with Touch ID")
  }

  func testTheSignButtonNamesFaceIDOnAFaceIDDevice() {
    XCTAssertEqual(Round.signTitle(.faceID), "Sign with Face ID")
  }

  func testTheApproveButtonNamesTheBiometryAsSignDoes() {
    XCTAssertEqual(Round.buttonTitle("Approve", .touchID), "Approve with Touch ID")
    XCTAssertEqual(Round.buttonTitle("Approve", .faceID), "Approve with Face ID")
    XCTAssertEqual(Round.buttonTitle("Approve", nil), "Approve")
  }

  func testTheSignButtonNamesNoBiometryOnADeviceWithNone() {
    XCTAssertEqual(Round.signTitle(nil), "Sign")
  }
}
