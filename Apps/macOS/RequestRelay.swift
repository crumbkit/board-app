// Shares the personal board's pending effects and their threads, and the
// agents' open questions, with the phone. It hands the phone's answers to
// `board answer` or `plans.answer`, and puts its replies in the personal
// board. The app starts it at launch and it runs until the app
// quits, whether or not the window is open. It keeps what it last did, so the
// window can show it. Board checks every signature.
import CloudKit
import Foundation
import Requests
import SSHSig

import struct Launcher.RunFailure

@MainActor
@Observable
final class RequestRelay {
  /// The requests waiting in the personal board, as the phone's inbox shows
  /// them: newest first, one per thread.
  private(set) var waiting = Inbox([])
  /// Each waiting request's thread, by id.
  private(set) var threads: [String: RequestThread] = [:]
  /// When iCloud first held each waiting request, by id.
  private(set) var sharedSince: [String: Date] = [:]
  /// When the relay last shared to iCloud, or nil before it has.
  private(set) var lastShared: Date?
  /// Why the last share failed, or nil when it worked.
  private(set) var cloudProblem: CloudProblem?
  /// Why the personal board could not be read, or nil when it could.
  private(set) var boardProblem: String?
  /// Why `plans.open` failed, or nil when it worked, so it is logged once.
  @ObservationIgnored private var questionProblem: String?

  @ObservationIgnored private let cloud = RequestCloud()
  @ObservationIgnored private var prepared = false
  /// The answers to questions Board recorded since the app launched.
  @ObservationIgnored private var recordedAnswers = RecordedAnswers()
  /// The pending requests and their threads from the last read that worked,
  /// reused while the personal board's HEAD stays the same.
  @ObservationIgnored private var requestsGate = HeadGate<[String: SharedRequest]>()
  /// The open questions from the last `plans.open` that worked, reused the
  /// same way.
  @ObservationIgnored private var questionsGate = HeadGate<[Question]>()
  /// When Board's binary had changed last when it refused `requests.threads`
  /// as a call it lacks. The relay skips that call until the binary changes.
  @ObservationIgnored private var threadsLackedAt: Date?
  /// What the last read of the pending requests could not read.
  @ObservationIgnored private var readGaps: [String] = []
  /// The transient `board answer` failures logged, by answer.
  @ObservationIgnored private var transient = TransientLog()
  /// The records left in iCloud unrun that the relay has logged since launch.
  @ObservationIgnored private var heldRecords = HeldRecords()
  private var board: URL { PersonalBoard.board }

  /// Checks the board's HEAD, then shares and answers, every 10 seconds until
  /// the app quits. It runs Board to read the board only when HEAD has
  /// changed since the last read that worked. Every commit moves HEAD,
  /// including the relay's own `board answer`, `board put` and
  /// `plans.answer`, and the `board mount update` that brings a mounted
  /// board's new questions in. A build that may not use iCloud still reads
  /// the board, so the window lists what waits, and says why it shares
  /// nothing.
  func run() async {
    while !Task.isCancelled {
      await step()
      try? await Task.sleep(for: .seconds(10))
    }
  }

  private func step() async {
    let head: String
    let read: PendingRead<SharedRequest>
    do {
      head = try await PersonalBoard.head()
      if requestsGate.needsRead(at: head) {
        // A read that throws or has a gap keeps the gate as it was, so the
        // next pass reads again. A gap's requests are still shown this pass,
        // and gaps are logged when they change. A missed effect is carried
        // from the last read that worked, or held, so it loses nothing.
        let board = try await pendingRequests()
        let last = requestsGate.value
        requestsGate.finish(at: head, board.result)
        if !board.gaps.isEmpty, board.gaps != readGaps {
          log("Board read the personal board with gaps, so it reads again: \(board.gaps)")
        }
        readGaps = board.gaps
        read = board.merged(with: last)
      } else {
        read = PendingRead(items: requestsGate.value ?? [:])
      }
      boardProblem = nil
    } catch {
      let problem = "Board could not read the personal board: \(error.localizedDescription)"
      if problem != boardProblem { log(problem) }
      boardProblem = problem
      // Nothing is shared while the board cannot be read, so the window
      // shows no list it cannot vouch for.
      waiting = Inbox([])
      threads = [:]
      return
    }
    show(read.items)
    do {
      if !prepared {
        try await cloud.prepare()
        prepared = true
      }
      let now = Date()
      sharedSince = try await cloud.share(read, now: now)
      lastShared = now
      cloudProblem = nil
      let (answers, held, deleted) = try await cloud.answers()
      try await AnswerDelivery.pass(
        answers, held: held, deleted: deleted, standing: read.standing(of:),
        run: { await self.runBoard($0, $1) },
        hold: { self.logHeld($0.name, reason: $0.reason) },
        delete: {
          self.log("Deleted the answer \($0.name), because \($0.reason)")
          try await self.cloud.delete($0)
        }, finish: { try await self.cloud.finish($0, $1) },
        stepped: { if let line = self.transient.line(for: $0, id: $1) { self.log(line) } })
      // A reply Board could not take stays in iCloud and is tried again. A
      // reply from a newer build stays in iCloud unrun.
      let replies = try await cloud.replies()
      for (name, reason) in replies.held { logHeld(name, reason: reason) }
      for reply in replies.replies where await put(reply) {
        try await cloud.finish(reply)
      }
      // A failed listing leaves the shared questions as they were, and the
      // next pass lists them again.
      if questionsGate.needsRead(at: head), let questions = await openQuestions() {
        questionsGate.finish(at: head, .success(questions))
      }
      if let questions = questionsGate.value { try await cloud.share(questions) }
      let questionAnswers = try await cloud.questionAnswers()
      for (name, reason) in questionAnswers.held { logHeld(name, reason: reason) }
      for answer in questionAnswers.answers {
        // A copy of an answer Board already recorded is deleted unrecorded,
        // so Board does not refuse it as already answered.
        if recordedAnswers.isRepeat(answer) {
          log("Dropped a repeated answer to \(answer.path)")
          try await cloud.finish(answer)
          continue
        }
        switch await record(answer) {
        case .recorded:
          recordedAnswers.remember(answer)
          try await cloud.finish(answer)
        case .refused(let failure):
          try await cloud.finish(answer, refused: QuestionRefused(answer: answer, failure: failure))
        // An answer Board neither took nor refused stays in iCloud and is
        // tried again.
        case .failed: break
        }
      }
    } catch {
      let problem = CloudProblem(error)
      // A problem is logged when it starts, not on every try.
      if problem != cloudProblem {
        log("Board could not share requests: \(error.localizedDescription)")
      }
      cloudProblem = problem
    }
  }

  /// Keeps the requests and threads the window shows. A request no longer
  /// pending loses its share time.
  private func show(_ pending: [String: SharedRequest]) {
    var requests: [Request] = []
    var threads: [String: RequestThread] = [:]
    for shared in pending.values {
      guard let request = shared.request else { continue }
      requests.append(request)
      threads[request.id] = shared.thread(for: request)
    }
    waiting = Inbox(RequestThread.latestOnly(requests, threads: threads))
    self.threads = threads
    sharedSince = sharedSince.filter { pending[$0.key] != nil }
  }

  /// The committed files under `effects/pending/`, by the id each hashes to.
  /// A file `git show` could not read or Effect could not parse, a file whose
  /// name is not its effect's id, and a request with no thread are gaps;
  /// so a Board without the requests plugin reads on every pass, as before.
  private func pendingRequests() async throws -> BoardRead<SharedRequest> {
    let root = try PersonalBoard.root()
    let names = try await PersonalBoard.git(
      root, ["ls-tree", "--name-only", "HEAD", "effects/pending/"])
    var read = BoardRead<SharedRequest>()
    var effects: [(file: String, bytes: Data, effect: Effect)] = []
    for file in names.split(separator: "\n").map(String.init) where file.hasSuffix(".json") {
      // A file that cannot be read or parsed, or whose name is not its id,
      // is missed under its name's id, so an answer to that id is held.
      guard let bytes = try? await PersonalBoard.gitData(root, ["show", "HEAD:" + file]) else {
        read.miss(effectFile: file)
        continue
      }
      let effect = try? Effect(json: bytes)
      guard read.check(effectFile: file, id: effect?.id), let effect else { continue }
      effects.append((file, bytes, effect))
    }
    let reports = effects.isEmpty ? [:] : await threads()
    for (file, bytes, effect) in effects {
      let seconds = try await PersonalBoard.git(root, ["log", "-1", "--format=%ct", "--", file])
      // The effect's own board. When it is not the personal board, its
      // commits do not move the personal board's HEAD, so the name, the old
      // version and the file at the path now, read below, can go stale until
      // the personal board next commits.
      let board = URL(fileURLWithPath: effect.board)
      var thread = reports[effect.id]
      if thread == nil { thread = await self.thread(effect.id) }
      if thread == nil { read.miss("the thread of \(effect.id)") }
      read.add(
        effect.id,
        SharedRequest(
          effect: bytes, boardName: await PersonalBoard.name(board),
          asked: Date(timeIntervalSince1970: TimeInterval(seconds.trimmed) ?? 0),
          prior: await prior(effect, in: board), current: await current(effect, in: board),
          currentContent: effect.content == nil ? await currentContent(effect, in: board) : nil,
          thread: thread))
    }
    return read
  }

  /// Every pending request's thread report from one `requests.threads` call,
  /// by effect id, or an empty map when Board could not give them. The relay
  /// then asks `requests.thread` for each request instead, as it does for an
  /// effect committed after this call read the board. A Board that refuses
  /// the call as one it lacks is not asked again until its binary changes.
  private func threads() async -> [String: Data] {
    let modified = PersonalBoard.boardModified()
    if let lacked = threadsLackedAt, lacked == modified { return [:] }
    threadsLackedAt = nil
    do {
      let report = try await PersonalBoard.run(
        board.path, ["--personal", "call", "requests.threads", "--json"])
      return try ThreadReports.split(report)
    } catch let failure as RunFailure where ThreadReports.lacksCall(failure.stdout) {
      log("This Board has no requests.threads, so the relay reads each thread on its own")
      // A binary whose time cannot be read is asked again on the next read.
      threadsLackedAt = modified
      return [:]
    } catch {
      log("requests.threads failed, so the relay reads each thread on its own: \(error)")
      return [:]
    }
  }

  private func prior(_ effect: Effect, in board: URL) async -> Data? {
    guard let prior = effect.prior, prior.allSatisfy({ $0.isASCII && $0.isHexDigit }),
      prior.count >= 7
    else {
      return nil
    }
    return try? await PersonalBoard.gitData(board, ["cat-file", "blob", prior])
  }

  /// The blob at the effect's path on HEAD, trying the path as written and
  /// then with `.json`, since a logical path leaves that out.
  private func current(_ effect: Effect, in board: URL) async -> String? {
    let file = String(effect.path.drop { $0 == "/" })
    for candidate in [file, file + ".json"] {
      if let blob = try? await PersonalBoard.git(
        board, ["rev-parse", "--verify", "-q", "HEAD:" + candidate])
      {
        return blob.trimmed
      }
    }
    return nil
  }

  /// The file at a plain action's path on HEAD, which the phone shows as what
  /// the action would use now.
  private func currentContent(_ effect: Effect, in board: URL) async -> Data? {
    let file = String(effect.path.drop { $0 == "/" })
    for candidate in [file, file + ".json"] {
      if let data = try? await PersonalBoard.gitData(board, ["show", "HEAD:" + candidate]) {
        return data
      }
    }
    return nil
  }

  /// What `board call requests.thread` prints for the effect, or nil when
  /// Board refuses, as a Board without the requests plugin does.
  private func thread(_ id: String) async -> Data? {
    try? await PersonalBoard.run(
      board.path, ["--personal", "call", "requests.thread", "--effect", id, "--json"])
  }

  /// Puts the phone's reply in the personal board as the owner. It is outside
  /// `effects/`, so it needs no signature, and it answers nothing. True when
  /// the board holds the reply, including when an earlier put stored it and
  /// Board refuses this one with `board::put::stale`.
  private func put(_ reply: PhoneReply) async -> Bool {
    do {
      _ = try await PersonalBoard.run(
        board.path, ["--personal", "put", reply.path, "--expect", "none"], input: reply.record)
      return true
    } catch let failure as RunFailure where failure.output.contains("board::put::stale") {
      return true
    } catch {
      log("board put \(reply.path) failed: \(error.localizedDescription)")
      return false
    }
  }

  /// Runs `board` in the personal board for `AnswerDelivery`, which classes
  /// the result.
  private func runBoard(_ arguments: [String], _ input: Data?) async -> AnswerDelivery.RunResult {
    do {
      _ = try await PersonalBoard.run(board.path, arguments, input: input)
      return .exited
    } catch {
      let stdout = (error as? RunFailure)?.stdout ?? Data()
      return .failed(stdout: stdout, message: error.localizedDescription)
    }
  }

  /// The open questions `plans.open` lists, each named by the board it
  /// concerns, or nil when Board could not list them, such as a Board
  /// without `plans.open`. Requests are relayed either way.
  private func openQuestions() async -> [Question]? {
    var questions: [Question]
    do {
      let report = try await PersonalBoard.run(
        board.path, ["--personal", "call", "plans.open", "--limit", "1000", "--json"])
      questions = try Question.open(report: report)
      questionProblem = nil
    } catch {
      let problem = "Board could not list open questions: \(error.localizedDescription)"
      if problem != questionProblem { log(problem) }
      questionProblem = problem
      return nil
    }
    let root = try? PersonalBoard.root()
    var names: [String: String] = [:]
    for index in questions.indices {
      let mount = questions[index].mount
      let key = mount ?? ""
      if names[key] == nil { names[key] = await boardName(mount: mount, root: root) }
      questions[index].boardName = names[key] ?? ""
    }
    return questions
  }

  /// The git remote of the mount's repository, or the personal board's when
  /// the question has no mount. A mount whose repository the Mac cannot read
  /// is named by its last segment.
  private func boardName(mount: String?, root: URL?) async -> String {
    guard let root else { return mount.map(Mount.fallbackName) ?? "" }
    guard let mount else { return await PersonalBoard.name(root) }
    guard let file = Mount.file(mount),
      let record = try? await PersonalBoard.gitData(root, ["show", "HEAD:" + file]),
      let repository = Mount.repository(record)
    else { return Mount.fallbackName(mount) }
    return await PersonalBoard.name(URL(fileURLWithPath: repository))
  }

  private enum Outcome {
    case recorded
    case refused(BoardFailure)
    case failed
  }

  /// Runs `plans.answer` with the phone's answer. Board's refusal is what it
  /// prints on stdout with `--json`.
  private func record(_ answer: QuestionAnswer) async -> Outcome {
    do {
      _ = try await PersonalBoard.run(board.path, answer.arguments)
      return .recorded
    } catch let failure as RunFailure {
      if let refusal = try? BoardFailure(json: failure.stdout), refusal.isFinal {
        log("Board refused the answer to \(answer.path): \(refusal.code)")
        return .refused(refusal)
      }
      log("plans.answer \(answer.path) failed: \(failure.localizedDescription)")
      return .failed
    } catch {
      log("plans.answer \(answer.path) failed: \(error.localizedDescription)")
      return .failed
    }
  }

  /// Logs a record left in iCloud unrun, once per launch for each reason.
  private func logHeld(_ name: String, reason: String) {
    guard heldRecords.isNew(name, reason: reason) else { return }
    log("Left the record \(name) in iCloud unrun, because \(reason)")
  }

  private func log(_ message: String) {
    FileHandle.standardError.write(Data("Board: \(message)\n".utf8))
  }
}

/// Why the relay could not share, as the window words it.
struct CloudProblem: Equatable {
  /// What went wrong, in one sentence.
  let message: String
  /// What the owner can do about it, when the relay knows.
  let advice: String?

  init(_ error: Error) {
    if let error = error as? CKError, error.code == .notAuthenticated {
      message = "This Mac is not signed in to iCloud."
      advice =
        "Sign in with the same Apple Account as your iPhone, and Board shares again within 10 seconds."
    } else {
      message = error.localizedDescription
      advice = nil
    }
  }
}
