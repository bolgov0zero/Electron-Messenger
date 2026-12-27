import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // Окно закрывается в трей: приложение живёт, пока его не закроют через меню
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // Выход из меню значка, Cmd+Q и Dock. Flutter спрашивает Dart, можно ли выйти, а при открытых дополнительных
  // окнах звонка ответ может не дойти, и приложение остаётся работать. Спрашивать нам нечего
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    return .terminateNow
  }

  // electron-messenger://… из браузера; схему объявляет установочная сборка (tool/package_mac.sh)
  override func application(_ application: NSApplication, open urls: [URL]) {
    if let url = urls.first { (mainFlutterWindow as? MainFlutterWindow)?.shell?.open(link: url.absoluteString) }
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    (mainFlutterWindow as? MainFlutterWindow)?.shell?.show()
    return false
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    // ⌘W закрывает окно так же, как красная кнопка: в шаблоне меню Flutter этого пункта нет
    if let menu = NSApp.windowsMenu {
      menu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
    }
    // Запущено самой системой при входе — окно не показываем, остаётся значок в строке меню (shouldStartHidden в main.js)
    let event = NSAppleEventManager.shared().currentAppleEvent
    if event?.eventID == AEEventID(kAEOpenApplication),
       event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
      mainFlutterWindow?.orderOut(nil)
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
