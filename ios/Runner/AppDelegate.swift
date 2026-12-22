import Flutter
import UIKit
import Security
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate {
  private var pendingPick: FlutterResult?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "course_helper/assistant", binaryMessenger: controller.binaryMessenger)
      channel.setMethodCallHandler { [weak self] call, reply in
        guard let self = self else {
          reply(FlutterError(code: "unavailable", message: nil, details: nil))
          return
        }
        switch call.method {
        case "pick":
          self.pick(reply)
        case "read":
          self.readKey(reply)
        case "write":
          guard let value = call.arguments as? String else {
            reply(FlutterError(code: "invalid", message: nil, details: nil))
            return
          }
          self.writeKey(value, reply)
        default:
          reply(FlutterMethodNotImplemented)
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private var keyQuery: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Bundle.main.bundleIdentifier! + ".assistant",
      kSecAttrAccount as String: "deepseek"
    ]
  }

  private func readKey(_ reply: FlutterResult) {
    var query = keyQuery
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      reply("")
    } else if status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) {
      reply(value)
    } else {
      reply(FlutterError(code: "storage", message: "无法读取钥匙串", details: nil))
    }
  }

  private func writeKey(_ value: String, _ reply: FlutterResult) {
    let query = keyQuery
    var status: OSStatus
    if value.isEmpty {
      status = SecItemDelete(query as CFDictionary)
      if status == errSecItemNotFound { status = errSecSuccess }
    } else {
      let attrs: [String: Any] = [
        kSecValueData as String: Data(value.utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      ]
      status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
      if status == errSecItemNotFound {
        let item = query.merging(attrs) { _, new in new }
        status = SecItemAdd(item as CFDictionary, nil)
      }
    }
    if status == errSecSuccess {
      reply(nil)
    } else {
      reply(FlutterError(code: "storage", message: "无法写入钥匙串", details: nil))
    }
  }

  private func pick(_ reply: @escaping FlutterResult) {
    guard pendingPick == nil, let presenter = window?.rootViewController,
          presenter.presentedViewController == nil else {
      reply(FlutterError(code: "busy", message: nil, details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: [.commaSeparatedText, .plainText], asCopy: true)
    pendingPick = reply
    picker.delegate = self
    picker.modalPresentationStyle = .fullScreen
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let reply = pendingPick
    pendingPick = nil
    reply?(nil)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    guard let reply = pendingPick else { return }
    pendingPick = nil
    guard let url = urls.first else { reply(nil); return }
    do {
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      let limit = 1024 * 1024
      let data = try file.read(upToCount: limit + 1) ?? Data()
      guard data.count <= limit, let csv = String(data: data, encoding: .utf8) else {
        reply(FlutterError(code: "invalid_csv", message: nil, details: nil))
        return
      }
      reply(csv)
    } catch {
      reply(FlutterError(code: "file", message: "读取课表失败", details: nil))
    }
  }
}
