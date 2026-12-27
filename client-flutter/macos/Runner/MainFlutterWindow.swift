import AVFoundation
import Cocoa
import FlutterMacOS
import Security
import desktop_multi_window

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
    mainCallWindow = CallWindowChannel(flutterViewController, sub: false)

    // Окна звонка — отдельные экземпляры Flutter (lib/calls): плагины регистрируются в них заново
    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { controller in
      RegisterGeneratedPlugins(registry: controller)
      CallWindowChannel.keep.append(CallWindowChannel(controller, sub: true))
    }

    super.awakeFromNib()
  }

  private var mainCallWindow: CallWindowChannel?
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

// Настройка окон звонка (lib/calls) и доступ к микрофону, камере и записи экрана — как в client/main.js
final class CallWindowChannel: NSObject, NSWindowDelegate {
  static var keep: [CallWindowChannel] = []

  private weak var controller: FlutterViewController?
  private let channel: FlutterMethodChannel
  private var placed = false
  private let share = ShareOverlay()

  init(_ controller: FlutterViewController, sub: Bool) {
    self.controller = controller
    channel = FlutterMethodChannel(name: "app/callwin", binaryMessenger: controller.engine.binaryMessenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result, sub: sub) }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    channel.invokeMethod("closeRequested", arguments: nil)
    return false
  }

  private func state(_ kind: String) -> String {
    if kind == "screen" { return CGPreflightScreenCaptureAccess() ? "granted" : "not-determined" }
    switch AVCaptureDevice.authorizationStatus(for: kind == "camera" ? .video : .audio) {
    case .authorized: return "granted"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "not-determined"
    @unknown default: return "unknown"
    }
  }

  private func access(_ kind: String, _ done: @escaping (Bool) -> Void) {
    if state(kind) == "granted" { return done(true) }
    if kind == "screen" { return done(CGRequestScreenCaptureAccess()) }
    AVCaptureDevice.requestAccess(for: kind == "camera" ? .video : .audio) { ok in DispatchQueue.main.async { done(ok) } }
  }

  private func openSettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(url) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult, sub: Bool) {
    let args = call.arguments as? [String: Any] ?? [:]
    let kind = args["kind"] as? String ?? "microphone"
    switch call.method {
    case "mediaStatus":
      result(["microphone": state("microphone"), "camera": state("camera"), "screen": state("screen")])
    case "mediaGranted":
      result(state(kind) == "granted")
    case "mediaAccess":
      access(kind) { result($0) }
    case "mediaAsk":
      let pane = kind == "screen" ? "ScreenCapture" : kind == "camera" ? "Camera" : "Microphone"
      if state(kind) == "not-determined" && kind != "screen" {
        access(kind) { _ in result(["status": self.state(kind), "opened": false]) }
      } else if state(kind) != "granted" {
        if kind == "screen" && CGRequestScreenCaptureAccess() { return result(["status": "granted", "opened": false]) }
        openSettings(pane)
        result(["status": state(kind), "opened": true])
      } else {
        result(["status": "granted", "opened": false])
      }
    default:
      guard sub, let window = controller?.view.window else { return result(FlutterMethodNotImplemented) }
      handleWindow(window, call.method, args, result)
    }
  }

  private func handleWindow(_ window: NSWindow, _ method: String, _ args: [String: Any], _ result: FlutterResult) {
    switch method {
    case "shareStart":
      guard let bytes = args["pill"] as? FlutterStandardTypedData else { return result(nil) }
      let scale = args["scale"] as? Double ?? 2
      let button = NSRect(x: args["bx"] as? Double ?? 0, y: args["by"] as? Double ?? 0, width: args["bw"] as? Double ?? 0, height: args["bh"] as? Double ?? 0)
      guard let image = ShareOverlay.image(bytes.data, args["width"] as? Int ?? 0, args["height"] as? Int ?? 0, scale) else { return result(nil) }
      result(share.start(window: args["window"] as? Bool ?? false, id: UInt32(args["id"] as? String ?? "") ?? 0, pillImage: image, button: button) { [weak self] in
        self?.channel.invokeMethod("shareStop", arguments: nil)
      })
    case "shareStop":
      share.stop()
      result(nil)
    case "setup":
      window.delegate = self
      let dark = args["dark"] as? Bool ?? false
      if args["kind"] as? String == "incoming" {
        // Рамка убирается прозрачным заголовком: окно совсем без рамки не получало бы нажатий, а подменить его класс нельзя
        window.styleMask = [.titled, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovable = false
        for button: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        controller?.backgroundColor = .clear
        let width = args["width"] as? Double ?? 372, height = args["height"] as? Double ?? 180
        let screen = (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        window.setFrame(NSRect(x: screen.maxX - width - 6, y: screen.maxY - height - 6, width: width, height: height), display: true)
        window.orderFrontRegardless()
      } else {
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // Пустая панель делает шапку выше: светофор встаёт по центру строки с именем (hiddenInset в Electron)
        if window.toolbar == nil { window.toolbar = NSToolbar(); window.toolbarStyle = .unified }
        window.title = args["title"] as? String ?? "Звонок"
        window.minSize = NSSize(width: 560, height: 420)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = dark
          ? NSColor(srgbRed: 0x18 / 255, green: 0x20 / 255, blue: 0x2A / 255, alpha: 1)
          : NSColor(srgbRed: 0xFD / 255, green: 0xFC / 255, blue: 0xFA / 255, alpha: 1)
        if !placed {
          placed = true
          window.setFrameAutosaveName("")
          window.setFrame(NSRect(x: 0, y: 0, width: 1040, height: 700), display: true)
          window.center()
        }
      }
      result(nil)
    case "show":
      if args["activate"] as? Bool ?? true {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
      } else if !window.isVisible {
        window.orderFront(nil)
      }
      result(nil)
    case "hide":
      window.orderOut(nil)
      result(nil)
    case "title":
      window.title = args["text"] as? String ?? "Звонок"
      result(nil)
    case "drag":
      if let event = NSApp.currentEvent { window.performDrag(with: event) }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// Рамка вокруг показываемого экрана или окна и плашка «Остановить» (shareframe.js). Обе поверх всех окон и не попадают в захват.
final class ShareOverlay {
  private final class Pill: NSView {
    var image: NSImage?
    var button = NSRect.zero
    var onStop: (() -> Void)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
      image?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    override func resetCursorRects() { addCursorRect(button, cursor: .pointingHand) }
    override func mouseUp(with event: NSEvent) {
      if button.contains(convert(event.locationInWindow, from: nil)) { onStop?() }
    }
  }

  private final class Border: NSView {
    var radius: CGFloat = 6
    override func draw(_ dirtyRect: NSRect) {
      let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: radius - 2, yRadius: radius - 2)
      path.lineWidth = 4
      NSColor(srgbRed: 0x1F / 255, green: 0xA8 / 255, blue: 0x4C / 255, alpha: 1).setStroke()
      path.stroke()
    }
  }

  private var frame: NSPanel?
  private var pill: NSPanel?
  private var timer: Timer?

  static func image(_ data: Data, _ width: Int, _ height: Int, _ scale: Double) -> NSImage? {
    guard width > 0, height > 0, data.count >= width * height * 4, let provider = CGDataProvider(data: data as CFData),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                              decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: Double(width) / scale, height: Double(height) / scale))
  }

  private func panel(_ rect: NSRect, _ view: NSView) -> NSPanel {
    let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .screenSaver
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.sharingType = .none
    view.frame = NSRect(origin: .zero, size: rect.size)
    view.autoresizingMask = [.width, .height]
    panel.contentView = view
    return panel
  }

  private func place(on screen: NSScreen) {
    guard let pill = pill else { return }
    let area = screen.visibleFrame, size = pill.frame.size
    pill.setFrameOrigin(NSPoint(x: (area.midX - size.width / 2).rounded(), y: area.maxY - 12 - size.height))
  }

  func start(window: Bool, id: UInt32, pillImage: NSImage, button: NSRect, onStop: @escaping () -> Void) -> [String: Any] {
    stop()
    guard let primary = NSScreen.screens.first else { return [:] }
    let content = Pill()
    content.image = pillImage
    content.button = button
    content.onStop = onStop
    pill = panel(NSRect(origin: .zero, size: pillImage.size), content)
    let border = Border()
    border.radius = window ? 10 : 6
    if window {
      frame = panel(NSRect(x: 0, y: 0, width: 200, height: 200), border)
      frame?.ignoresMouseEvents = true
      place(on: primary)
      track(id)
      let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.track(id) }
      RunLoop.main.add(timer, forMode: .common)
      self.timer = timer
    } else {
      let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id } ?? primary
      frame = panel(screen.frame, border)
      frame?.ignoresMouseEvents = true
      frame?.setFrame(screen.frame, display: true)
      frame?.orderFrontRegardless()
      place(on: screen)
    }
    pill?.orderFrontRegardless()
    let list = { (r: NSRect) in [r.origin.x, r.origin.y, r.width, r.height].map { Double($0) } }
    return ["pill": list(pill?.frame ?? .zero), "frame": list(frame?.frame ?? .zero)]
  }

  // Положение чужого окна: CoreGraphics считает от верхнего левого угла главного экрана
  private func track(_ id: UInt32) {
    guard let frame = frame, let primary = NSScreen.screens.first else { return }
    guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [[String: Any]], let info = list.first,
          let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
          info[kCGWindowIsOnscreen as String] as? Bool == true else {
      if frame.isVisible { frame.orderOut(nil) }
      return
    }
    let target = NSRect(x: rect.minX - 3, y: primary.frame.maxY - rect.maxY - 3, width: max(40, rect.width + 6), height: max(40, rect.height + 6))
    if frame.frame != target {
      frame.setFrame(target, display: true)
      // плашка живёт на том мониторе, где показываемое окно
      if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: target.midX, y: target.midY)) }) { place(on: screen) }
    }
    if !frame.isVisible { frame.orderFrontRegardless() }
  }

  func stop() {
    timer?.invalidate()
    timer = nil
    frame?.close()
    pill?.close()
    frame = nil
    pill = nil
  }
}
