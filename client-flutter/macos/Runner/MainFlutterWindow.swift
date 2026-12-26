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
    // Как у клиента на Electron: окно 1100×720 без видимой шапки, цвет фона — цвет приложения
    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.minSize = NSSize(width: 1000, height: 700)
    // Иначе macOS возвращает размер прошлого запуска
    self.isRestorable = false
    self.setFrameAutosaveName("")
    self.setContentSize(NSSize(width: 1100, height: 720))
    self.center()
    self.backgroundColor = NSColor(name: nil) { look in
      look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 0x10 / 255, green: 0x16 / 255, blue: 0x1D / 255, alpha: 1)
        : NSColor(srgbRed: 0xEC / 255, green: 0xE9 / 255, blue: 0xE4 / 255, alpha: 1)
    }
    // Светофор спрятан, пока мышь не у верхнего края (setupMacTitlebar в main.js)
    showTrafficLights(false)
    NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
      if let self = self, event.window === self {
        let fromTop = self.frame.height - event.locationInWindow.y
        self.showTrafficLights(fromTop < (self.trafficLightsShown ? 28 : 6))
      }
      return event
    }
    self.acceptsMouseMovedEvents = true
    // Пока полоса шапки видна, за неё окно перетаскивается
    NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
      if let self = self, event.window === self, self.trafficLightsShown, self.frame.height - event.locationInWindow.y < 28,
        event.locationInWindow.x > 80
      {
        self.performDrag(with: event)
        return nil
      }
      return event
    }
    windowChannel = FlutterMethodChannel(name: "app/window", binaryMessenger: flutterViewController.engine.binaryMessenger)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerKeychain(flutterViewController)

    super.awakeFromNib()
  }

  private var trafficLightsShown = true
  private var windowChannel: FlutterMethodChannel?

  private func showTrafficLights(_ show: Bool) {
    if show == trafficLightsShown { return }
    trafficLightsShown = show
    for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
      standardWindowButton(kind)?.isHidden = !show
    }
    windowChannel?.invokeMethod("titlebar", arguments: show)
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
