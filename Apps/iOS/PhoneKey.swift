// The phone's Secure Enclave key. Signing with it needs Face ID or Touch ID,
// whichever the device has, and the key cannot leave this phone: the stored blob is useless on any other chip.
import CryptoKit
import Foundation
import LocalAuthentication
import Pairing
import Requests
import SSHSig
import UIKit

enum PhoneKey {
  private static var file: URL {
    URL.applicationSupportDirectory.appendingPathComponent("secure-enclave-key")
  }

  /// The key, made on first use. Only a blob that this chip cannot use, such
  /// as one restored from a backup onto another phone, is replaced by a new
  /// key, which the owner then pairs again. Any other failure is thrown and
  /// leaves the blob, so a passing failure never replaces a paired key.
  static func load() throws -> SecureEnclave.P256.Signing.PrivateKey {
    try KeyBlob.load(file, decode: decode) {
      let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access())
      return (key, key.dataRepresentation)
    }
  }

  /// The stored blob as a key, or why it is not one. CryptoKit's
  /// documentation does not say which error a blob from another chip raises;
  /// reports say it is CryptoTokenKit's corruptedData, code -3. A
  /// `CryptoKitError` or that error, while the phone is unlocked before the
  /// decode and after it fails, makes the blob unusable. Every other error,
  /// and any error while the phone is locked at either point, is transient:
  /// a Security framework error such as errSecInteractionNotAllowed, a
  /// LocalAuthentication error, or an error of a type not named here.
  /// `KeyBlob.failure` holds the rule.
  private static func decode(_ blob: Data) -> KeyBlob.Decoded<SecureEnclave.P256.Signing.PrivateKey>
  {
    let unlockedBefore = isProtectedDataAvailable
    do {
      return .key(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob))
    } catch {
      return KeyBlob.failure(
        error, rejectedByKeyType: error is CryptoKitError, unlockedBefore: unlockedBefore,
        unlockedAfter: isProtectedDataAvailable)
    }
  }

  /// Whether the phone is unlocked, so files with complete protection can be
  /// read. UIApplication belongs to the main actor and `load` also runs off
  /// it, so off the main thread the flag is read with `DispatchQueue.main.sync`,
  /// which blocks until the main queue runs it. Never block the main thread
  /// waiting on `load`, `publicKey`, `proof` or `approve`, such as with a
  /// semaphore or a synchronous wrapper around a task: the main queue could
  /// then never run the read, and the app would deadlock. Call them from the
  /// main thread directly or await them.
  private static var isProtectedDataAvailable: Bool {
    if Thread.isMainThread {
      return MainActor.assumeIsolated { UIApplication.shared.isProtectedDataAvailable }
    }
    return DispatchQueue.main.sync {
      MainActor.assumeIsolated { UIApplication.shared.isProtectedDataAvailable }
    }
  }

  /// Who may use the key: the owner, by the biometry enrolled when it was made.
  private static func access() throws -> SecAccessControl {
    var error: Unmanaged<CFError>?
    guard
      let access = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet],
        &error)
    else {
      guard let error else {
        preconditionFailure("SecAccessControlCreateWithFlags returned nil and set no error")
      }
      throw error.takeRetainedValue() as Error
    }
    return access
  }

  /// The armored SSH signature of the effect's approval statement, in the
  /// namespace Board checks it in.
  static func approve(_ effect: Effect) async throws -> String {
    let key = try load()
    let signer = try await unlocked(key, reason: "approve what you just read")
    return try sign(
      message: Data(effect.approval.utf8), x963: key.publicKey.x963Representation,
      namespace: Approval.effect.namespace
    ) { try signer.signature(for: $0).rawRepresentation }
  }

  /// The key's public half, as the X9.63 bytes pairing reveals.
  static func publicKey() throws -> Data { try load().publicKey.x963Representation }

  /// The raw r‖s signature of a pairing transcript, which proves to the Mac
  /// that this phone holds the key it revealed as `x963`. It throws when the
  /// key changed since then, since the Mac would refuse a proof by another key.
  static func proof(for transcript: Data, revealed x963: Data) async throws -> Data {
    let key = try load()
    guard key.publicKey.x963Representation == x963 else { throw KeyChanged() }
    let signer = try await unlocked(key, reason: "prove this iPhone holds its new Board key")
    return try signer.signature(for: transcript).rawRepresentation
  }

  struct KeyChanged: LocalizedError {
    var errorDescription: String? { "This iPhone's key changed while it paired. Pair again." }
  }

  /// `key` with the owner's biometry checked, so it signs without asking
  /// again. A cancel is LocalAuthentication's own error.
  private static func unlocked(_ key: SecureEnclave.P256.Signing.PrivateKey, reason: String)
    async throws -> SecureEnclave.P256.Signing.PrivateKey
  {
    let context = LAContext()
    _ = try await context.evaluateAccessControl(
      access(), operation: .useKeySign, localizedReason: reason)
    return try SecureEnclave.P256.Signing.PrivateKey(
      dataRepresentation: key.dataRepresentation, authenticationContext: context)
  }

  /// Whether this device has a Secure Enclave to hold the key.
  static var isAvailable: Bool { SecureEnclave.isAvailable }

  /// Whether `error` came from the biometry check.
  static func isBiometryError(_ error: Error) -> Bool { error is LAError }

  /// The biometry this device signs with, read once from LocalAuthentication.
  static let biometry: Biometry = {
    let context = LAContext()
    _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    switch context.biometryType {
    case .touchID: return .touchID
    case .opticID: return .opticID
    // biometryType is set once canEvaluatePolicy returns, even when it fails
    // because nothing is enrolled. Only a device without the hardware reports
    // none; it is named as Face ID, and signing fails with LocalAuthentication's
    // own message.
    default: return .faceID
    }
  }()

  /// Whether `error` is the owner or the system cancelling biometry, which
  /// needs no message.
  static func isCancel(_ error: Error) -> Bool {
    let error = error as NSError
    return error.domain == LAErrorDomain
      && [LAError.userCancel, .appCancel, .systemCancel].map(\.rawValue).contains(error.code)
  }

  /// The id this phone pairs under. It stays the same across pairings, so
  /// pairing again replaces the phone's line instead of adding another.
  static var deviceID: String {
    if let id = UserDefaults.standard.string(forKey: "deviceID") { return id }
    let id = UUID().uuidString
    UserDefaults.standard.set(id, forKey: "deviceID")
    return id
  }
}
