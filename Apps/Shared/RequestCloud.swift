// Pending effects, their threads, answers and replies, and the agents' open
// questions and their answers, in the owner's private iCloud database, zone
// `Requests` (docs/sync.md). The Mac shares what waits in the personal board;
// the phone reads it and writes answers and replies; the Mac hands each
// answer to `board answer` or `plans.answer` and each reply to `board put`,
// and removes the records.
import CloudKit
import Foundation
import Requests
import SSHSig

/// A pending effect as the Mac shares it, with what the phone needs to show it.
struct SharedRequest: Sendable {
  /// The `board/effect/v1` record's bytes, from which the phone builds what it
  /// shows and what it signs.
  let effect: Data
  /// The board's git remote, such as `owner/board`.
  let boardName: String
  /// When the pending effect was committed.
  let asked: Date
  /// The bytes of the blob a put replaces, when the Mac could read it.
  let prior: Data?
  /// The blob at the effect's path now, or nil when there is no file there.
  let current: String?
  /// For a plain action, the file at its path now, which the action would use.
  var currentContent: Data? = nil
  /// What `board call requests.thread --json` printed for the effect, or nil
  /// when the Mac could not read the thread.
  var thread: Data? = nil

  /// The effect, or nil when the bytes are not one. A request whose effect
  /// does not hash to its record's name is never shown.
  var parsed: Effect? { try? Effect(json: effect) }

  /// The prior blob, only when git would give it the id the effect names, so
  /// the zone cannot show the owner some other old version.
  var verifiedPrior: Data? {
    guard let prior, let named = parsed?.prior?.lowercased(), named.count >= 7,
      gitBlobID(prior).hasPrefix(named)
    else { return nil }
    return prior
  }

  /// The request as the screens show it, or nil when the effect does not parse.
  var request: Request? {
    parsed.map {
      Request(
        effect: $0, boardName: boardName, asked: asked, priorContent: verifiedPrior,
        current: current, currentContent: currentContent)
    }
  }

  /// The request's thread, or a thread of the request alone when the Mac
  /// shared none or it does not describe this request.
  func thread(for request: Request) -> RequestThread {
    thread.flatMap { try? RequestThread(report: $0, request: request) }
      ?? RequestThread(request: request)
  }
}

struct RequestCloud: Sendable {
  /// Made on first use, so a build without iCloud starts and each call throws
  /// CloudUnavailable.
  private var database: CKDatabase { get throws { try boardDatabase() } }
  private let zone = CKRecordZone.ID(zoneName: "Requests")
  /// The record the Mac rewrites each time it shares, so the phone can say how
  /// old its list is.
  private let sharedName = "mac"
  /// The copy of the zone this value and its copies share, so each read asks
  /// only for the changes since the last.
  private let reader = ZoneReader()

  func prepare() async throws {
    _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zone)], deleting: [])
  }

  /// Every record in the zone, by name, after reading the changes since the
  /// last read.
  private func all() async throws -> [String: CKRecord] {
    try await reader.records(database: database, zone: zone)
  }

  /// Saves and deletes each record on its own, so one record CloudKit refuses
  /// does not hold back the others, then throws the first refusal.
  private func modify(saving: [CKRecord], deleting: [CKRecord.ID]) async throws {
    let results = try await database.modifyRecords(
      saving: saving, deleting: deleting, savePolicy: .allKeys, atomically: false)
    for result in results.saveResults.values { _ = try result.get() }
    for result in results.deleteResults.values {
      do { try result.get() } catch let error as CKError where error.code == .unknownItem {}
    }
  }

  /// Makes the zone hold exactly the read's requests, by effect id, and stamps
  /// the time. A held request, one the Mac's read missed, keeps its record.
  /// A request whose current blob is unchanged is not saved again. The effect
  /// and prior blob travel as assets, since a record holds at most 1 MB.
  /// Returns when the zone first held each request: its record's creation
  /// time, or `now` for a request new to the zone.
  func share(_ read: PendingRead<SharedRequest>, now: Date) async throws -> [String: Date] {
    let existing = try await all()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func asset(_ data: Data?, _ name: String) throws -> CKAsset? {
      guard let data else { return nil }
      let file = folder.appendingPathComponent(name)
      try data.write(to: file)
      return CKAsset(fileURL: file)
    }
    var saving: [CKRecord] = []
    for (id, request) in read.items {
      let threadBlob = request.thread.map(gitBlobID)
      if let record = existing[id], record["current"] as? String == request.current,
        record["threadBlob"] as? String == threadBlob
      {
        continue
      }
      let record = CKRecord(recordType: "Request", recordID: name(id))
      record["effect"] = try asset(request.effect, id + ".effect")
      record["board"] = request.boardName
      record["asked"] = request.asked
      record["prior"] = try asset(request.prior, id + ".prior")
      record["current"] = request.current
      record["currentContent"] = try asset(request.currentContent, id + ".current")
      record["thread"] = try asset(request.thread, id + ".thread")
      record["threadBlob"] = threadBlob
      record[RecordVersion.key] = RecordVersion.written
      saving.append(record)
    }
    let shared = CKRecord(recordType: "Shared", recordID: name(sharedName))
    shared["at"] = now
    shared[RecordVersion.key] = RecordVersion.written
    saving.append(shared)
    let stale = existing.values.filter { $0.recordType == "Request" }
      .map(\.recordID).filter { !read.keeps($0.recordName) }
    try await modify(saving: saving, deleting: stale)
    return read.items.keys.reduce(into: [:]) { created, id in
      created[id] = existing[id]?.creationDate ?? now
    }
  }

  /// Every answer the phone wrote, whether or not its request is still
  /// shared, and each `Answer` record `RequestAnswer(name:fields:)` refuses,
  /// split into those to hold and those to delete.
  func answers() async throws -> (
    answers: [RequestAnswer], held: [RequestAnswer.Unreadable],
    deleted: [RequestAnswer.Unreadable]
  ) {
    var answers: [RequestAnswer] = []
    var refused: [RequestAnswer.Unreadable] = []
    for record in try await all().values where record.recordType == "Answer" {
      do {
        answers.append(try RequestAnswer(name: record.recordID.recordName, fields: strings(record)))
      } catch { refused.append(error) }
    }
    return (
      answers, refused.filter { $0.disposition == .hold },
      refused.filter { $0.disposition == .delete }
    )
  }

  /// Removes the records `action` names, in the calls and order
  /// `Action.deletions(of:)` gives: the request before its answer, and the
  /// answer only once the request delete worked. Deleting the answer when its
  /// request is gone means an old answer never reaches a later request with
  /// the same id.
  func finish(_ id: String, _ action: AnswerDelivery.Action) async throws {
    for names in action.deletions(of: id) {
      try await modify(saving: [], deleting: names.map(name))
    }
  }

  func delete(_ unreadable: RequestAnswer.Unreadable) async throws {
    try await modify(saving: [], deleting: [name(unreadable.name)])
  }

  /// The requests the Mac shared, by effect id, and when it last shared.
  /// Each request is checked against its record's name, so a record cannot
  /// show one effect and be answered as another.
  func requests() async throws -> (requests: [String: SharedRequest], shared: Date?) {
    let records = try await all()
    return (requests(in: records), shared(in: records))
  }

  /// The requests, questions, refusals and `Answer` names from one zone read.
  func inbox() async throws -> (
    requests: [String: SharedRequest], shared: Date?, questions: [Question],
    refusals: [QuestionRefused], answers: Set<String>
  ) {
    let records = try await all()
    let answers = records.values.filter { $0.recordType == "Answer" }.map(\.recordID.recordName)
    return (
      requests(in: records), shared(in: records), questions(in: records), refusals(in: records),
      Set(answers)
    )
  }

  private func requests(in records: [String: CKRecord]) -> [String: SharedRequest] {
    var requests: [String: SharedRequest] = [:]
    func read(_ value: Any?) -> Data? {
      (value as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
    }
    for record in records.values where record.recordType == "Request" {
      guard RecordVersion(record[RecordVersion.key] as? String).isReadable,
        let effect = read(record["effect"]), let board = record["board"] as? String,
        let asked = record["asked"] as? Date
      else { continue }
      let request = SharedRequest(
        effect: effect, boardName: board, asked: asked, prior: read(record["prior"]),
        current: record["current"] as? String, currentContent: read(record["currentContent"]),
        thread: read(record["thread"]))
      guard let parsed = request.parsed, parsed.id == record.recordID.recordName else { continue }
      requests[parsed.id] = request
    }
    return requests
  }

  /// When the Mac last shared, from its `Shared` record, or nil when this
  /// build cannot read its version.
  private func shared(in records: [String: CKRecord]) -> Date? {
    guard let record = records[sharedName],
      RecordVersion(record[RecordVersion.key] as? String).isReadable
    else { return nil }
    return record["at"] as? Date
  }

  func answer(_ answer: RequestAnswer) async throws {
    let record = CKRecord(recordType: "Answer", recordID: name(answer.name))
    for (key, value) in answer.fields { record[key] = value }
    try await modify(saving: [record], deleting: [])
  }

  /// Sends a reply for the Mac to put in the personal board.
  func reply(_ reply: PhoneReply) async throws {
    let record = CKRecord(recordType: "Reply", recordID: name(reply.name))
    for (key, value) in reply.fields { record[key] = value }
    try await modify(saving: [record], deleting: [])
  }

  /// Every reply the phone wrote, and the reasons each `Reply` with a
  /// version this build cannot read is left in place, by name. A record
  /// whose name is not the one its fields give is left out.
  func replies() async throws -> (replies: [PhoneReply], held: [String: String]) {
    let records = try await all()
    let replies = records.values.compactMap { record -> PhoneReply? in
      guard record.recordType == "Reply" else { return nil }
      return PhoneReply(name: record.recordID.recordName, fields: strings(record))
    }
    return (replies, held("Reply", in: records))
  }

  /// Removes a reply once the Mac has tried to put it.
  func finish(_ reply: PhoneReply) async throws {
    try await modify(saving: [], deleting: [name(reply.name)])
  }

  // MARK: Questions

  /// Makes the zone hold exactly `questions`, each as a `Question` named by
  /// its id. A question whose fields are unchanged is not saved again.
  func share(_ questions: [Question]) async throws {
    let existing = try await all()
    var saving: [CKRecord] = []
    for question in questions {
      let fields = question.fields
      if let record = existing[question.id], record.recordType == "Question",
        Set(record.allKeys()).union(fields.keys).allSatisfy({
          record[$0] as? String == fields[$0]
        })
      {
        continue
      }
      let record = CKRecord(recordType: "Question", recordID: name(question.id))
      for (key, value) in fields { record[key] = value }
      saving.append(record)
    }
    let listed = Set(questions.map(\.id))
    let stale = existing.values.filter { $0.recordType == "Question" }
      .map(\.recordID).filter { !listed.contains($0.recordName) }
    guard !saving.isEmpty || !stale.isEmpty else { return }
    try await modify(saving: saving, deleting: stale)
  }

  /// The questions the Mac shared. A record not named by its path is left out.
  func questions() async throws -> [Question] {
    questions(in: try await all())
  }

  private func questions(in records: [String: CKRecord]) -> [Question] {
    records.values.compactMap { record in
      guard record.recordType == "Question" else { return nil }
      return Question(name: record.recordID.recordName, fields: strings(record))
    }
  }

  /// Sends the owner's answer to a question for the Mac to record.
  func answer(_ answer: QuestionAnswer) async throws {
    let record = CKRecord(recordType: "QuestionAnswer", recordID: name(answer.name))
    for (key, value) in answer.fields { record[key] = value }
    try await modify(saving: [record], deleting: [])
  }

  /// Every answer to a question the phone wrote, whether or not the question
  /// is still shared, and the reasons each one with a version this build
  /// cannot read is left in place, by name.
  func questionAnswers() async throws -> (answers: [QuestionAnswer], held: [String: String]) {
    let records = try await all()
    let answers = records.values.compactMap { record -> QuestionAnswer? in
      guard record.recordType == "QuestionAnswer" else { return nil }
      return QuestionAnswer(name: record.recordID.recordName, fields: strings(record))
    }
    return (answers, held("QuestionAnswer", in: records))
  }

  /// The records of `type` whose version this build cannot read, each with
  /// the reason, by name.
  private func held(_ type: String, in records: [String: CKRecord]) -> [String: String] {
    records.values.reduce(into: [:]) { held, record in
      guard record.recordType == type,
        let reason = RecordVersion(record[RecordVersion.key] as? String).reason
      else { return }
      held[record.recordID.recordName] = reason
    }
  }

  /// Removes an answer once Board recorded it, or once Board refused it, in
  /// which case the refusal is saved in the same call for the phone to show.
  func finish(_ answer: QuestionAnswer, refused: QuestionRefused? = nil) async throws {
    var saving: [CKRecord] = []
    if let refused {
      let record = CKRecord(recordType: "QuestionRefused", recordID: name(refused.name))
      for (key, value) in refused.fields { record[key] = value }
      saving.append(record)
    }
    try await modify(saving: saving, deleting: [name(answer.name)])
  }

  /// Board's refusals of answers sent from the phone.
  func refusals() async throws -> [QuestionRefused] {
    refusals(in: try await all())
  }

  private func refusals(in records: [String: CKRecord]) -> [QuestionRefused] {
    records.values.compactMap { record in
      guard record.recordType == "QuestionRefused" else { return nil }
      return QuestionRefused(name: record.recordID.recordName, fields: strings(record))
    }
  }

  /// Removes a refusal once the phone has shown it.
  func finish(_ refused: QuestionRefused) async throws {
    try await modify(saving: [], deleting: [name(refused.name)])
  }

  /// A record's string fields.
  private func strings(_ record: CKRecord) -> [String: String] {
    record.allKeys().reduce(into: [:]) { fields, key in fields[key] = record[key] as? String }
  }

  private func name(_ name: String) -> CKRecord.ID {
    CKRecord.ID(recordName: name, zoneID: zone)
  }
}

/// Holds the copy of zone `Requests` and reads it one read at a time. A read
/// that starts while another is in flight waits for it, so two reads never
/// apply batches in turn with each other.
private actor ZoneReader {
  private var copy = ZoneCopy<CKRecord, CKServerChangeToken>()
  /// The read in flight or last finished, which the next read waits for.
  private var last: Task<Void, Never>?
  /// Where the copy keeps its records' assets. CloudKit may remove the files
  /// it downloads once a read is over, so each asset is copied here when its
  /// record arrives.
  private let assets = FileManager.default.temporaryDirectory.appendingPathComponent(
    "Requests-" + UUID().uuidString)

  /// The zone's records, by name, after reading the changes since the last
  /// read. An expired token, or a zone that is gone, starts the copy again.
  func records(database: CKDatabase, zone: CKRecordZone.ID) async throws -> [String: CKRecord] {
    let previous = last
    let read = Task { () async throws -> [String: CKRecord] in
      await previous?.value
      return try await self.read(database: database, zone: zone)
    }
    last = Task { _ = try? await read.value }
    return try await read.value
  }

  private func read(database: CKDatabase, zone: CKRecordZone.ID) async throws -> [String: CKRecord]
  {
    // The copy is read into a local value and stored back whether or not the
    // read throws, so the batches applied before a failure are kept.
    var copy = self.copy
    defer { self.copy = copy }
    let assets = self.assets
    try await copy.read(
      changes: { token in
        let changes = try await database.recordZoneChanges(inZoneWith: zone, since: token)
        var modified: [String: CKRecord] = [:]
        for result in changes.modificationResultsByID.values {
          if let record = try? result.get().record {
            ZoneReader.keepAssets(of: record, in: assets)
            modified[record.recordID.recordName] = record
          }
        }
        for deletion in changes.deletions {
          try? FileManager.default.removeItem(at: folder(deletion.recordID.recordName, in: assets))
        }
        return .init(
          modified: modified, deleted: changes.deletions.map(\.recordID.recordName),
          token: changes.changeToken, moreComing: changes.moreComing)
      },
      isExpired: { error in
        guard let error = error as? CKError else { return false }
        return [.changeTokenExpired, .zoneNotFound, .userDeletedZone].contains(error.code)
      })
    return copy.records
  }

  /// Copies each of the record's assets into the record's own folder and
  /// points the record at the copy. An asset that cannot be copied is left
  /// as CloudKit gave it.
  private static func keepAssets(of record: CKRecord, in assets: URL) {
    let folder = folder(record.recordID.recordName, in: assets)
    for key in record.allKeys() {
      guard let source = (record[key] as? CKAsset)?.fileURL else { continue }
      let file = folder.appendingPathComponent(key)
      do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: source, to: file)
        record[key] = CKAsset(fileURL: file)
      } catch {}
    }
  }
}

/// The folder that holds one record's assets. The name is percent-encoded,
/// since a record's name may hold a `/`.
private func folder(_ name: String, in assets: URL) -> URL {
  assets.appendingPathComponent(
    name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? name)
}
