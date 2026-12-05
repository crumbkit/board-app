// The version every record in zone `Requests` carries, in its string field
// `v` (docs/sync.md). Both apps write "1". A record with no `v` was written
// before the field existed and reads as version 1. A record with any other
// `v` comes from a newer build, so this build neither reads nor deletes it.
import Foundation

public enum RecordVersion: Equatable, Sendable {
  /// This build can read the record.
  case readable
  /// The record's `v`, which this build cannot read.
  case unknown(String)

  /// The field that holds the version.
  public static let key = "v"
  /// The version both apps write.
  public static let written = "1"

  /// The version a record's `v` names; nil when it has none.
  public init(_ value: String?) {
    switch value {
    case nil, Self.written?: self = .readable
    case let value?: self = .unknown(value)
    }
  }

  /// The version in a record's string fields.
  public init(fields: [String: String]) { self.init(fields[Self.key]) }

  public var isReadable: Bool { self == .readable }

  /// Why a record is held, for the log, or nil when it is readable.
  public var reason: String? {
    guard case .unknown(let value) = self else { return nil }
    return "its version is “\(value)”"
  }
}

/// The records the Mac has logged as held since it launched, so it names
/// each one once per launch and not on every pass.
public struct HeldRecords: Sendable {
  private var logged: Set<String> = []

  public init() {}

  /// True the first time `name` is held for `reason`.
  public mutating func isNew(_ name: String, reason: String) -> Bool {
    logged.insert(name + "\n" + reason).inserted
  }
}
