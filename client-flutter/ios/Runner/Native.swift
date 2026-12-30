// Настоящие части iOS внутри приложения: стекло, панель вкладок, переключатель разделов, кнопки шапки,
// размытый край под шапкой, меню и окна подтверждения. Flutter кладёт их под своё содержимое и присылает,
// что в них показать; нажатия и выбор возвращаются обратно.
import Flutter
import UIKit

enum Native {
  private static var channel: FlutterMethodChannel?
  /// Кнопка, которую нажали только что: меню вырастает прямо из неё.
  fileprivate static weak var pressed: MenuButton?
  fileprivate static var pressedAt = Date.distantPast

  static func register(_ registrar: FlutterPluginRegistrar) {
    let messenger = registrar.messenger()
    registrar.register(Factory(messenger) { GlassPart() }, withId: "app/glass")
    registrar.register(Factory(messenger) { AnchorPart() }, withId: "app/anchor")
    registrar.register(Factory(messenger) { EdgePart() }, withId: "app/edge")
    registrar.register(Factory(messenger) { TabBarPart() }, withId: "app/tabbar")
    registrar.register(Factory(messenger) { SegmentsPart() }, withId: "app/segments")
    registrar.register(Factory(messenger) { ButtonsPart() }, withId: "app/buttons")
    let channel = FlutterMethodChannel(name: "app/native", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "menu": showMenu(args, result)
      case "alert": showAlert(args, result)
      case "symbols": result(symbols(args))
      default: result(FlutterMethodNotImplemented)
      }
    }
    Native.channel = channel
  }

  /// Системные значки картинками — для того, что рисует Flutter. Значок, которого на этой системе нет,
  /// пропускается: на его месте останется свой.
  private static func symbols(_ args: [String: Any]) -> Any? {
    let configuration = UIImage.SymbolConfiguration(pointSize: args["size"] as? Double ?? 40, weight: .medium)
    let format = UIGraphicsImageRendererFormat()
    format.scale = args["scale"] as? Double ?? 3
    return (args["names"] as? [String] ?? []).compactMap { name -> [String: Any]? in
      guard let image = UIImage(systemName: name, withConfiguration: configuration)?
        .withTintColor(.black, renderingMode: .alwaysOriginal) else { return nil }
      let data = UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in image.draw(at: .zero) }
      return ["name": name, "data": FlutterStandardTypedData(bytes: data), "width": image.size.width, "height": image.size.height]
    }
  }

  // MARK: - Меню и окна

  private static var window: UIWindow? {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
  }

  private static func rect(_ value: Any?) -> CGRect {
    let n = (value as? [NSNumber])?.map(\.doubleValue) ?? [0, 0, 1, 1]
    return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
  }

  /// Системное меню: у нажатой кнопки или у места касания. Ответ — номер пункта; -1 — закрыли без выбора;
  /// nil — на этой системе меню так не открыть.
  private static func showMenu(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard #available(iOS 17.4, *), let window else { return result(nil) }
    var answered = false
    let answer: (Int) -> Void = { id in
      if answered { return }
      answered = true
      result(id)
    }

    func build(_ items: [[String: Any]]) -> [UIMenuElement] {
      // Разрушительные пункты система отделяет чертой сама, если сложить их отдельной группой
      var plain: [UIMenuElement] = []
      var danger: [UIMenuElement] = []
      for item in items {
        let label = item["label"] as? String ?? ""
        let image = (item["symbol"] as? String).flatMap { UIImage(systemName: $0) }
        if let children = item["children"] as? [[String: Any]] {
          plain.append(UIMenu(title: label, image: image, children: build(children)))
          continue
        }
        let id = item["id"] as? Int ?? -1
        let action = UIAction(title: label, image: image) { _ in answer(id) }
        if item["checked"] as? Bool == true { action.state = .on }
        if item["danger"] as? Bool == true {
          action.attributes = .destructive
          danger.append(action)
        } else {
          plain.append(action)
        }
      }
      if danger.isEmpty { return plain }
      if plain.isEmpty { return danger }
      return [UIMenu(options: .displayInline, children: plain), UIMenu(options: .displayInline, children: danger)]
    }

    let source: MenuButton
    var temporary = false
    if let button = pressed, button.window != nil, Date().timeIntervalSince(pressedAt) < 1 {
      source = button
    } else {
      source = MenuButton(type: .system)
      source.frame = rect(args["anchor"])
      window.rootViewController?.view.addSubview(source)
      temporary = true
    }
    pressed = nil
    source.menu = UIMenu(title: args["title"] as? String ?? "", children: build(args["items"] as? [[String: Any]] ?? []))
    source.showsMenuAsPrimaryAction = true
    source.preferredMenuElementOrder = .fixed
    source.overrideUserInterfaceStyle = args["dark"] as? Bool == true ? .dark : .light
    source.closed = { [weak source] in
      // Выбранный пункт сообщает о себе сам; чуть подождём его, прежде чем решить, что меню просто закрыли
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
        answer(-1)
        source?.closed = nil
        source?.menu = nil
        source?.showsMenuAsPrimaryAction = false
        if temporary { source?.removeFromSuperview() }
      }
    }
    // Только что добавленная кнопка меню не открывает: даём системе разложить её
    DispatchQueue.main.async {
      source.layoutIfNeeded()
      source.performPrimaryAction()
    }
  }

  /// Системное окно (sheet: false) или подтверждение у места касания. Ответ — номер кнопки, -1 — отмена.
  private static func showAlert(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard let window, var host = window.rootViewController else { return result(nil) }
    while let next = host.presentedViewController { host = next }
    let sheet = args["sheet"] as? Bool ?? false
    let alert = UIAlertController(
      title: args["title"] as? String, message: args["message"] as? String, preferredStyle: sheet ? .actionSheet : .alert)
    for (index, item) in (args["actions"] as? [[String: Any]] ?? []).enumerated() {
      let danger = item["danger"] as? Bool ?? false
      let action = UIAlertAction(title: item["label"] as? String, style: danger ? .destructive : .default) { _ in result(index) }
      alert.addAction(action)
      if !danger && !sheet { alert.preferredAction = action }
    }
    alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in result(-1) })
    alert.overrideUserInterfaceStyle = args["dark"] as? Bool == true ? .dark : .light
    if let popover = alert.popoverPresentationController {
      popover.sourceView = window
      popover.sourceRect = rect(args["anchor"])
    }
    host.present(alert, animated: true)
  }
}

/// Кнопка с меню, сообщающая о его закрытии.
final class MenuButton: UIButton {
  var closed: (() -> Void)?

  override func contextMenuInteraction(
    _ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
    animator: (any UIContextMenuInteractionAnimating)?
  ) {
    super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
    closed?()
  }
}

// MARK: - Встраиваемые части

/// Часть экрана: своя разметка, настройки от Flutter и события обратно.
class Part: NSObject, FlutterPlatformView {
  let root = UIView()
  var send: (String, Any?) -> Void = { _, _ in }

  func view() -> UIView { root }

  func update(_ params: [String: Any]) {
    root.overrideUserInterfaceStyle = params["dark"] as? Bool == true ? .dark : .light
  }

  func fill(_ child: UIView) {
    child.frame = root.bounds
    child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    root.addSubview(child)
  }

  static func color(_ value: Any?) -> UIColor? {
    guard let n = (value as? NSNumber)?.uint32Value else { return nil }
    return UIColor(
      red: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255,
      alpha: CGFloat(n >> 24) / 255)
  }
}

private final class Factory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  private let make: () -> Part

  init(_ messenger: FlutterBinaryMessenger, _ make: @escaping () -> Part) {
    self.messenger = messenger
    self.make = make
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    let part = make()
    part.root.frame = frame
    let channel = FlutterMethodChannel(name: "app/native/\(viewId)", binaryMessenger: messenger)
    part.send = { channel.invokeMethod($0, arguments: $1) }
    channel.setMethodCallHandler { [weak part] call, result in
      if call.method == "update" { part?.update(call.arguments as? [String: Any] ?? [:]) }
      result(nil)
    }
    part.update(args as? [String: Any] ?? [:])
    return part
  }
}

private func glassEffect(interactive: Bool) -> UIVisualEffect {
  if #available(iOS 26.0, *) {
    let glass = UIGlassEffect(style: .regular)
    glass.isInteractive = interactive
    return glass
  }
  return UIBlurEffect(style: .systemThinMaterial)
}

private func round(_ view: UIView, _ radius: Double?) {
  if #available(iOS 26.0, *) {
    view.cornerConfiguration = radius.map { .uniformCorners(radius: .fixed($0)) } ?? .capsule()
  } else {
    view.clipsToBounds = true
    view.layer.cornerCurve = .continuous
    view.layer.cornerRadius = radius.map { CGFloat($0) } ?? view.bounds.height / 2
  }
}

/// Пустая прозрачная основа страницы: с ней Flutter рисует всю страницу над системными частями прежней.
private final class AnchorPart: Part {
  override init() {
    super.init()
    root.isUserInteractionEnabled = false
  }
}

/// Стекло под содержимым Flutter. Касания получает не оно.
private final class GlassPart: Part {
  private let glass = UIVisualEffectView()

  override init() {
    super.init()
    root.isUserInteractionEnabled = false
    fill(glass)
  }

  override func update(_ params: [String: Any]) {
    super.update(params)
    glass.effect = glassEffect(interactive: false)
    round(glass, params["radius"] as? Double)
  }
}

/// Край под шапкой: размытие, сходящее на нет книзу.
private final class EdgePart: Part {
  private final class Fade: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
  }

  /// Маска — не подвид, сама она за размером не следит.
  private final class Blur: UIVisualEffectView {
    let fade = Fade()

    override func layoutSubviews() {
      super.layoutSubviews()
      if fade.frame != bounds {
        fade.frame = bounds
        mask = fade
      }
    }
  }

  private let blur = Blur(effect: UIBlurEffect(style: .systemThinMaterial))
  private var fade: Fade { blur.fade }
  private var shown = false
  private var thinned = false

  override init() {
    super.init()
    root.isUserInteractionEnabled = false
    fill(blur)
  }

  override func update(_ params: [String: Any]) {
    super.update(params)
    let gradient = fade.layer as! CAGradientLayer
    let solid = params["solid"] as? Double ?? 0.6
    gradient.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
    gradient.locations = [0, NSNumber(value: solid), 1]
    // Сила — прозрачностью маски: у самого размытия прозрачность менять нельзя
    let strength = CGFloat(params["strength"] as? Double ?? 1)
    // Под меню сообщения переписка должна угадываться — материал там тоньше
    if params["thin"] as? Bool == true, !thinned {
      thinned = true
      blur.effect = UIBlurEffect(style: .systemUltraThinMaterial)
    }
    guard params["animate"] as? Bool == true else {
      fade.alpha = strength
      return
    }
    // Появление и уход под меню — плавно, средствами системы
    if !shown {
      shown = true
      fade.alpha = 0
    }
    UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) { self.fade.alpha = strength }
  }
}

private final class TabBarPart: Part, UITabBarDelegate {
  private let bar = UITabBar()

  override init() {
    super.init()
    bar.delegate = self
    fill(bar)
  }

  override func update(_ params: [String: Any]) {
    super.update(params)
    let items = params["items"] as? [[String: Any]] ?? []
    if bar.items?.count != items.count {
      bar.items = items.enumerated().map { UITabBarItem(title: $1["title"] as? String, image: nil, tag: $0) }
    }
    for (item, data) in zip(bar.items ?? [], items) {
      item.title = data["title"] as? String
      item.image = (data["symbol"] as? String).flatMap { UIImage(systemName: $0) }
      let badge = data["badge"] as? Int ?? 0
      item.badgeValue = badge > 99 ? "99+" : (badge > 0 ? "\(badge)" : nil)
    }
    bar.tintColor = Part.color(params["tint"])
    let index = params["index"] as? Int ?? 0
    if let all = bar.items, all.indices.contains(index), bar.selectedItem !== all[index] { bar.selectedItem = all[index] }
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) { send("select", item.tag) }
}

private final class SegmentsPart: Part {
  /// Без собственной серой дорожки: дорожка — стекло под ним. Линза выбора остаётся системной.
  private final class Control: UISegmentedControl {
    override func layoutSubviews() {
      super.layoutSubviews()
      // Дорожка составлена из картинок прямо в переключателе (линза и подписи лежат отдельно); если система
      // устроит иначе, просто останется серой
      for part in subviews where part is UIImageView { part.isHidden = true }
    }
  }

  private let control = Control()
  /// Дорожка — из стекла, как у остальных панелей.
  private let glass = UIVisualEffectView()

  override init() {
    super.init()
    fill(glass)
    control.translatesAutoresizingMaskIntoConstraints = false
    glass.contentView.addSubview(control)
    NSLayoutConstraint.activate([
      control.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 2),
      control.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -2),
      control.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: 2),
      control.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -2),
    ])
    control.backgroundColor = .clear
    // Выбранный раздел отмечен так же, как на панели вкладок: лёгкой тенью на стекле, а не белой плашкой
    control.selectedSegmentTintColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.2) : UIColor(white: 0, alpha: 0.08) }
    control.addAction(UIAction { [weak self] _ in self.map { $0.send("select", $0.control.selectedSegmentIndex) } }, for: .valueChanged)
  }

  override func update(_ params: [String: Any]) {
    super.update(params)
    glass.effect = glassEffect(interactive: false)
    round(glass, nil)
    let labels = params["labels"] as? [String] ?? []
    if control.numberOfSegments != labels.count {
      control.removeAllSegments()
      for (index, label) in labels.enumerated() { control.insertSegment(withTitle: label, at: index, animated: false) }
    }
    let off = Set(params["disabled"] as? [Int] ?? [])
    for (index, label) in labels.enumerated() {
      control.setTitle(label, forSegmentAt: index)
      control.setEnabled(!off.contains(index), forSegmentAt: index)
    }
    let index = params["index"] as? Int ?? -1
    if control.selectedSegmentIndex != index { control.selectedSegmentIndex = index }
  }
}

/// Кнопка шапки из стекла; несколько — в общей капсуле.
private final class ButtonsPart: Part {
  private var shown = ""
  private var buttons: [MenuButton] = []

  override func update(_ params: [String: Any]) {
    super.update(params)
    let items = params["items"] as? [[String: Any]] ?? []
    let kind = items.map { ($0["symbol"] ?? $0["title"]) as? String ?? "" }.joined(separator: ",")
    if kind != shown {
      shown = kind
      build(items.count)
    }
    for (button, item) in zip(buttons, items) {
      let symbol = UIImage.SymbolConfiguration(pointSize: CGFloat(item["size"] as? Double ?? 18), weight: .medium)
      let color = Part.color(item["color"])
      let image = (item["symbol"] as? String).flatMap { UIImage(systemName: $0, withConfiguration: symbol) }
      // Стеклянная кнопка красит значок по-своему: свой цвет — прямо в картинке
      button.configuration?.image = color.flatMap { image?.withTintColor($0, renderingMode: .alwaysOriginal) } ?? image
      button.configuration?.title = item["title"] as? String
      button.configuration?.baseForegroundColor = color ?? .label
      button.accessibilityLabel = item["label"] as? String
    }
  }

  private func build(_ count: Int) {
    root.subviews.forEach { $0.removeFromSuperview() }
    buttons = (0..<count).map { index in
      var configuration: UIButton.Configuration = .plain()
      if count == 1 {
        if #available(iOS 26.0, *) { configuration = .glass() } else { configuration = .gray() }
        configuration.cornerStyle = .capsule
      }
      configuration.contentInsets = .zero
      let button = MenuButton(configuration: configuration)
      button.addAction(
        UIAction { [weak self, weak button] _ in
          // Пока открыто меню, нажатие — это его открытие, а не действие кнопки
          guard let self, let button, button.menu == nil else { return }
          Native.pressed = button
          Native.pressedAt = Date()
          self.send("tap", index)
        }, for: .touchUpInside)
      return button
    }
    if count == 1 {
      fill(buttons[0])
      return
    }
    let capsule = UIVisualEffectView(effect: glassEffect(interactive: true))
    let stack = UIStackView(arrangedSubviews: buttons)
    stack.distribution = .fillEqually
    stack.frame = capsule.contentView.bounds
    stack.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    capsule.contentView.addSubview(stack)
    fill(capsule)
    round(capsule, nil)
  }
}
