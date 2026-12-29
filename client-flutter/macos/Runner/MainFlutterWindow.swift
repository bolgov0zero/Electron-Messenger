import AVFoundation
import Cocoa
import FlutterMacOS
import ScreenCaptureKit
import ServiceManagement
import UserNotifications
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
    shell = ShellChannel(flutterViewController, window: self)

    // Окна звонка — отдельные экземпляры Flutter (lib/calls): плагины регистрируются в них заново
    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { controller in
      RegisterGeneratedPlugins(registry: controller)
      CallWindowChannel.keep.append(CallWindowChannel(controller, sub: true))
    }

    super.awakeFromNib()
  }

  private var mainCallWindow: CallWindowChannel?
  private(set) var shell: ShellChannel?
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
      case "electron":
        // Пароль клиента на Electron — для переноса входа; система сама спросит разрешение
        let query: [String: Any] = [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: "electron Safe Storage",
          kSecReturnData as String: true,
        ]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data {
          result(String(data: data, encoding: .utf8))
        } else if status == errSecItemNotFound {
          result(nil)
        } else {
          result(FlutterError(code: "keychain", message: "чтение: \(status)", details: nil))
        }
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
  /// Окно прячут, но оно было во весь экран: убираем после выхода из него.
  private var leaving = false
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

  func windowDidExitFullScreen(_ notification: Notification) {
    guard leaving, let window = notification.object as? NSWindow else { return }
    leaving = false
    window.orderOut(nil)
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
    case "sourceThumbnail":
      // До macOS 14 картинки отдаёт библиотека захвата
      guard #available(macOS 14.0, *) else { return result(nil) }
      SourceThumbnail.png(id: UInt32(args["id"] as? String ?? "") ?? 0, screen: args["screen"] as? Bool ?? false) { data, problem in
        DispatchQueue.main.async {
          if let data = data { result(FlutterStandardTypedData(bytes: data)) } else { result(FlutterError(code: "thumbnail", message: problem, details: nil)) }
        }
      }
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
        // Признак «во весь экран» сохраняем: снять его присваиванием нельзя — AppKit бросает исключение и приложение падает
        window.styleMask = NSWindow.StyleMask([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
          .union(window.styleMask.intersection(.fullScreen))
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
      leaving = false
      if args["activate"] as? Bool ?? true {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
      } else if !window.isVisible {
        window.orderFront(nil)
      }
      result(nil)
    case "hide":
      // Спрятанное в полном экране окно оставило бы пустой рабочий стол и открылось бы так же в следующий раз
      if window.styleMask.contains(.fullScreen) {
        leaving = true
        window.toggleFullScreen(nil)
      } else {
        window.orderOut(nil)
      }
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

/// Главное окно, значок в строке меню, счётчик на значке в Dock, уведомления и автозапуск (lib/platform/app_shell.dart).
final class ShellChannel: NSObject, NSWindowDelegate, UNUserNotificationCenterDelegate {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var status: NSStatusItem?

  init(_ controller: FlutterViewController, window: NSWindow) {
    channel = FlutterMethodChannel(name: "app/shell", binaryMessenger: controller.engine.binaryMessenger)
    self.window = window
    super.init()
    window.delegate = self
    UNUserNotificationCenter.current().delegate = self
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    sender.orderOut(nil)
    return false
  }

  func windowDidMove(_ notification: Notification) { saveBounds() }
  func windowDidResize(_ notification: Notification) { saveBounds() }

  private func saveBounds() {
    guard let window = window, window.isVisible, !window.isZoomed, !window.isMiniaturized else { return }
    let f = window.frame
    channel.invokeMethod("bounds", arguments: ["x": f.origin.x, "y": f.origin.y, "width": f.width, "height": f.height])
  }

  func show() {
    guard let window = window else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  // Окно обязано помещаться в рабочую область экрана, даже если та меньше 1000×700
  private func limit(_ args: [String: Any]) {
    guard let window = window else { return }
    let area = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1000, height: 700)
    window.minSize = NSSize(width: min(args["minWidth"] as? Double ?? 1000, area.width), height: min(args["minHeight"] as? Double ?? 700, area.height))
  }

  private var pendingLink: String?
  private var started = false

  func open(link: String) {
    if started { channel.invokeMethod("link", arguments: ["url": link]) } else { pendingLink = link }
  }

  @objc private func openFromTray() { channel.invokeMethod("activate", arguments: nil) }
  @objc private func quitFromTray() { channel.invokeMethod("quit", arguments: nil) }

  private func image(_ args: [String: Any]) {
    guard let one = args["icon"] as? FlutterStandardTypedData, let rep = NSBitmapImageRep(data: one.data) else { return }
    let size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    let image = NSImage(size: size)
    rep.size = size
    image.addRepresentation(rep)
    if let two = args["icon2x"] as? FlutterStandardTypedData, let big = NSBitmapImageRep(data: two.data) {
      big.size = size
      image.addRepresentation(big)
    }
    image.isTemplate = args["template"] as? Bool ?? false
    status?.button?.image = image
  }

  private func tray(_ args: [String: Any]) {
    if status == nil {
      status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    }
    let label = args["label"] as? String ?? "Electron"
    status?.button?.toolTip = label
    let menu = NSMenu()
    menu.autoenablesItems = false
    let header = NSMenuItem(title: label, action: nil, keyEquivalent: "")
    header.isEnabled = false
    menu.addItem(header)
    menu.addItem(.separator())
    for (title, action) in [("Открыть", #selector(openFromTray)), ("Выйти", #selector(quitFromTray))] {
      if title == "Выйти" { menu.addItem(.separator()) }
      let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
      item.target = self
      menu.addItem(item)
    }
    status?.menu = menu
    image(args)
  }

  private func notify(_ args: [String: Any], _ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert]) { granted, error in
      guard granted else {
        DispatchQueue.main.async { result(error?.localizedDescription ?? "уведомления выключены в настройках системы") }
        return
      }
      let content = UNMutableNotificationContent()
      content.title = args["title"] as? String ?? ""
      content.body = args["body"] as? String ?? ""
      let request = UNNotificationRequest(identifier: "\(args["id"] as? Int ?? 0)", content: content, trigger: nil)
      center.add(request) { error in DispatchQueue.main.async { result(error?.localizedDescription) } }
    }
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                              withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
    done([.banner, .list])
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
    if let id = Int(response.notification.request.identifier) {
      DispatchQueue.main.async { self.channel.invokeMethod("notification", arguments: ["id": id]) }
    }
    done()
  }

  private var videoSessions: [Int: AVAssetExportSession] = [:]

  // HEVC из .mov/.mp4 переделывается в MP4 (H.264 + AAC) не больше 1920 по длинной стороне (video_prep.dart)
  private func prepareVideo(_ args: [String: Any], _ result: @escaping FlutterResult) {
    let id = args["id"] as? Int ?? 0
    let asset = AVURLAsset(url: URL(fileURLWithPath: args["input"] as? String ?? ""))
    let hevc: Set<FourCharCode> = [kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha, 0x68657631 /* hev1 */, 0x64766831 /* dvh1 */]
    guard let track = asset.tracks(withMediaType: .video).first, track.isDecodable,
          let format = track.formatDescriptions.first,
          hevc.contains(CMFormatDescriptionGetMediaSubType(format as! CMFormatDescription)) || args["any"] as? Bool == true,
          let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else { return result(false) }
    session.outputURL = URL(fileURLWithPath: args["output"] as? String ?? "")
    session.outputFileType = .mp4
    session.shouldOptimizeForNetworkUse = true
    videoSessions[id] = session
    let ticks = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
      self?.channel.invokeMethod("videoProgress", arguments: ["id": id, "percent": Int(session.progress * 100)])
    }
    session.exportAsynchronously { [weak self] in
      DispatchQueue.main.async {
        ticks.invalidate()
        self?.videoSessions[id] = nil
        result(session.status == .completed)
      }
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "videoPrep":
      prepareVideo(args, result)
    case "videoCancel":
      videoSessions[args["id"] as? Int ?? 0]?.cancelExport()
      result(nil)
    case "spell":
      // Язык задаётся по алфавиту слова: сам определитель языка на смешанном тексте ошибается
      var wrong: [String] = []
      for language in ["ru", "en"] {
        for word in args[language] as? [String] ?? [] {
          let found = NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                                          inSpellDocumentWithTag: 0, wordCount: nil)
          if found.length > 0 { wrong.append(word) }
        }
      }
      result(wrong)
    case "start":
      limit(args)
      if let b = args["bounds"] as? [String: Any], let x = b["x"] as? Double, let y = b["y"] as? Double,
         let width = b["width"] as? Double, let height = b["height"] as? Double {
        let frame = NSRect(x: x, y: y, width: width, height: height)
        // Монитор могли отключить: вне экранов окно не ставим
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) { window?.setFrame(frame, display: true) }
      }
      var state: [String: Any] = [:]
      // Ссылка, по которой приложение запустили, приходит раньше, чем Dart готов её принять
      if let link = pendingLink { state["link"] = link }
      pendingLink = nil
      started = true
      result(state)
    case "tray":
      tray(args)
      result(nil)
    case "trayIcon":
      image(args)
      result(nil)
    case "badge":
      let count = args["count"] as? Int ?? 0
      NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
      result(nil)
    case "flash", "allowForeground":
      result(nil)
    case "notify":
      notify(args, result)
    case "show":
      show()
      result(nil)
    case "quit":
      result(nil)
      NSApp.terminate(nil)
    case "resize":
      limit(args)
      if let window = window, !window.isZoomed {
        var frame = window.frame
        frame.size.width = max(frame.width + (args["delta"] as? Double ?? 0), 400)
        window.setFrame(frame, display: true, animate: false)
      }
      result(nil)
    case "autostart":
      if #available(macOS 13.0, *) { result(SMAppService.mainApp.status == .enabled) } else { result(false) }
    case "setAutostart":
      guard #available(macOS 13.0, *) else { return result("нужна macOS 13 или новее") }
      do {
        if args["on"] as? Bool ?? false { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        result(nil)
      } catch {
        result(error.localizedDescription)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

// Картинка окна или экрана для списка «Что показать?». Библиотека захвата снимает их старым способом,
// который новые macOS не выполняют: квадраты оставались чёрными.
@available(macOS 14.0, *)
enum SourceThumbnail {
  static func png(id: UInt32, screen: Bool, done: @escaping (Data?, String) -> Void) {
    Task {
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let filter: SCContentFilter
        let size: CGSize
        if screen, let display = content.displays.first(where: { $0.displayID == id }) {
          filter = SCContentFilter(display: display, excludingWindows: [])
          size = CGSize(width: display.width, height: display.height)
        } else if !screen, let window = content.windows.first(where: { $0.windowID == id }) {
          filter = SCContentFilter(desktopIndependentWindow: window)
          size = window.frame.size
        } else {
          return done(nil, "источник не найден")
        }
        // Вдвое крупнее плитки, для плотных экранов
        let scale = min(600 / max(size.width, 1), 380 / max(size.height, 1))
        let config = SCStreamConfiguration()
        config.width = max(1, Int(size.width * scale))
        config.height = max(1, Int(size.height * scale))
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        done(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), "не сохраняется в PNG")
      } catch {
        done(nil, error.localizedDescription)
      }
    }
  }
}
