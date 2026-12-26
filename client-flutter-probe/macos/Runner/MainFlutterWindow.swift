import Cocoa
import FlutterMacOS
import desktop_multi_window

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Второе окно — отдельный экземпляр Flutter: плагины регистрируются в нём заново,
    // а вид «входящего звонка» задаётся здесь (lib/probes/window_probe.dart)
    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { controller in
      RegisterGeneratedPlugins(registry: controller)
      let channel = FlutterMethodChannel(name: "probe/window", binaryMessenger: controller.engine.binaryMessenger)
      channel.setMethodCallHandler { [weak controller] call, result in
        guard call.method == "asIncomingCall", let window = controller?.view.window,
              let screen = NSScreen.main?.visibleFrame else {
          result(FlutterMethodNotImplemented)
          return
        }
        window.styleMask = [.borderless]
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.sharingType = .none   // не попадает в показ и запись экрана
        window.setFrame(NSRect(x: screen.maxX - 366, y: screen.maxY - 182, width: 360, height: 176), display: true)
        window.orderFrontRegardless()  // показать, не забирая фокус
        result(["level": window.level.rawValue, "captureExcluded": window.sharingType == .none,
                "isKey": window.isKeyWindow, "width": window.frame.width, "height": window.frame.height])
      }
    }

    // Проба проверки орфографии: в самом Flutter для компьютеров её нет, спрашиваем систему (lib/probes/composer_probe.dart)
    let spell = FlutterMethodChannel(name: "probe/spellcheck", binaryMessenger: flutterViewController.engine.binaryMessenger)
    spell.setMethodCallHandler { call, result in
      guard call.method == "check", let text = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      // Именно check(...), а не checkSpelling: только он сам определяет язык каждого куска (проверено: русские ошибки)
      let checker = NSSpellChecker.shared
      var orthography: NSOrthography?
      var words = 0
      let results = checker.check(text, range: NSRange(location: 0, length: (text as NSString).length),
                                  types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: [:],
                                  inSpellDocumentWithTag: 0, orthography: &orthography, wordCount: &words)
      let found: [[String: Any]] = results.map { item in
        ["start": item.range.location, "end": item.range.location + item.range.length,
         "suggestions": checker.guesses(forWordRange: item.range, in: text, language: orthography?.dominantLanguage, inSpellDocumentWithTag: 0) ?? []]
      }
      result(found)
    }

    super.awakeFromNib()
  }
}
