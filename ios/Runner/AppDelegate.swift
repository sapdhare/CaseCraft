import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets CaseCraft reminders show while the app is open.
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CaseCraftPrivacy") else { return }
    let channel = FlutterMethodChannel(name: "casecraft/privacy", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "protectLocalStorage" else { result(FlutterMethodNotImplemented); return }
      do {
        let manager = FileManager.default
        let roots = manager.urls(for: .documentDirectory, in: .userDomainMask)
        for var root in roots {
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try root.setResourceValues(values)
          let files = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
          for var file in files where file.lastPathComponent.hasPrefix("casecraft") {
            try file.setResourceValues(values)
            try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
          }
        }
        result(nil)
      } catch {
        result(FlutterError(code: "storage_protection_failed", message: "Could not protect local storage.", details: nil))
      }
    }
  }
}
