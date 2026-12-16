import UIKit
import CommonCrypto
import CryptoKit

import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = registrar(forPlugin: "ArenaSystemCrypto") {
      SystemCrypto.register(registrar.messenger())
    }
    if let controller = window?.rootViewController as? FlutterViewController {
      // The offline copy and scan queue never go into an iCloud or computer
      // backup (lib/offline/crypto.dart, excludeFromBackup).
      let backup = FlutterMethodChannel(
        name: "arenasoldout/backup", binaryMessenger: controller.binaryMessenger)
      backup.setMethodCallHandler { call, result in
        guard call.method == "exclude",
          let args = call.arguments as? [String: Any],
          let path = args["path"] as? String
        else {
          result(FlutterMethodNotImplemented)
          return
        }
        var url = URL(fileURLWithPath: path, isDirectory: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
          try url.setResourceValues(values)
          // true only when the mark reads back from the file system (a fresh
          // URL, no cached values): the app keeps no offline copy without it
          url.removeAllCachedResourceValues()
          let fresh = URL(fileURLWithPath: path, isDirectory: true)
          let check = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey])
          result(check.isExcludedFromBackup == true)
        } catch {
          result(FlutterError(code: "backup", message: "\(error)", details: nil))
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

private enum SystemCrypto {
  private enum Failure: Error { case invalidInput, operation }
  private static let worker = DispatchQueue(label: "arenasoldout.crypto", qos: .userInitiated)

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "arenasoldout/crypto", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      worker.async {
        do {
          let output = try run(call)
          DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: output)) }
        } catch CryptoKitError.authenticationFailure {
          DispatchQueue.main.async {
            result(FlutterError(code: "authentication", message: "Invalid tag", details: nil))
          }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "crypto", message: "System crypto failed", details: nil))
          }
        }
      }
    }
  }

  private static func run(_ call: FlutterMethodCall) throws -> Data {
    guard let args = call.arguments as? [String: Any] else { throw Failure.invalidInput }
    func bytes(_ field: String) throws -> Data {
      guard let value = args[field] as? FlutterStandardTypedData else { throw Failure.invalidInput }
      return value.data
    }
    if call.method == "derive" {
      let pin = try bytes("pin")
      let salt = try bytes("salt")
      guard pin.count == 6, salt.count == 16, let rounds = args["rounds"] as? Int,
            let count = UInt32(exactly: rounds), count > 0 else { throw Failure.invalidInput }
      var digest = [UInt8](repeating: 0, count: 32)
      let status = pin.withUnsafeBytes { (password: UnsafeRawBufferPointer) in
        salt.withUnsafeBytes { (s: UnsafeRawBufferPointer) in
          CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
            password.bindMemory(to: Int8.self).baseAddress, pin.count,
            s.bindMemory(to: UInt8.self).baseAddress, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), count, &digest, 32)
        }
      }
      guard status == kCCSuccess else { throw Failure.operation }
      return Data(digest)
    }
    let material = try bytes("key")
    guard material.count == 32 else { throw Failure.invalidInput }
    let key = SymmetricKey(data: material)
    let data = try bytes("data")
    let aad = try bytes("aad")
    switch call.method {
    case "seal":
      let nonce = try bytes("nonce")
      guard nonce.count == 12 else { throw Failure.invalidInput }
      let box = try AES.GCM.seal(data, using: key, nonce: AES.GCM.Nonce(data: nonce),
                                 authenticating: aad)
      // ASO1 stores the 12-byte nonce, ciphertext, then the 16-byte tag.
      guard let combined = box.combined else { throw Failure.operation }
      return combined
    case "open":
      guard data.count >= 28 else { throw Failure.invalidInput }
      return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: aad)
    default:
      throw Failure.invalidInput
    }
  }
}
