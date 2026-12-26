import UIKit
import CryptoKit

import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate {
  // Cover visitor details before iOS captures the app switcher snapshot.
  private var privacyCover: UIView?

  @objc private func coverSnapshot(_ notification: Notification) {
    if let window = window, privacyCover == nil {
      let cover = UIView(frame: window.bounds)
      cover.backgroundColor = .systemBackground
      cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      cover.isUserInteractionEnabled = false
      window.addSubview(cover)
      privacyCover = cover
    }
  }

  @objc private func uncoverSnapshot(_ notification: Notification) {
    privacyCover?.removeFromSuperview()
    privacyCover = nil
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    NotificationCenter.default.addObserver(self, selector: #selector(coverSnapshot(_:)),
      name: UIApplication.willResignActiveNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(uncoverSnapshot(_:)),
      name: UIApplication.didBecomeActiveNotification, object: nil)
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
  private static let worker = DispatchQueue(label: "arenasoldout.crypto", qos: .userInitiated)

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "arenasoldout/crypto", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      worker.async {
        do {
          guard let args = call.arguments as? [String: Any] else { throw CryptoFailure.invalidInput }
          let output = try ApplePrimitives.run(call.method, rounds: args["rounds"] as? Int) { field in
            guard let value = args[field] as? FlutterStandardTypedData else {
              throw CryptoFailure.invalidInput
            }
            return value.data
          }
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

}
