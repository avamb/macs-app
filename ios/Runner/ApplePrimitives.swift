import Foundation
import CommonCrypto
import CryptoKit

enum CryptoFailure: Error { case invalidInput, operation }

enum ApplePrimitives {
  static func run(_ method: String, rounds: Int?,
                  bytes: (String) throws -> Data) throws -> Data {
    if method == "derive" {
      let pin = try bytes("pin")
      let salt = try bytes("salt")
      guard pin.count == 6, salt.count == 16, let rounds = rounds,
            let count = UInt32(exactly: rounds), count > 0 else { throw CryptoFailure.invalidInput }
      var digest = [UInt8](repeating: 0, count: 32)
      let status = pin.withUnsafeBytes { (password: UnsafeRawBufferPointer) in
        salt.withUnsafeBytes { (s: UnsafeRawBufferPointer) in
          CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
            password.bindMemory(to: Int8.self).baseAddress, pin.count,
            s.bindMemory(to: UInt8.self).baseAddress, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), count, &digest, 32)
        }
      }
      guard status == kCCSuccess else { throw CryptoFailure.operation }
      return Data(digest)
    }
    let material = try bytes("key")
    guard material.count == 32 else { throw CryptoFailure.invalidInput }
    let key = SymmetricKey(data: material)
    let data = try bytes("data")
    let aad = try bytes("aad")
    switch method {
    case "seal":
      let nonce = try bytes("nonce")
      guard nonce.count == 12 else { throw CryptoFailure.invalidInput }
      let box = try AES.GCM.seal(data, using: key, nonce: AES.GCM.Nonce(data: nonce),
                                 authenticating: aad)
      // ASO1 stores the 12-byte nonce, ciphertext, then the 16-byte tag.
      guard let combined = box.combined else { throw CryptoFailure.operation }
      return combined
    case "open":
      guard data.count >= 28 else { throw CryptoFailure.invalidInput }
      return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: aad)
    default:
      throw CryptoFailure.invalidInput
    }
  }
}
