import Requests
import XCTest

/// When the relay reads the personal board again: only when its HEAD differs
/// from the HEAD of the last read that worked. These tests do not run git or
/// Board.
final class HeadGateTests: XCTestCase {
  struct Failed: Error {}

  /// Proves a gate that has never seen a read asks for one, and holds no
  /// value to reuse.
  func testAnEmptyGateReads() {
    let gate = HeadGate<Int>()
    XCTAssertTrue(gate.needsRead(at: "aaa"))
    XCTAssertNil(gate.value)
    XCTAssertNil(gate.head)
  }

  /// Proves the same HEAD after a read that worked needs no read, and the
  /// gate keeps that read's value.
  func testTheSameHeadAfterASuccessfulReadDoesNotRead() {
    var gate = HeadGate<Int>()
    gate.finish(at: "aaa", .success(7))
    XCTAssertFalse(gate.needsRead(at: "aaa"))
    XCTAssertEqual(gate.value, 7)
    XCTAssertEqual(gate.head, "aaa")
  }

  /// Proves a new HEAD asks for a read, and the read that works there
  /// replaces the value and the HEAD.
  func testANewHeadReads() {
    var gate = HeadGate<Int>()
    gate.finish(at: "aaa", .success(7))
    XCTAssertTrue(gate.needsRead(at: "bbb"))
    gate.finish(at: "bbb", .success(8))
    XCTAssertFalse(gate.needsRead(at: "bbb"))
    XCTAssertTrue(gate.needsRead(at: "aaa"))
    XCTAssertEqual(gate.value, 8)
  }

  /// Proves a read that failed keeps the old HEAD and value, so the next pass
  /// at the new HEAD reads again, and its twin at the old HEAD does not.
  func testAFailedReadKeepsTheOldHead() {
    var gate = HeadGate<Int>()
    gate.finish(at: "aaa", .success(7))
    gate.finish(at: "bbb", .failure(Failed()))
    XCTAssertTrue(gate.needsRead(at: "bbb"))
    XCTAssertFalse(gate.needsRead(at: "aaa"))
    XCTAssertEqual(gate.head, "aaa")
    XCTAssertEqual(gate.value, 7)
  }

  /// Proves a failed first read leaves the gate empty, so it reads again.
  func testAFailedFirstReadLeavesTheGateEmpty() {
    var gate = HeadGate<Int>()
    gate.finish(at: "aaa", .failure(Failed()))
    XCTAssertTrue(gate.needsRead(at: "aaa"))
    XCTAssertNil(gate.value)
  }
}
