// Where board-sign keeps the Mac's Secure Enclave key: Board's config folder.
// attention-sign, the signer before it, kept the key in attention's folder,
// so board-sign moves that key on its first run and leaves a symlink behind,
// and the old attention-sign signs with the same key.
import Foundation

nonisolated struct KeyFile {
  let home: URL

  /// Runs after the key has its second name at Board's path and before the
  /// link is made beside the old key. Tests use it to look at that step and
  /// to make the step fail; board-sign leaves it nil.
  var beforeLink: (() throws -> Void)? = nil

  /// `~/.config/board/secure-enclave-key`.
  var current: URL { home.appendingPathComponent(".config/board/secure-enclave-key") }

  /// `~/.config/attention/secure-enclave-key`, attention-sign's path.
  var attention: URL { home.appendingPathComponent(".config/attention/secure-enclave-key") }

  enum Located: Equatable, Sendable {
    /// The key is at this path.
    case found(URL)
    /// No key exists; one may be made at this path.
    case none(URL)
    /// The key stays at attention-sign's path, because moving it failed.
    case unmoved(URL, problem: String)
  }

  /// Finds the key, first moving attention-sign's key to Board's path when
  /// only that one exists. A key already at Board's path is used as it is,
  /// whatever attention's path holds. Nothing is made here.
  ///
  /// The move never leaves attention's path without a key, so the old
  /// attention-sign never makes a new one, even if board-sign stops half way.
  /// It gives the key a second name at Board's path with a hard link, makes
  /// a symlink to that name beside attention's key, and renames the symlink
  /// over attention's path in one step. When the symlink cannot be made or
  /// renamed, the second name goes, and the key stays where it was.
  func locate() -> Located {
    let manager = FileManager.default
    guard !manager.fileExists(atPath: current.path) else { return .found(current) }
    guard manager.fileExists(atPath: attention.path) else { return .none(current) }
    do {
      try manager.createDirectory(
        at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.linkItem(at: attention, to: current)
    } catch {
      return .unmoved(
        attention,
        problem:
          "could not move the key to \(current.path), so it stays at \(attention.path): \(error.localizedDescription)"
      )
    }
    let link = attention.deletingLastPathComponent()
      .appendingPathComponent(".\(attention.lastPathComponent).\(UUID().uuidString)")
    do {
      try beforeLink?()
      try manager.createSymbolicLink(at: link, withDestinationURL: current)
      guard unsafe rename(link.path, attention.path) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
    } catch {
      // Attention's path still holds the key itself. The temporary link may
      // never have been made, and one left behind is a hidden file that
      // names no key of its own, so its removal's error is ignored. A
      // failed removal of the second name leaves the same key under both
      // names, which the next run uses.
      try? manager.removeItem(at: link)
      let problem = error.localizedDescription
      do {
        try manager.removeItem(at: current)
      } catch {
        return .unmoved(
          attention,
          problem:
            "could not leave a link at \(attention.path), and could not remove the copy at \(current.path): \(problem); \(error.localizedDescription)"
        )
      }
      return .unmoved(
        attention,
        problem: "could not leave a link at \(attention.path), so the key stays there: \(problem)")
    }
    return .found(current)
  }
}
