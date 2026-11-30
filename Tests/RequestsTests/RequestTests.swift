import Foundation
import Requests
import SSHSig
import XCTest

/// The inbox and the request screen word each request from its record alone.
/// These tests pin the wording the signed-off designs show for a task, a
/// control and a review, and the order and board counts of the inbox. They do
/// not check how the screens lay the words out.
final class RequestTests: XCTestCase {
  static func request(
    _ fields: String, board: String = "owner/board", asked: TimeInterval = 0,
    prior: String? = nil, current: String? = nil
  ) throws -> Request {
    let json = #"{"$type": "board/effect/v1", "board": "/Users/ana/Code/board", "#
    return Request(
      effect: try Effect(json: Data((json + fields + "}").utf8)), boardName: board,
      asked: Date(timeIntervalSince1970: asked), priorContent: prior.map { Data($0.utf8) },
      current: current)
  }

  static let task = #"""
    "plugin": "tasks", "op": "put", "path": "/tasks/write-the-release-notes.md",
    "prior": "aaaa", "text": "---\n$type: \"tasks/task/v2\"\ntitle: \"Write the release notes\"\n---\n\nBody\n"
    """#
  static let control = #"""
    "plugin": "controls", "op": "put", "path": "/controls/board-app/docs-map-budget",
    "prior": "bbbb", "record": {"$type": "controls/control/v1", "rule": {"max": 450}}
    """#
  static let review =
    #""plugin": "review", "op": "review.post", "path": "/reviews/fix-sync/report""#

  func testATaskIsNamedByItsTitleAndWordedAsAChange() throws {
    let task = try Self.request(Self.task)
    XCTAssertEqual(task.name, "Write the release notes")
    XCTAssertEqual(task.heading, "Change a Task")
    XCTAssertEqual(task.sentence, "tasks wants to change this task")
  }

  func testARecordWithNoTitleIsNamedByItsFileNameInWords() throws {
    let control = try Self.request(Self.control)
    XCTAssertEqual(control.name, "Docs map budget")
    XCTAssertEqual(control.heading, "Change a Control")
    XCTAssertEqual(control.sentence, "controls wants to change this control")
  }

  func testAPlainActionIsNamedByItsPathAndWordedByItsOp() throws {
    let review = try Self.request(Self.review)
    XCTAssertEqual(review.name, "fix-sync report")
    XCTAssertEqual(review.heading, "Post a Review")
    XCTAssertEqual(review.sentence, "review asks to post it")
    XCTAssertFalse(review.isStale)
  }

  func testAPutWithNoPriorAddsAFile() throws {
    let note = try Self.request(
      #""plugin": "notes", "op": "put", "path": "/notes/v1.2-a-b.md", "text": "x""#)
    XCTAssertEqual(note.heading, "Add a File")
    XCTAssertEqual(note.sentence, "notes wants to add this file")
    XCTAssertEqual(note.name, "V1.2 a b")
    XCTAssertFalse(note.isStale)
    XCTAssertTrue(
      try Self.request(#""plugin": "notes", "op": "put", "path": "/n", "text": "x""#, current: "cc")
        .isStale, "a file appeared where the put adds one")
  }

  func testAPutIsStaleOnlyWhenTheBlobThereIsNotTheOneItReplaces() throws {
    XCTAssertFalse(try Self.request(Self.task, prior: "x", current: "AAAA").isStale)
    XCTAssertTrue(try Self.request(Self.task, prior: "x", current: "cccc").isStale)
    XCTAssertTrue(try Self.request(Self.task, prior: "x", current: nil).isStale)
    XCTAssertTrue(try Self.request(Self.task, current: "aaaa").isPriorMissing)
    XCTAssertFalse(try Self.request(Self.task, prior: "x", current: "aaaa").isPriorMissing)
  }

  func testTheInboxListsNewestFirstAndCountsEachBoard() throws {
    let inbox = Inbox([
      try Self.request(Self.task, asked: 1),
      try Self.request(Self.review, board: "crumbkit/board", asked: 3),
      try Self.request(Self.control, asked: 2),
    ])
    XCTAssertEqual(inbox.requests.map(\.plugin), ["review", "controls", "tasks"])
    XCTAssertEqual(inbox.boards.map(\.name), ["crumbkit/board", "owner/board"])
    XCTAssertEqual(inbox.boards.map(\.count), [1, 2])
    XCTAssertEqual(inbox.requests(in: "crumbkit/board").map(\.plugin), ["review"])
    XCTAssertEqual(inbox.requests(in: nil).count, 3)
  }

  func testARowSaysTheTimeTodayYesterdayOrTheDate() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.locale = Locale(identifier: "en_GB")
    let now = Date(timeIntervalSince1970: 1_793_300_000)  // 29 Oct 2026, 18:53 UTC
    XCTAssertEqual(askedLabel(now.addingTimeInterval(-60), now: now, calendar: calendar), "18:52")
    XCTAssertEqual(
      askedLabel(now.addingTimeInterval(-86_400), now: now, calendar: calendar), "Yesterday")
    XCTAssertEqual(
      askedLabel(now.addingTimeInterval(-5 * 86_400), now: now, calendar: calendar), "24 Oct 2026")
  }

  func testARemovalIsWordedFromTheRecordItRemoves() throws {
    let removal = try Self.request(
      #""plugin": "tasks", "op": "rm", "path": "/tasks/a.md""#,
      prior: "---\n$type: \"tasks/task/v2\"\ntitle: \"Old task\"\n---\n")
    XCTAssertEqual(removal.heading, "Remove a Task")
    XCTAssertEqual(removal.sentence, "tasks wants to remove this task")
    XCTAssertEqual(removal.name, "Old task")
  }

  func testAnActionOfAPluralPluginIsHeadedByOneThing() throws {
    let close = try Self.request(#""plugin": "tasks", "op": "tasks.close", "path": "/tasks/a""#)
    XCTAssertEqual(close.heading, "Close a Task")
    XCTAssertEqual(close.sentence, "tasks asks to close it")
  }

  func testRequestsAskedTogetherKeepOneOrder() throws {
    let a = try Self.request(Self.task, asked: 5)
    let b = try Self.request(Self.control, asked: 5)
    XCTAssertEqual(Inbox([a, b]).requests.map(\.id), Inbox([b, a]).requests.map(\.id))
  }

  func testARemovalIsStaleWhenTheFileChangedAfterItWasAsked() throws {
    let rm = #""plugin": "tasks", "op": "rm", "path": "/tasks/a.md", "prior": "aaaa""#
    XCTAssertFalse(try Self.request(rm, current: "aaaa").isStale)
    XCTAssertTrue(try Self.request(rm, current: "bbbb").isStale)
  }

  static func round(_ items: String) -> String {
    #""plugin": "changes", "op": "changes.round", "path": "/rounds/0123456789abcdef", "#
      + #""record": {"round": ["# + items + "]}"
  }

  static let answer = #"{"type": "plans/answer/v1", "line": "chose [a]: Yes / by: person ana"}"#
  static let decision = #"{"type": "plans/decision/v1", "line": "decides: /changes/x / text: Go"}"#

  func testARoundIsHeadedAndWordedByWhatItCounts() throws {
    let one = try Self.request(Self.round(Self.decision))
    XCTAssertEqual(one.name, "Sign 1 decision")
    XCTAssertEqual(one.heading, "Sign 1 Decision")
    XCTAssertEqual(one.sentence, "changes asks you to sign 1 decision")
    let two = try Self.request(Self.round(Self.answer + "," + Self.answer))
    XCTAssertEqual(two.name, "Sign 2 answers")
    XCTAssertEqual(two.heading, "Sign 2 Answers")
    XCTAssertEqual(two.sentence, "changes asks you to sign 2 answers")
    let both = try Self.request(Self.round(Self.answer + "," + Self.decision))
    XCTAssertEqual(both.name, "Sign 2 answers and decisions")
    XCTAssertEqual(both.heading, "Sign 2 Answers and Decisions")
    XCTAssertEqual(both.sentence, "changes asks you to sign 2 answers and decisions")
  }

  func testAnUnreadableRoundCannotBeSignedAndItsReadableTwinCan() throws {
    let unreadable = try Self.request(Self.round(#"{"type": "plans/answer/v1"}"#))
    XCTAssertTrue(unreadable.isRound)
    XCTAssertNil(unreadable.round)
    XCTAssertFalse(unreadable.isSignable)
    XCTAssertEqual(unreadable.name, "Sign a round")
    XCTAssertEqual(unreadable.heading, "Sign a Round")
    XCTAssertEqual(unreadable.sentence, "changes asks you to sign a round")
    let readable = try Self.request(Self.round(Self.answer))
    XCTAssertNotNil(readable.round)
    XCTAssertTrue(readable.isSignable)
    XCTAssertTrue(try Self.request(Self.review).isSignable, "a request that is not a round")
  }

  func testAnActionShowingARecordSaysTheApprovalCoversExactlyThatContent() throws {
    let approve = try Self.request(
      #""plugin": "changes", "op": "changes.approve", "path": "/changes/x/approvals/1", "#
        + #""record": {"change": "/changes/x", "plan_title": "Install sheet signs"}"#)
    XCTAssertEqual(
      approve.limits,
      "Approving covers exactly this content. If it changes, changes has to ask again.")
    XCTAssertEqual(approve.heading, "Approve a Plan")
    XCTAssertEqual(approve.name, "Install sheet signs")
    XCTAssertEqual(approve.sentence, "changes asks you to approve this plan")
    XCTAssertEqual(approve.shownFields?.map(\.key), ["change", "plan_title"])
    XCTAssertNil(try Self.request(Self.review).shownFields, "a plain action shows no record")
    let agree = try Self.request(
      #""plugin": "artifacts", "op": "artifacts.agree", "path": "/artifacts/3h5c", "#
        + #""record": {"$type": "artifacts/artifact/v1", "shows": "Mockup"}"#)
    XCTAssertEqual(agree.heading, "Agree an Artifact")
    XCTAssertEqual(agree.sentence, "artifacts asks you to agree this artifact")
    let text = try Self.request(
      #""plugin": "github", "op": "boundary.override", "path": "/crossings/ab", "text": "x""#)
    XCTAssertEqual(
      text.limits, "Approving covers exactly this content. If it changes, github has to ask again.")
  }

  static func action(_ content: String) throws -> Request {
    try request(#""plugin": "x", "op": "x.do", "path": "/a/b", "# + content)
  }

  /// A record that is not an object with fields has no rows, so the card
  /// shows its JSON instead, and is never empty.
  func testAScalarArrayOrEmptyRecordIsShownAsItsJSON() throws {
    XCTAssertEqual(try Self.action(#""record": "hi""#).shownJSON, #""hi""#)
    XCTAssertEqual(try Self.action(#""record": 7"#).shownJSON, "7")
    XCTAssertEqual(try Self.action(#""record": [1, 2]"#).shownJSON, "[\n  1,\n  2\n]")
    XCTAssertEqual(try Self.action(#""record": {}"#).shownJSON, "{}")
    XCTAssertEqual(
      try Self.action(#""record": "a\u202eb""#).shownJSON, #""a\u{202e}b""#, "escaped as signed")
  }

  func testAnObjectRecordIsShownAsFieldsAndNotAsJSON() throws {
    let request = try Self.action(#""record": {"a": "b"}"#)
    XCTAssertNil(request.shownJSON)
    XCTAssertEqual(request.shownFields?.map(\.key), ["a"])
  }

  /// An action's text is shown line by line as the statement shows it.
  func testAnActionsTextIsShownEscapedAndPlainTextUnchanged() throws {
    XCTAssertEqual(
      try Self.action(#""text": "one\u202e\ntwo\u200b""#).shownText, "one\\u{202e}\ntwo\\u{200b}")
    XCTAssertEqual(try Self.action(#""text": "one\ntwo""#).shownText, "one\ntwo")
    XCTAssertNil(try Self.action(#""record": 1"#).shownText)
  }

  /// A round and an action that shows content open on the sign screen,
  /// which has no thread and no reply field; anything else opens its thread.
  /// A round, readable or not, and a plan approval open on the sign screen;
  /// every other request, including other actions that show content, opens
  /// its thread.
  func testARoundOrAPlanApprovalOpensAloneAndOthersOpenTheirThread() throws {
    XCTAssertTrue(try Self.request(Self.round(Self.answer)).opensAlone)
    XCTAssertTrue(try Self.request(Self.round(#"{"type": "x"}"#)).opensAlone, "unreadable round")
    XCTAssertTrue(
      try Self.request(
        #""plugin": "changes", "op": "changes.approve", "path": "/c/a", "record": {"a": "b"}"#
      ).opensAlone)
    XCTAssertFalse(try Self.action(#""record": {"a": "b"}"#).opensAlone, "another record action")
    XCTAssertFalse(try Self.action(#""text": "t""#).opensAlone, "a text action")
    XCTAssertFalse(try Self.request(Self.review).opensAlone, "a plain action")
    XCTAssertFalse(try Self.request(Self.task).opensAlone, "a put")
  }

  /// The screen draws nothing from the effect raw: a format character in
  /// the op, the plugin or the path shows escaped, as the statement shows it.
  func testWordsMadeFromTheEffectShowFormatCharactersEscaped() throws {
    let odd = try Self.request(
      #""plugin": "re\u202eview", "op": "review.po\u200bst", "path": "/reviews/fix\u202e/report""#)
    XCTAssertEqual(odd.plugin, #"re\u{202e}view"#)
    XCTAssertEqual(odd.heading, #"Po\u{200b}st a Re\u{202e}view"#)
    XCTAssertEqual(odd.sentence, #"re\u{202e}view asks to po\u{200b}st it"#)
    XCTAssertEqual(odd.name, #"fix\u{202e} report"#)
    XCTAssertEqual(odd.target, "report")
    let plain = try Self.request(Self.review)
    XCTAssertEqual(plain.heading, "Post a Review", "the plain twin is unchanged")
    XCTAssertEqual(plain.name, "fix-sync report")
  }

  func testAPlainActionWithNoContentKeepsSayingItNamesTheTarget() throws {
    let review = try Self.request(Self.review)
    XCTAssertEqual(
      review.limits,
      "Your approval names the report, not its words. If the report changes, review can post the new words."
    )
    XCTAssertEqual(review.allows, "Approving lets review post from this report whenever it runs.")
  }
}
