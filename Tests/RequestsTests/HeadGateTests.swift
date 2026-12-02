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

  // MARK: Incomplete reads

  /// Proves a read in which one item could not be read, such as an effect
  /// whose `git show` failed or a request whose thread neither call gave,
  /// counts as failed: the gate keeps the HEAD and value from before, so the
  /// next pass reads again. The items it did read are still there to show.
  func testAReadWithAGapKeepsTheOldHead() {
    var gate = HeadGate<[String: Int]>()
    gate.finish(at: "aaa", .success(["one": 1]))
    var read = BoardRead<Int>()
    read.add("one", 1)
    read.add("two", 2)
    read.miss("the thread of two")
    gate.finish(at: "bbb", read.result)
    XCTAssertTrue(gate.needsRead(at: "bbb"))
    XCTAssertEqual(gate.head, "aaa")
    XCTAssertEqual(gate.value, ["one": 1])
    XCTAssertEqual(read.items, ["one": 1, "two": 2])
    XCTAssertEqual(read.gaps, ["the thread of two"])
    XCTAssertThrowsError(try read.result.get()) {
      XCTAssertEqual($0 as? BoardRead<Int>.Incomplete, .init(gaps: ["the thread of two"]))
    }
  }

  /// Proves the twin: a read with no gap counts as one that worked, so the
  /// gate keeps its items and HEAD and the same HEAD does not read again.
  func testACompleteReadMovesTheGate() {
    var gate = HeadGate<[String: Int]>()
    gate.finish(at: "aaa", .success(["one": 1]))
    var read = BoardRead<Int>()
    read.add("one", 1)
    read.add("two", 2)
    gate.finish(at: "bbb", read.result)
    XCTAssertFalse(gate.needsRead(at: "bbb"))
    XCTAssertEqual(gate.head, "bbb")
    XCTAssertEqual(gate.value, ["one": 1, "two": 2])
    XCTAssertEqual(read.gaps, [])
  }

  // MARK: Missed effects

  /// Proves an effect the read missed is carried from the last read that
  /// worked, so the relay neither deletes its Request record nor treats its
  /// answer as one with no request.
  func testAMissedEffectWithAnEarlierRequestIsCarriedOver() {
    var read = BoardRead<Int>()
    read.add("one", 1)
    read.miss(effect: "two")
    XCTAssertEqual(read.missedEffects, ["two"])
    XCTAssertEqual(read.gaps, ["effects/pending/two.json"])
    let merged = read.merged(with: ["one": 10, "two": 20])
    XCTAssertEqual(merged.items, ["one": 1, "two": 20])
    XCTAssertEqual(merged.held, [])
    XCTAssertEqual(merged.standing(of: "two"), .pending)
  }

  /// Proves a missed effect with no earlier request is held for the pass:
  /// it is not an item, but it is not counted as gone either.
  func testAMissedEffectWithNoEarlierRequestIsHeld() {
    var read = BoardRead<Int>()
    read.add("one", 1)
    read.miss(effect: "two")
    let merged = read.merged(with: ["one": 10])
    XCTAssertEqual(merged.items, ["one": 1])
    XCTAssertEqual(merged.held, ["two"])
    XCTAssertEqual(merged.standing(of: "two"), .held)
    XCTAssertEqual(read.merged(with: nil).held, ["two"])
  }

  /// Proves the twin: a read with no missed effect keeps its own items only,
  /// and an id the last read had is no longer pending.
  func testAReadWithNoMissedEffectStandsForTheFullList() {
    var read = BoardRead<Int>()
    read.add("one", 1)
    read.miss("the thread of one")
    let merged = read.merged(with: ["one": 10, "two": 20])
    XCTAssertEqual(merged.items, ["one": 1])
    XCTAssertEqual(merged.held, [])
    XCTAssertEqual(merged.standing(of: "two"), .notPending)
    XCTAssertEqual(merged.standing(of: "one"), .pending)
  }

  /// Proves a held effect's Request record is kept: `share` deletes no
  /// record the read missed.
  func testAHeldEffectKeepsItsRequestRecord() {
    var read = BoardRead<Int>()
    read.add("one", 1)
    read.miss(effect: "two")
    let merged = read.merged(with: nil)
    XCTAssertTrue(merged.keeps("one"))
    XCTAssertTrue(merged.keeps("two"))
  }

  /// Proves the twin: a record that a read with no gap for it does not list
  /// is not kept, so `share` deletes it.
  func testARecordAbsentFromACleanReadIsNotKept() {
    var read = BoardRead<Int>()
    read.add("one", 1)
    let merged = read.merged(with: ["two": 2])
    XCTAssertFalse(merged.keeps("two"))
    XCTAssertTrue(merged.keeps("one"))
  }

  // MARK: Effect files

  /// Proves an effect file whose bytes could not be parsed is missed under
  /// the id its name claims, so an answer to that id is held, not deleted
  /// unrun as not pending.
  func testAnEffectFileThatCannotBeParsedIsHeld() {
    var read = BoardRead<Int>()
    XCTAssertFalse(read.check(effectFile: "effects/pending/two.json", id: nil))
    XCTAssertEqual(read.missedEffects, ["two"])
    XCTAssertEqual(read.gaps, ["effects/pending/two.json"])
    XCTAssertEqual(read.merged(with: nil).standing(of: "two"), .held)
  }

  /// Proves an effect file whose name is not its effect's id is missed under
  /// the id its name claims, and is not listed under either id.
  func testAnEffectFileNamedForAnotherIdIsHeld() {
    var read = BoardRead<Int>()
    XCTAssertFalse(read.check(effectFile: "effects/pending/two.json", id: "three"))
    XCTAssertEqual(read.missedEffects, ["two"])
    let merged = read.merged(with: nil)
    XCTAssertEqual(merged.standing(of: "two"), .held)
    XCTAssertEqual(merged.standing(of: "three"), .notPending)
  }

  /// Proves the twin: a file named by the id its bytes hash to is admitted,
  /// and the read records no gap for it.
  func testAnEffectFileNamedForItsIdIsAdmitted() {
    var read = BoardRead<Int>()
    XCTAssertTrue(read.check(effectFile: "effects/pending/two.json", id: "two"))
    XCTAssertEqual(read.missedEffects, [])
    XCTAssertEqual(read.gaps, [])
  }

  /// Proves a file `git show` could not read is missed under its name's id.
  func testAnUnreadEffectFileIsMissedUnderItsName() {
    var read = BoardRead<Int>()
    read.miss(effectFile: "effects/pending/two.json")
    XCTAssertEqual(read.missedEffects, ["two"])
    XCTAssertEqual(read.gaps, ["effects/pending/two.json"])
  }
}
