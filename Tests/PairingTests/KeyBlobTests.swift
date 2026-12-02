import CryptoTokenKit
import Foundation
import Pairing
import Testing

struct KeyBlobTests {
  /// A key that is its own blob, standing in for the phone's enclave key.
  struct FakeKey: Equatable {
    let blob: Data
  }

  /// Makes the fresh key and counts how often it was asked to.
  final class Maker {
    let fresh: Data
    var made = 0
    init(_ fresh: Data) { self.fresh = fresh }
    func make() -> (key: FakeKey, blob: Data) {
      made += 1
      return (FakeKey(blob: fresh), fresh)
    }
  }

  struct Passing: Error {}
  struct Rejected: Error {}

  let stored = Data("stored key".utf8)
  let fresh = Data("fresh key".utf8)

  @Test func a_transient_decode_failure_throws_and_leaves_the_blob_byte_for_byte() throws {
    let file = try blob(stored)
    let maker = Maker(fresh)
    #expect(throws: Passing.self) {
      try KeyBlob.load(file, decode: { _ in .transient(Passing()) }, make: maker.make)
    }
    #expect(try Data(contentsOf: file) == stored)
    #expect(maker.made == 0)
  }

  @Test func an_unusable_decode_failure_deletes_the_blob_and_writes_a_new_key() throws {
    let file = try blob(stored)
    let maker = Maker(fresh)
    let key = try KeyBlob.load(file, decode: { _ in .unusable(Rejected()) }, make: maker.make)
    #expect(key == FakeKey(blob: fresh))
    #expect(try Data(contentsOf: file) == fresh)
    #expect(maker.made == 1)
  }

  @Test func a_blob_that_decodes_is_returned_and_no_key_is_made() throws {
    let file = try blob(stored)
    let maker = Maker(fresh)
    let key = try KeyBlob.load(file, decode: { .key(FakeKey(blob: $0)) }, make: maker.make)
    #expect(key == FakeKey(blob: stored))
    #expect(try Data(contentsOf: file) == stored)
    #expect(maker.made == 0)
  }

  @Test func with_no_blob_a_key_is_made_once_and_written() throws {
    let file = try directory().appendingPathComponent("keys/secure-enclave-key")
    let maker = Maker(fresh)
    let key = try KeyBlob.load(file, decode: { .key(FakeKey(blob: $0)) }, make: maker.make)
    #expect(key == FakeKey(blob: fresh))
    #expect(try Data(contentsOf: file) == fresh)
    #expect(maker.made == 1)
  }

  @Test func a_read_error_throws_and_leaves_the_blob() throws {
    // A directory where the blob belongs exists but cannot be read as data.
    let file = try directory().appendingPathComponent("secure-enclave-key")
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
    let maker = Maker(fresh)
    #expect(throws: CocoaError.self) {
      try KeyBlob.load(file, decode: { .key(FakeKey(blob: $0)) }, make: maker.make)
    }
    #expect(try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
    #expect(maker.made == 0)
  }

  @Test func a_readable_blob_is_read_and_decoded() throws {
    let file = try blob(stored)
    var read: Data?
    let key = try KeyBlob.load(
      file,
      decode: {
        read = $0
        return .key(FakeKey(blob: $0))
      }, make: Maker(fresh).make)
    #expect(read == stored)
    #expect(key == FakeKey(blob: stored))
  }

  @Test func a_load_after_a_transient_failure_returns_the_original_key() throws {
    let file = try blob(stored)
    let maker = Maker(fresh)
    #expect(throws: Passing.self) {
      try KeyBlob.load(file, decode: { _ in .transient(Passing()) }, make: maker.make)
    }
    let key = try KeyBlob.load(file, decode: { .key(FakeKey(blob: $0)) }, make: maker.make)
    #expect(key == FakeKey(blob: stored))
    #expect(maker.made == 0)
  }

  /// The error CryptoTokenKit raises for a Secure Enclave blob this chip
  /// cannot use, reported as "corrupted objectID detected".
  let corrupted = NSError(domain: TKError.errorDomain, code: TKError.Code.corruptedData.rawValue)

  @Test func corrupted_data_from_crypto_token_kit_while_unlocked_throughout_is_unusable() {
    #expect(
      isUnusable(
        KeyBlob.failure(
          corrupted, rejectedByKeyType: false, unlockedBefore: true, unlockedAfter: true)))
  }

  @Test func corrupted_data_while_locked_before_the_decode_is_transient() {
    #expect(
      isTransient(
        KeyBlob.failure(
          corrupted, rejectedByKeyType: false, unlockedBefore: false, unlockedAfter: true)))
  }

  @Test func corrupted_data_while_locked_after_the_failure_is_transient() {
    #expect(
      isTransient(
        KeyBlob.failure(
          corrupted, rejectedByKeyType: false, unlockedBefore: true, unlockedAfter: false)))
  }

  @Test func another_crypto_token_kit_error_while_unlocked_is_transient() {
    let error = NSError(
      domain: TKError.errorDomain, code: TKError.Code.communicationError.rawValue)
    #expect(
      isTransient(
        KeyBlob.failure(
          error, rejectedByKeyType: false, unlockedBefore: true, unlockedAfter: true)))
  }

  @Test func code_minus_three_in_another_domain_while_unlocked_is_transient() {
    let error = NSError(domain: NSOSStatusErrorDomain, code: -3)
    #expect(
      isTransient(
        KeyBlob.failure(
          error, rejectedByKeyType: false, unlockedBefore: true, unlockedAfter: true)))
  }

  @Test func a_rejection_by_the_key_type_while_unlocked_throughout_is_unusable() {
    #expect(
      isUnusable(
        KeyBlob.failure(
          Rejected(), rejectedByKeyType: true, unlockedBefore: true, unlockedAfter: true)))
  }

  @Test func a_rejection_by_the_key_type_while_locked_before_the_decode_is_transient() {
    #expect(
      isTransient(
        KeyBlob.failure(
          Rejected(), rejectedByKeyType: true, unlockedBefore: false, unlockedAfter: true)))
  }

  @Test func a_rejection_by_the_key_type_while_locked_after_the_failure_is_transient() {
    #expect(
      isTransient(
        KeyBlob.failure(
          Rejected(), rejectedByKeyType: true, unlockedBefore: true, unlockedAfter: false)))
  }

  @Test func any_other_error_while_unlocked_throughout_is_transient() {
    #expect(
      isTransient(
        KeyBlob.failure(
          Passing(), rejectedByKeyType: false, unlockedBefore: true, unlockedAfter: true)))
  }

  @Test func the_second_read_is_skipped_when_the_phone_was_locked_before_the_decode() {
    var read = false
    let decoded: KeyBlob.Decoded<FakeKey> = KeyBlob.failure(
      corrupted, rejectedByKeyType: false, unlockedBefore: false,
      unlockedAfter: {
        read = true
        return true
      }())
    #expect(isTransient(decoded))
    #expect(!read)
  }

  private func isUnusable(_ decoded: KeyBlob.Decoded<FakeKey>) -> Bool {
    if case .unusable = decoded { return true }
    return false
  }

  private func isTransient(_ decoded: KeyBlob.Decoded<FakeKey>) -> Bool {
    if case .transient = decoded { return true }
    return false
  }

  private func blob(_ data: Data) throws -> URL {
    let file = try directory().appendingPathComponent("secure-enclave-key")
    try data.write(to: file)
    return file
  }

  private func directory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }
}
