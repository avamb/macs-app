import Foundation
import CryptoKit

// Independent vectors shared with test/apple_crypto_test.dart. Never linked into Runner.
let plain = Data("arena".utf8)
var fields: [String: Data] = [
  "key": Data((0..<32).map { UInt8($0) }),
  "nonce": Data((0..<12).map { UInt8($0) }),
  "salt": Data((0..<16).map { UInt8($0) }),
  "pin": Data("012345".utf8),
  "aad": Data("arena-offline-v1|o1|s1".utf8),
  "data": plain
]
func run(_ method: String) throws -> Data {
  try ApplePrimitives.run(method, rounds: 310000) { fields[$0]! }
}
let digest = try run("derive")
precondition(digest.base64EncodedString() == "NDdwDUa1DgvqpUBt8ITsvBJvy0pvZ4jI8TPgNL9wyos=")
let sealed = try run("seal")
precondition(sealed.base64EncodedString() == "AAECAwQFBgcICQoLJnCzdaQDUTXGJ3OoaOOqYp/5+CbE")
fields["data"] = sealed
let opened = try run("open")
precondition(opened == plain)
fields["aad"] = Data("arena-offline-queue-v1|o1|s1".utf8)
do {
  _ = try run("open")
  fatalError("Cross-file authentication unexpectedly succeeded")
} catch CryptoKitError.authenticationFailure {}
print("Apple crypto compatibility checks passed")
