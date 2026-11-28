// Board's allowed signers file: pairing adds and removes a paired device's
// line, the install sheet's signing step writes this Mac's own line, and the
// window reads back the devices it admits. Board still checks orders against
// attention's older file for one more release, so pairing and removal clear
// a device's lines there too, and the window lists them. Every other line
// stays as it was.
import Foundation
import Pairing
import SSHSig

enum SignersFiles {
  static let board = home(".config/board/allowed_signers")
  static let attention = home(".config/attention/allowed_signers")

  /// The line `pair` would write, for the sheet's Details.
  static func lines(_ device: Device, scope: Scope) -> [(URL, String)] {
    AllowedSigners.boardLine(device, scope: scope).map { [(board, $0)] } ?? []
  }

  /// Writes the device's one line, or removes it when the owner ticked
  /// nothing, and removes its lines from attention's file.
  static func pair(_ device: Device, scope: Scope) throws {
    try AllowedSignersFile.pair(device, scope: scope, board: board, attention: attention)
  }

  /// Removes the device's lines from both files.
  static func remove(_ id: String) throws {
    try AllowedSignersFile.unpair(id, board: board, attention: attention)
  }

  /// The devices the files admit, and why attention's older file could not
  /// be read, when it could not. A missing file admits none. Board's file
  /// must read; an unreadable older file still lists Board's devices.
  static func paired() throws -> (devices: [PairedDevice], problem: String?) {
    let listing = try PairedDevice.read(board: board, attention: attention)
    return (
      listing.devices,
      listing.attentionProblem.map {
        "Board could not read \(shown(attention)), so a phone whose order line is only there is not shown: \($0.localizedDescription)"
      }
    )
  }

  /// Writes this Mac's own line, replacing any line with its key, and
  /// returns the other lines it kept.
  static func addMac(_ line: String, key: Data) throws -> MacLine.Kept {
    try AllowedSignersFile.setOwn(board, key: key, line: line)
  }

  /// The file's text, or "" when it is missing.
  static func read(_ file: URL) throws -> String {
    do {
      return try String(contentsOf: file, encoding: .utf8)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return ""
    }
  }

  /// `~/…` for a file in the home directory, as the window shows it.
  static func shown(_ file: URL) -> String {
    file.path.replacingOccurrences(of: NSHomeDirectory(), with: "~", options: .anchored)
  }

  private static func home(_ path: String) -> URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(path)
  }
}
