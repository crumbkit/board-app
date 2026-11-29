import Foundation
import Requests
import SSHSig
import XCTest

/// How the relay turns one `requests.threads` report into the report of each
/// pending request's thread, as `requests.thread` would print it. The
/// fixtures are real Board output. These tests do not run Board.
final class ThreadReportsTests: XCTestCase {
  static let latestID = "c35d89f0221216a257c5f866a581c5f03b0e8595835f5976f7323c3f636897b2"
  static let replacedID = "049eb3272814da0f1d406118988aa42eaf3da16161647d544d4bbad03ff1a1bf"
  static let refusedID = "fadb277e955afae58800158e3bde38e4edd6a60be0e7ea4c1a388443bfb6e9c9"
  static let tagID = "3a7c788a760cd0a7d148649d95991866d3f8121f66b100419340363176a8ea40"

  func fixture(_ name: String, in folder: String = "threads") throws -> Data {
    let url = try XCTUnwrap(
      Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/\(folder)"))
    return try Data(contentsOf: url)
  }

  func request(_ name: String, in folder: String) throws -> Request {
    Request(
      effect: try Effect(json: fixture(name, in: folder)), boardName: "owner/board",
      asked: Date(timeIntervalSince1970: 0), priorContent: nil, current: nil)
  }

  /// Proves every pending version in the report gets a report of its own,
  /// and the answered version, which is not pending, gets none.
  func testEveryPendingIDMapsToAReport() throws {
    let reports = try ThreadReports.split(fixture("threads.json"))
    XCTAssertEqual(Set(reports.keys), [Self.latestID, Self.replacedID, Self.tagID])
  }

  /// Proves each split report is one `RequestThread(report:request:)` reads
  /// for its own request, with that request's versions and replies.
  func testEachSplitReportParsesAsItsRequestsThread() throws {
    let reports = try ThreadReports.split(fixture("threads.json"))
    let cases = [
      (Self.latestID, "latest.effect.json", "thread"),
      (Self.replacedID, "replaced.effect.json", "thread"),
      (Self.tagID, "tag.effect.json", "threads"),
    ]
    for (id, name, folder) in cases {
      let request = try request(name, in: folder)
      XCTAssertEqual(request.id, id)
      let thread = try RequestThread(report: XCTUnwrap(reports[id]), request: request)
      XCTAssertTrue(thread.versions.contains { $0.id == id })
    }
    let notes = try RequestThread(
      report: XCTUnwrap(reports[Self.latestID]),
      request: request("latest.effect.json", in: "thread"))
    XCTAssertEqual(notes.versions.map(\.id), [Self.refusedID, Self.replacedID, Self.latestID])
    XCTAssertEqual(notes.replies.count, 2)
    let tag = try RequestThread(
      report: XCTUnwrap(reports[Self.tagID]), request: request("tag.effect.json", in: "threads"))
    XCTAssertEqual(tag.versions.map(\.id), [Self.tagID])
    XCTAssertEqual(tag.replies.count, 0)
  }

  /// Proves the latest id's split report holds the same thread that
  /// `requests.thread` printed for it on the same board, and parses to the
  /// same versions, answers and replies.
  func testTheLatestThreadEqualsWhatRequestsThreadPrinted() throws {
    let reports = try ThreadReports.split(fixture("threads.json"))
    let split = try JSONValue.parse(XCTUnwrap(reports[Self.latestID]))
    let single = try JSONValue.parse(fixture("thread.json"))
    XCTAssertEqual(split["schema"], .string("board/call-report/v2"))
    XCTAssertEqual(split["data"]?["output"], single["data"]?["output"])

    let request = try request("latest.effect.json", in: "thread")
    let fromSplit = try RequestThread(report: XCTUnwrap(reports[Self.latestID]), request: request)
    let fromSingle = try RequestThread(report: fixture("thread.json"), request: request)
    XCTAssertEqual(fromSplit.versions.map(\.id), fromSingle.versions.map(\.id))
    XCTAssertEqual(fromSplit.versions.map(\.answer), fromSingle.versions.map(\.answer))
    XCTAssertEqual(fromSplit.versions.map(\.isLatest), fromSingle.versions.map(\.isLatest))
    XCTAssertEqual(fromSplit.versions.map(\.replacedBy), fromSingle.versions.map(\.replacedBy))
    XCTAssertEqual(fromSplit.replies, fromSingle.replies)
  }

  /// Proves a report with another schema is refused with `schema` named, and
  /// the same report with Board's schema is admitted.
  func testAReportWithAnUnknownSchemaIsRefused() throws {
    let report = String(decoding: try fixture("threads.json"), as: UTF8.self)
    let other = report.replacingOccurrences(
      of: #""schema":"board/call-report/v2""#, with: #""schema":"board/call-report/v9""#)
    XCTAssertNotEqual(other, report)
    XCTAssertThrowsError(try ThreadReports.split(Data(other.utf8))) {
      XCTAssertEqual($0 as? RequestThread.Mismatch, RequestThread.Mismatch(field: "schema"))
    }
    XCTAssertNoThrow(try ThreadReports.split(Data(report.utf8)))
  }

  /// Proves a thread without `versions` is refused with `versions` named, and
  /// its twin with them is admitted.
  func testAThreadWithoutVersionsIsRefused() throws {
    let report = String(decoding: try fixture("threads.json"), as: UTF8.self)
    let other = report.replacingOccurrences(of: #""versions":"#, with: #""editions":"#)
    XCTAssertNotEqual(other, report)
    XCTAssertThrowsError(try ThreadReports.split(Data(other.utf8))) {
      XCTAssertEqual($0 as? RequestThread.Mismatch, RequestThread.Mismatch(field: "versions"))
    }
    XCTAssertNoThrow(try ThreadReports.split(Data(report.utf8)))
  }

  /// Proves a report whose output has no `threads` list is refused, while a
  /// report with an empty list gives an empty map.
  func testAReportWithNoThreadsGivesAnEmptyMap() throws {
    let empty = #"{"schema":"board/call-report/v2","data":{"output":{"threads":[]}}}"#
    XCTAssertEqual(try ThreadReports.split(Data(empty.utf8)).count, 0)
    let none = #"{"schema":"board/call-report/v2","data":{"output":{}}}"#
    XCTAssertThrowsError(try ThreadReports.split(Data(none.utf8))) {
      XCTAssertEqual($0 as? RequestThread.Mismatch, RequestThread.Mismatch(field: "threads"))
    }
  }

  /// Proves a Board without the call is recognised from its refusal, both as
  /// Board's host refuses it and as the requests plugin does, and that any
  /// other failure, such as a busy board, is not.
  func testABoardWithoutTheCallIsRecognisedFromItsRefusal() {
    func refusal(_ code: String) -> Data {
      Data(#"{"schema":"board/failure/v1","code":"\#(code)","message":"no"}"#.utf8)
    }
    XCTAssertTrue(ThreadReports.lacksCall(refusal("requests::call::unknown_capability")))
    XCTAssertTrue(ThreadReports.lacksCall(refusal("board::plugin::no_capability")))
    XCTAssertFalse(ThreadReports.lacksCall(refusal("board::store::busy")))
    XCTAssertFalse(ThreadReports.lacksCall(Data("not json".utf8)))
  }
}
