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

  func testALinesLabelsAreMarkedAndItsTextIsUnchanged() throws {
    let line =
      "chose [measure-after-release]: Land it / words: a / b / blocks: /changes/x / by: person ana / asked: Why?"
    let item = try XCTUnwrap(try round(#"{"round": [{"line": "\#(line)"}]}"#)?.items.first)
    XCTAssertEqual(item.parts.map(\.text).joined(), line)
    XCTAssertEqual(
      item.parts.filter(\.isLabel).map(\.text),
      ["chose [measure-after-release]:", "words:", "blocks:", "by:", "asked:"])
    let decision = try XCTUnwrap(
      try round(#"{"round": [{"line": "decides: /c / refs: /r / urls: u / text: t"}]}"#)?.items
        .first)
    XCTAssertEqual(
      decision.parts.filter(\.isLabel).map(\.text), ["decides:", "refs:", "urls:", "text:"])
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

  func testTheSignButtonNamesNoBiometryOnADeviceWithNone() {
    XCTAssertEqual(Round.signTitle(nil), "Sign")
  }
}
