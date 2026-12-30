// То системное, что на iOS нужно клиенту: те же каналы, что и на macOS (app/shell, app/keychain, app/callwin),
// но только с вызовами, у которых на телефоне есть смысл. Остальное отвечает «не реализовано», и клиент это пропускает.
import AudioToolbox
import AVFoundation
import Flutter
import PhotosUI
import QuickLook
import UIKit
import UniformTypeIdentifiers

final class Shell: NSObject {
  static let shared = Shell()

  private var shell: FlutterMethodChannel?
  private var others: [FlutterMethodChannel] = []
  /// Ссылка, пришедшая раньше, чем клиент был готов её принять.
  private var pendingLink: String?
  private var ready = false
  private var pickResult: FlutterResult?
  private var previewURL: URL?
  private var sounds: [String: SystemSoundID] = [:]

  func open(_ url: URL) {
    guard url.scheme == "electron-messenger" else { return }
    if ready {
      shell?.invokeMethod("link", arguments: ["url": url.absoluteString])
    } else {
      pendingLink = url.absoluteString
    }
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let shell = FlutterMethodChannel(name: "app/shell", binaryMessenger: messenger)
    shell.setMethodCallHandler { [weak self] call, result in self?.handleShell(call, result) }
    self.shell = shell
    let keychain = FlutterMethodChannel(name: "app/keychain", binaryMessenger: messenger)
    keychain.setMethodCallHandler { [weak self] call, result in self?.handleKeychain(call, result) }
    let call = FlutterMethodChannel(name: "app/callwin", binaryMessenger: messenger)
    call.setMethodCallHandler { [weak self] c, result in self?.handleCall(c, result) }
    others = [keychain, call]
  }

  // MARK: - app/shell

  private func handleShell(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start":
      ready = true
      let link = pendingLink
      pendingLink = nil
      result(link.map { ["link": $0] } ?? [:])
    case "openUrl":
      guard let text = args["url"] as? String, let url = URL(string: text), ["http", "https"].contains(url.scheme ?? "") else {
        return result(false)
      }
      UIApplication.shared.open(url) { result($0) }
    case "openSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
      result(nil)
    case "openFile":
      guard let path = args["path"] as? String, FileManager.default.fileExists(atPath: path) else { return result(false) }
      result(openFile(URL(fileURLWithPath: path), share: args["share"] as? Bool ?? false))
    case "pickMedia":
      pickMedia(multiple: args["multiple"] as? Bool ?? true, video: args["video"] as? Bool ?? true, result)
    case "camera":
      camera(video: args["video"] as? Bool ?? true, result)
    case "sound":
      if let path = args["path"] as? String { play(path) }
      result(nil)
    case "home":
      result(NSHomeDirectory())
    case "timeZone":
      result(TimeZone.current.identifier)
    case "clipboardHasImage":
      // Только проверка вида содержимого: система разрешения на вставку не спрашивает
      result(UIPasteboard.general.hasImages)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func top() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var controller = scene?.windows.first { $0.isKeyWindow }?.rootViewController
    while let presented = controller?.presentedViewController, !presented.isBeingDismissed { controller = presented }
    return controller
  }

  private func openFile(_ url: URL, share: Bool) -> Bool {
    guard let host = top() else { return false }
    if !share && QLPreviewController.canPreview(url as NSURL) {
      previewURL = url
      let preview = QLPreviewController()
      preview.dataSource = self
      host.present(preview, animated: true)
      return true
    }
    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
    // На iPad окну «Поделиться» нужно место, из которого оно растёт
    sheet.popoverPresentationController?.sourceView = host.view
    sheet.popoverPresentationController?.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
    host.present(sheet, animated: true)
    return true
  }

  /// Звук уведомления системным проигрывателем: он слушается переключателя «без звука» и не трогает звук звонка.
  private func play(_ path: String) {
    if sounds[path] == nil {
      var id: SystemSoundID = 0
      guard AudioServicesCreateSystemSoundID(URL(fileURLWithPath: path) as CFURL, &id) == kAudioServicesNoError else { return }
      sounds[path] = id
    }
    AudioServicesPlaySystemSound(sounds[path]!)
  }

  // MARK: - Фото, видео и камера

  private func pickMedia(multiple: Bool, video: Bool, _ result: @escaping FlutterResult) {
    guard pickResult == nil, let host = top() else { return result([String]()) }
    pickResult = result
    var config = PHPickerConfiguration()
    config.selectionLimit = multiple ? 10 : 1
    config.filter = video ? .any(of: [.images, .videos]) : .images
    config.preferredAssetRepresentationMode = .compatible
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    picker.presentationController?.delegate = self
    host.present(picker, animated: true)
  }

  private func camera(video: Bool, _ result: @escaping FlutterResult) {
    guard pickResult == nil, let host = top(), UIImagePickerController.isSourceTypeAvailable(.camera) else { return result([String]()) }
    pickResult = result
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.mediaTypes = video ? [UTType.image.identifier, UTType.movie.identifier] : [UTType.image.identifier]
    picker.videoQuality = .typeHigh
    picker.delegate = self
    host.present(picker, animated: true)
  }

  fileprivate func finishPick(_ paths: [String]) {
    let result = pickResult
    pickResult = nil
    result?(paths)
  }

  /// Своя папка на каждый файл: имя остаётся настоящим и не совпадает с соседним.
  fileprivate func temporary(_ name: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked/\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent(name)
  }

  // MARK: - app/keychain

  private func handleKeychain(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "Electron Messenger Flutter",
      kSecAttrAccount as String: "storage-key",
    ]
    switch call.method {
    case "read":
      query[kSecReturnData as String] = true
      var found: AnyObject?
      let status = SecItemCopyMatching(query as CFDictionary, &found)
      if status == errSecSuccess, let data = found as? Data {
        result(FlutterStandardTypedData(bytes: data))
      } else if status == errSecItemNotFound {
        result(nil)
      } else {
        result(FlutterError(code: "keychain", message: "Связка ключей: \(status)", details: nil))
      }
    case "write":
      guard let bytes = call.arguments as? FlutterStandardTypedData else { return result(FlutterError(code: "keychain", message: "нет ключа", details: nil)) }
      query[kSecValueData as String] = bytes.data
      // Ключ не уезжает в копию iCloud и на другой телефон
      query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      let status = SecItemAdd(query as CFDictionary, nil)
      result(status == errSecSuccess ? nil : FlutterError(code: "keychain", message: "Связка ключей: \(status)", details: nil))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - app/callwin

  private func handleCall(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let kind = (call.arguments as? [String: Any])?["kind"] as? String ?? ""
    let media: AVMediaType = kind == "camera" ? .video : .audio
    switch call.method {
    case "mediaStatus":
      result(["microphone": state(.audio), "camera": state(.video), "screen": "restricted"])
    case "mediaGranted":
      result(state(media) == "granted")
    case "mediaAccess":
      if kind == "screen" { return result(false) }
      switch AVCaptureDevice.authorizationStatus(for: media) {
      case .authorized: result(true)
      case .notDetermined:
        AVCaptureDevice.requestAccess(for: media) { ok in DispatchQueue.main.async { result(ok) } }
      default: result(false)
      }
    case "mediaAsk":
      // Уже запрещённое система второй раз не спрашивает: открываем настройки приложения
      if AVCaptureDevice.authorizationStatus(for: media) == .notDetermined {
        AVCaptureDevice.requestAccess(for: media) { ok in DispatchQueue.main.async { result(ok) } }
      } else {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        result(false)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func state(_ media: AVMediaType) -> String {
    switch AVCaptureDevice.authorizationStatus(for: media) {
    case .authorized: return "granted"
    case .denied: return "denied"
    case .restricted: return "restricted"
    default: return "prompt"
    }
  }
}

extension Shell: QLPreviewControllerDataSource {
  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewURL == nil ? 0 : 1 }
  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { previewURL! as NSURL }
}

extension Shell: PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finishPick([]) }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    var paths = [String?](repeating: nil, count: results.count)
    let group = DispatchGroup()
    for (index, item) in results.enumerated() {
      let provider = item.itemProvider
      let video = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
      let type = video ? UTType.movie.identifier : UTType.image.identifier
      group.enter()
      provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
        defer { group.leave() }
        // Файл системы живёт только внутри этого вызова — копируем сразу
        guard let url = url else { return }
        let base = provider.suggestedName ?? (video ? "video" : "photo")
        let ext = url.pathExtension.lowercased()
        // HEIC понимают не все получатели: снимок отправляется в JPEG
        if !video, ["heic", "heif"].contains(ext), let image = UIImage(contentsOfFile: url.path), let data = image.jpegData(compressionQuality: 0.9) {
          if let target = try? self.temporary("\(base).jpg"), (try? data.write(to: target)) != nil { DispatchQueue.main.sync { paths[index] = target.path } }
          return
        }
        if let target = try? self.temporary("\(base).\(ext)"), (try? FileManager.default.copyItem(at: url, to: target)) != nil {
          DispatchQueue.main.sync { paths[index] = target.path }
        }
      }
    }
    group.notify(queue: .main) { self.finishPick(paths.compactMap { $0 }) }
  }
}

extension Shell: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    picker.dismiss(animated: true)
    finishPick([])
  }

  func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
    picker.dismiss(animated: true)
    let stamp = Int(Date().timeIntervalSince1970)
    if let movie = info[.mediaURL] as? URL {
      if let target = try? temporary("video-\(stamp).\(movie.pathExtension.lowercased())"), (try? FileManager.default.copyItem(at: movie, to: target)) != nil {
        return finishPick([target.path])
      }
    } else if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
      if let target = try? temporary("photo-\(stamp).jpg"), (try? data.write(to: target)) != nil { return finishPick([target.path]) }
    }
    finishPick([])
  }
}
