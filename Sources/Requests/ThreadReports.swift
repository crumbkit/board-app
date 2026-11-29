// Board's `requests.threads` report, which holds the thread of every request
// with a pending version, as the per-request reports `RequestThread` reads.
// One call replaces a `requests.thread` call per pending request.
import Foundation
import SSHSig

public enum ThreadReports {
  /// The report of each pending version's thread, by the version's effect id,
  /// in the envelope `requests.thread --json` prints:
  /// `{"schema": "board/call-report/v2", "data": {"output": <thread>}}`.
  /// A version that is not pending gets no report. Throws
  /// `RequestThread.Mismatch` naming `schema`, `threads` or `versions` when
  /// the report is not one Board's `requests.threads` prints.
  public static func split(_ report: Data) throws -> [String: Data] {
    let parsed = try JSONValue.parse(report)
    guard parsed["schema"]?.string == "board/call-report/v2",
      let output = parsed["data"]?["output"]
    else { throw RequestThread.Mismatch(field: "schema") }
    guard case .array(let threads)? = output["threads"] else {
      throw RequestThread.Mismatch(field: "threads")
    }
    var reports: [String: Data] = [:]
    for thread in threads {
      guard case .array(let versions)? = thread["versions"] else {
        throw RequestThread.Mismatch(field: "versions")
      }
      let envelope = JSONValue.object([
        ("schema", .string("board/call-report/v2")), ("data", .object([("output", thread)])),
      ])
      let bytes = Data(envelope.pretty.utf8)
      for version in versions where version["pending"] == .bool(true) {
        guard let id = version["id"]?.string else {
          throw RequestThread.Mismatch(field: "versions")
        }
        reports[id] = bytes
      }
    }
    return reports
  }

  /// Whether a failed call's standard output is Board's refusal of a call it
  /// does not have: the host's `board::plugin::no_capability`, or the requests
  /// plugin's own `requests::call::unknown_capability`. Any other failure,
  /// such as a busy board, may pass on the next try.
  public static func lacksCall(_ stdout: Data) -> Bool {
    guard let refusal = try? BoardFailure(json: stdout) else { return false }
    return ["board::plugin::no_capability", "requests::call::unknown_capability"]
      .contains(refusal.code)
  }
}
