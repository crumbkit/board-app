import Requests
import XCTest

/// The version every record in zone `Requests` carries in its string field
/// `v`, and the log that names a held record once. These tests do not run
/// CloudKit.
final class RecordVersionTests: XCTestCase {
  /// Proves a record with no `v`, as builds before the field wrote, and a
  /// record with `v` "1" are readable.
  func testNoVersionAndVersionOneAreReadable() {
    XCTAssertEqual(RecordVersion(nil), .readable)
    XCTAssertEqual(RecordVersion("1"), .readable)
    XCTAssertTrue(RecordVersion(fields: [:]).isReadable)
    XCTAssertTrue(RecordVersion(fields: ["v": "1"]).isReadable)
  }

  /// Proves the twin: any other `v`, including an empty one, is not readable,
  /// and keeps the value for the log.
  func testAnyOtherVersionIsNotReadable() {
    for value in ["2", "", "x"] {
      XCTAssertEqual(RecordVersion(value), .unknown(value))
      XCTAssertFalse(RecordVersion(fields: ["v": value]).isReadable)
    }
  }

  /// Proves both apps write version 1 under the key `v`.
  func testBuildsWriteVersionOne() {
    XCTAssertEqual(RecordVersion.key, "v")
    XCTAssertEqual(RecordVersion.written, "1")
    XCTAssertEqual(RecordVersion(RecordVersion.written), .readable)
  }

  /// Proves a held record is logged the first time it is seen with a reason,
  /// and not again while the app runs.
  func testAHeldRecordIsLoggedOnce() {
    var log = HeldRecords()
    XCTAssertTrue(log.isNew("answer-a", reason: "its version is 2"))
    XCTAssertFalse(log.isNew("answer-a", reason: "its version is 2"))
    XCTAssertTrue(log.isNew("answer-b", reason: "its version is 2"))
    XCTAssertTrue(log.isNew("answer-a", reason: "its answer is “withdraw”"))
  }
}
