import Cocoa
import FlutterMacOS
import Security

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "Electron"

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerKeychain(flutterViewController)

    super.awakeFromNib()
  }

  // Ключ к файлам клиента в связке ключей (lib/platform/key_vault.dart)
  private func registerKeychain(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(name: "app/keychain", binaryMessenger: controller.engine.binaryMessenger)
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "Electron Messenger Flutter",
      kSecAttrAccount as String: "storage-key",
    ]
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "read":
        var query = item
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data {
          result(FlutterStandardTypedData(bytes: data))
        } else if status == errSecItemNotFound {
          result(nil)
        } else {
          result(FlutterError(code: "keychain", message: "чтение: \(status)", details: nil))
        }
      case "write":
        guard let bytes = call.arguments as? FlutterStandardTypedData else {
          result(FlutterError(code: "keychain", message: "нет данных", details: nil))
          return
        }
        var entry = item
        entry[kSecValueData as String] = bytes.data
        let status = SecItemAdd(entry as CFDictionary, nil)
        result(status == errSecSuccess ? nil : FlutterError(code: "keychain", message: "запись: \(status)", details: nil))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
