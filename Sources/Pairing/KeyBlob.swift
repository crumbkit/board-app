// The file that holds the phone's wrapped key, and the one case in which it
// is replaced. The key type and how a blob decodes belong to the caller, so
// this file never touches the key itself.
import CryptoTokenKit
import Foundation

public enum KeyBlob {
  /// What decoding a stored blob gave.
  public enum Decoded<Key> {
    /// The blob is a key this device can use.
    case key(Key)
    /// The blob can never work on this device, such as one restored from a
    /// backup onto another phone. The blob is replaced.
    case unusable(any Error)
    /// The blob may work later, such as while the phone is locked. The error
    /// is thrown and the blob is left as it is.
    case transient(any Error)
  }

  /// How a failed decode is classed. The blob is unusable only when the key
  /// type itself rejected the bytes (`rejectedByKeyType`), or CryptoTokenKit
  /// raised corruptedData (code -3), which is what a Secure Enclave blob from
  /// another chip is reported to raise, and only when the phone was unlocked
  /// both before the decode and after it failed. Reading the lock state at
  /// both points means a lock and unlock during the decode cannot make a
  /// passing failure look like a rejection. Every other failure is
  /// transient. A -3 raised for a passing reason while unlocked would also
  /// replace the key; the owner accepted that cost, since otherwise a
  /// foreign blob leaves the phone unable to sign or pair again.
  /// `unlockedAfter` is read only when the rest would class the blob
  /// unusable.
  public static func failure<Key>(
    _ error: any Error, rejectedByKeyType: Bool, unlockedBefore: Bool,
    unlockedAfter: @autoclosure () -> Bool
  ) -> Decoded<Key> {
    let rejected = rejectedByKeyType || isCorruptedData(error)
    if rejected && unlockedBefore && unlockedAfter() { return .unusable(error) }
    return .transient(error)
  }

  /// Whether `error` is CryptoTokenKit's corruptedData error, code -3.
  private static func isCorruptedData(_ error: any Error) -> Bool {
    let error = error as NSError
    return error.domain == TKError.errorDomain
      && error.code == TKError.Code.corruptedData.rawValue
  }

  /// The key in `file`, or a new one from `make` when there is no blob or
  /// the blob is unusable. A new key's blob is written with complete file
  /// protection and kept out of backups, since it is useless on any other
  /// device. A read error or a transient failure is thrown and never changes
  /// the file, so a passing failure never replaces a paired key.
  public static func load<Key>(
    _ file: URL, decode: (Data) -> Decoded<Key>, make: () throws -> (key: Key, blob: Data)
  ) throws -> Key {
    if FileManager.default.fileExists(atPath: file.path) {
      switch decode(try Data(contentsOf: file)) {
      case .key(let key): return key
      case .transient(let error): throw error
      case .unusable: try FileManager.default.removeItem(at: file)
      }
    }
    let (key, blob) = try make()
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try blob.write(to: file, options: [.withoutOverwriting, .completeFileProtection])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var excluded = file
    try excluded.setResourceValues(values)
    return key
  }
}
