// Поле ввода (#input-wrap): «+», поле с эмодзи и кнопка отправки. Enter отправляет, Shift+Enter переносит строку.
// Над полем — плашки «ответ», «пересылка», «редактирование», «карточка ссылки» (.composer-slot). Здесь же
// панель смайлов у кнопки, подсказка @упоминаний, слежение за набранной ссылкой, меню «+» и форматирование.
import 'mobile/glass.dart';
import 'mobile/ios.dart';
import '../core/appearance.dart';
import '../platform/mobile.dart';
import '../platform/media_picker.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';

import '../core/account_session.dart';
import '../core/conversation.dart';
import '../core/format.dart';
import '../core/markup.dart';
import '../core/media_cache.dart';
import '../core/outbox.dart';
import '../core/recording.dart';
import '../core/rich_text.dart';
import '../core/secret_chats.dart';
import '../core/uploads.dart';
import 'attach_strip.dart';
import 'cached_image.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/motion.dart';
import 'design/tokens.dart';
import 'chat_states.dart';
import 'dialogs.dart';
import 'emoji_picker.dart';
import 'format_bar.dart';
import 'message_view.dart' show PreviewBubble;
import 'rich_input.dart';
import 'typing.dart';
import 'voice_bar.dart';

/// Текст сообщения для плашек и цитат; у вложения без подписи — его название.
String messageSnippet(Message message) {
  final text = bareText(message.text).trim();
  if (text.isNotEmpty) return text;
  final a = message.attachment;
  if (a == null) return '';
  final mime = a['mime'] as String? ?? '';
  return mime.startsWith('image/') ? '📷 Фото' : (mime.startsWith('video/') ? '🎬 Видео' : '📎 ${a['name'] ?? 'Файл'}');
}

class Composer extends StatefulWidget {
  const Composer(
      {super.key, required this.account, required this.chatId, this.conversation, this.members = const [], this.mentions = const {}, this.note, this.group = false, this.typingElsewhere});

  /// Группа или комната: «печатает» с именем и аватаркой.
  final bool group;

  /// Сюда пишется true, когда «печатает» в поле показать негде, — тогда это делает шапка.
  final ValueNotifier<bool>? typingElsewhere;

  /// Подсказка над полем: сколько сообщений без ответа уже отправлено.
  final String? note;

  final AccountSession account;
  final int chatId;
  final Conversation? conversation;
  /// Участники чата — для подсказки упоминаний.
  final List<Map<String, dynamic>> members;
  /// Имя или логин участника → цвет подсветки: для превью.
  final Map<String, String> mentions;

  @override
  State<Composer> createState() => ComposerState();
}

class ComposerState extends State<Composer> {
  late final _doc = RichDocument(onKey: _key);
  var _markup = '';

  // Меню «+», панель форматирования и превью; в другой чат не переходят
  final _upMenu = PopPortal();
  final _plus = LayerLink();
  var _formatting = false, _previewing = false;
  // Две строки и больше: отступы поля меньше
  final _field = GlobalKey();
  var _multi = false;
  int? _editingId;
  Message? _replying;
  Map<String, dynamic>? _forwarding;

  Conversation? get conversation => widget.conversation;

  // Запись голосового
  late final _voice = VoiceRecording(
    microphone: () => voiceMicrophone(),
    file: () => '${Directory.systemTemp.path}${Platform.pathSeparator}em_voice_${DateTime.now().microsecondsSinceEpoch}.m4a',
    onSend: (record) => unawaited(_sendVoice(record)),
    say: _say,
  );
  Timer? _voicePing, _hintTimer;
  var _hint = '', _hintOn = false;
  /// Где и когда нажата кнопка; было ли закреплено — тогда это нажатие «Отправить».
  Offset _pressedAt = Offset.zero;
  var _pressedLocked = false;
  late final _lifecycle = AppLifecycleListener(onInactive: () {
    if (_voice.holding && !_voice.locked) _voice.release(interrupted: true);
  });

  final _pill = LayerLink();
  final _popup = PopPortal();
  final _mentions = PopPortal();
  final _popupSearch = FocusNode();

  // Карточка набранной ссылки (Fmt.linkWatch)
  String? _lastUrl, _dismissedUrl;
  Map<String, dynamic>? _preview;
  Timer? _previewTimer;
  var _previewSerial = 0;

  // Подсказка @упоминаний
  List<Map<String, dynamic>> _suggested = const [];
  var _picked = -1;

  @override
  void initState() {
    super.initState();
    _doc.load(widget.account.drafts[widget.chatId] ?? '');
    _markup = _doc.markup;
    _doc.addListener(_typed);
    // Телефон: клавиатура выезжает, только когда нажали на поле
    if (!isMobile) _doc.focus();
    conversation?.addListener(_modeChanged);
    widget.account.uploads.addListener(_uploaded);
    _voice.addListener(_voiceChanged);
    _lifecycle;
    HardwareKeyboard.instance.addHandler(_escape);
    _modeChanged();
    _watchLink();
    // Зашифрованное для другого чата (или незашифрованное в секретном) не переносится
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final uploads = widget.account.uploads;
      if (!uploads.empty && uploads.sealedFor != ((conversation?.secret ?? false) ? widget.chatId : null)) uploads.clear();
    });
  }

  @override
  void dispose() {
    conversation?.removeListener(_modeChanged);
    widget.account.uploads.removeListener(_uploaded);
    HardwareKeyboard.instance.removeHandler(_escape);
    _lifecycle.dispose();
    _voice.removeListener(_voiceChanged);
    _voice.dispose();
    _voicePing?.cancel();
    _hintTimer?.cancel();
    _previewTimer?.cancel();
    _popupSearch.dispose();
    _popup.dispose();
    _mentions.dispose();
    _upMenu.dispose();
    _doc.dispose();
    super.dispose();
  }

  void _uploaded() {
    if (mounted) setState(() {});
  }

  void _voiceChanged() {
    if (_voice.active && _voicePing == null) {
      widget.account.sendVoiceTyping(widget.chatId);
      _voicePing = Timer.periodic(const Duration(milliseconds: 2500), (_) => widget.account.sendVoiceTyping(widget.chatId));
    } else if (!_voice.active) {
      _voicePing?.cancel();
      _voicePing = null;
    }
    if (mounted) setState(() {});
  }

  void _say(String text) {
    if (!mounted) return;
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 2300), () => setState(() => _hintOn = false));
    setState(() {
      _hint = text;
      _hintOn = true;
    });
  }

  bool _escape(KeyEvent event) {
    if (!_voice.active || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return false;
    _voice.cancel();
    return true;
  }

  Future<void> _sendVoice(VoiceRecord record) async {
    final account = widget.account, c = conversation;
    final reply = mounted ? c?.replyTo : null;
    final extra = <String, dynamic>{}, view = <String, dynamic>{};
    if (reply != null) _addReply(extra, view, reply, c?.replyQuote);
    // Ответ уходит вместе с записью, даже если её придётся отправлять повторно
    if (reply != null) c?.cancelReply();
    await _deliverVoice((chatId: widget.chatId, record: record, extra: extra, view: view), account);
  }

  Future<void> _deliverVoice(UnsentVoice voice, AccountSession account) async {
    final c = conversation;
    final error = await account.sendVoice(voice);
    if (!mounted) return;
    setState(() {});
    if (error != null) return showActionToast(context, error);
    if (c?.hasMoreAfter ?? false) c!.loadLatest();
  }

  // Плашка неотправленного голосового
  Widget _voiceBar(Tokens t, UnsentVoice voice) {
    final seconds = max(1, voice.record.seconds.round());
    Widget link(String label, VoidCallback onTap, {Color? color}) => Hover(
          onTap: onTap,
          builder: (context, hovered) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(label, style: uiText(12.5, 600, color ?? t.accentInk, line: 16), textScaler: TextScaler.noScaling),
          ),
        );
    return Container(
      height: 48,
      padding: const EdgeInsets.only(left: 14, right: 6),
      decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(child: Line('Голосовое ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')} не отправлено', uiText(12.5, 600, t.text, line: 16))),
        link('Повторить', () {
          unawaited(_deliverVoice(voice, widget.account));
          setState(() {});
        }),
        link('Удалить', () {
          widget.account.dropVoice(voice);
          setState(() {});
        }, color: t.danger),
      ]),
    );
  }

  void _addReply(Map<String, dynamic> extra, Map<String, dynamic> view, Message reply, String? quote) {
    extra['reply_to_id'] = reply.id;
    if (quote != null) extra['reply_quote'] = quote;
    view.addAll({
      'reply_text': messageSnippet(reply),
      'reply_sender_name': reply.senderName,
      'reply_sender_id': reply.senderId,
      'reply_sender_tag': reply.senderTag,
    });
  }

  // Нажатие на микрофон; у закреплённой записи кнопка — «Отправить»
  void _micDown(PointerDownEvent event, bool canRecord) {
    if (event.buttons != kPrimaryButton) return;
    _pressedLocked = _voice.active && _voice.locked;
    if (_voice.active || !canRecord) return;
    _pressedAt = event.position;
    unawaited(_voice.press());
  }

  void _micUp() {
    if (_pressedLocked) {
      _pressedLocked = false;
      unawaited(_voice.finish(send: true));
    } else {
      _voice.release();
    }
  }

  // Состояние записи для снимка без человека
  void smokeRecord(String mode) {
    unawaited(_voice.press().then((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      if (mode == 'will') _voice.drag(-130, 0);
      if (mode == 'lock') {
        _voice.drag(0, -90);
        _voice.release();
      }
      if (mode == 'send') _voice.release();
      if (mode == 'short') _voice.cancel('Слишком короткое — запись не отправлена');
    }));
  }

  /// Приложить файлы: из окна выбора, перетаскиванием или вставкой.
  void attach(List<UploadSource> files) {
    if (files.isEmpty) return;
    unawaited(widget.account.attachFiles(widget.chatId, files, (text) {
      if (mounted) showActionToast(context, text);
    }));
    _refocus();
  }

  /// Телефон: что приложить — меню снизу.
  void _attachMenu() {
    Future<void> add(Future<List<String>> picked) async {
      final paths = await picked;
      if (mounted) attach([for (final path in paths) UploadSource.file(path)]);
    }

    unawaited(showActions(context, [
      SheetAction('Фото или видео', () => add(pickMedia()), icon: AppIcon.image),
      SheetAction('Камера', () => add(takePhoto()), icon: AppIcon.camera),
      SheetAction('Файл', _pickFiles, icon: AppIcon.paperclip),
    ]));
  }

  Future<void> _pickFiles() async {
    final files = await openFiles();
    if (mounted) attach([for (final f in files) UploadSource.file(f.path)]);
  }

  // Ctrl/Cmd+V: файлы и картинка из буфера прикладываются, текст вставляется как обычно
  Future<void> _paste() async {
    var files = const <String>[];
    try {
      files = await Pasteboard.files();
    } on Object {
      // буфер без файлов или платформа их не отдаёт
    }
    if (files.isNotEmpty) {
      if (mounted) attach([for (final path in files) UploadSource.file(path)]);
      return;
    }
    final text = (await Clipboard.getData('text/plain'))?.text;
    if (!mounted) return;
    if (text != null && text.isNotEmpty) return _doc.insert(text.replaceAll('\r\n', '\n'));
    Uint8List? image;
    try {
      image = await Pasteboard.image;
    } on Object {
      // картинки нет
    }
    if (mounted && image != null && image.isNotEmpty) attach([UploadSource('image.png', bytes: image)]);
  }

  // Состояния для снимка без человека (CHAT_SMOKE_DO)
  void smokeSubmit() => _send();

  void smokeGif(bool gifs) {
    EmojiPicker.startWithGifs = gifs;
    setState(_popup.show);
  }

  void smokePopup() => setState(_popup.show);

  void smokeLink(Map<String, dynamic> preview, String text) {
    _doc.load(text);
    setState(() => _setPreview(preview, text));
  }

  void smokeFormat(String what) {
    if (what == 'upmenu' || what == 'upmenuon') {
      setState(() => _formatting = what == 'upmenuon');
      return _upMenu.show();
    }
    setState(() {
      _formatting = true;
      _previewing = what == 'fmtprev' || what == 'fmtempty' || what == 'fmtlink' || what == 'fmtplain';
    });
    const sample = 'Привет, **жирный**, __курсив__, `код` и ||секрет||\n```\nconst a = 1;\nreturn a;\n```\nпосле блока';
    if (what == 'fmttext' || what == 'fmtprev') _doc.load(sample);
    if (what == 'fmtplain') _doc.load('Просто **жирный** текст\nвторая строка');
    if (what == 'fmtspell') _doc.load('Превет, это проверко орфаграфии: **жырный** текст, helo world, `кодд`, @vasya');
    if (what == 'inmenu') {
      _doc.load('Меню поля ввода');
      _doc.current.text.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
      _doc.current.focus.requestFocus();
      Timer(const Duration(seconds: 1), () {
        final state = _doc.current.key.currentState;
        if (state is TextSelectionGestureDetectorBuilderDelegate) {
          final editable = (state as TextSelectionGestureDetectorBuilderDelegate).editableTextKey.currentState;
          // Как будто выделили мышью: без этого меню не на что повесить
          editable?.userUpdateTextEditingValue(
              editable.textEditingValue.copyWith(selection: const TextSelection(baseOffset: 0, extentOffset: 9)), SelectionChangedCause.longPress);
          editable?.showToolbar();
        }
      });
    }
    if (what == 'fmtstate') {
      _doc.load('**жирный** под курсором');
      _doc.current.text.selection = const TextSelection.collapsed(offset: 2);
    }
  }

  /// Escape закрывает по одному: меню «+», подсказку, панель смайлов. true — что-то закрыли.
  bool escape() {
    if (_upMenu.isShowing) {
      setState(_upMenu.hide);
      return true;
    }
    if (_mentions.isShowing) {
      setState(_mentions.hide);
      return true;
    }
    if (_popup.isShowing) {
      setState(_popup.hide);
      _doc.focus();
      return true;
    }
    return false;
  }

  /// Вставить в место курсора.
  void insert(String value) {
    _doc.insert(value);
    _refocus();
  }

  /// Нажали на имя автора: «@Имя » в поле.
  void mention(String name) {
    final before = _doc.textBeforeCaret;
    insert('${before.isNotEmpty && !RegExp(r'\s$').hasMatch(before) ? ' ' : ''}@$name ');
  }

  // ── Упоминания ──

  Match? _mentionQuery() => _doc.selection.isCollapsed ? RegExp(r'@(\S*)$').firstMatch(_doc.textBeforeCaret) : null;

  void _suggest() {
    final query = _mentionQuery()?.group(1)?.toLowerCase();
    final found = query == null || widget.members.isEmpty
        ? const <Map<String, dynamic>>[]
        : [
            for (final m in widget.members)
              if ((m['id'] as num?)?.toInt() != widget.account.userId &&
                  (query.isEmpty || '${m['display_name'] ?? ''}'.toLowerCase().contains(query) || '${m['username'] ?? ''}'.toLowerCase().contains(query)))
                m
          ];
    if (found.isEmpty) {
      if (_mentions.isShowing) setState(_mentions.hide);
      _suggested = const [];
      _picked = -1;
      return;
    }
    if (found.length != _suggested.length || !_mentions.isShowing) _picked = -1;
    setState(() {
      _suggested = found;
      _mentions.show();
    });
  }

  void _take(Map<String, dynamic> member) {
    final match = _mentionQuery();
    if (match == null) return;
    final name = '@${member['display_name'] ?? member['username']} ';
    _doc.replace(match.start, _doc.selection.start, name);
    setState(_mentions.hide);
    _doc.focus();
  }

  // ── Карточка ссылки ──

  void _watchLink() {
    // В секретном чате адрес из набранного не уходит на сервер за карточкой
    final url = (conversation?.secret ?? false) ? null : firstUrl(_doc.markup);
    if (url == _lastUrl) return;
    _lastUrl = url;
    final serial = ++_previewSerial;
    _previewTimer?.cancel();
    if (_preview != null) setState(() => _preview = null);
    // Адрес ещё набирается: нужен домен с зоной, а без пробела после — пауза подольше
    if (url == null || url == _dismissedUrl || !RegExp(r'^https?://[^\s/?#]+\.[^\s/?#.]{2,}').hasMatch(url)) return;
    final text = _doc.plain, end = text.indexOf(url) + url.length;
    final closed = end >= url.length && end < text.length && RegExp(r'\s').hasMatch(text[end]);
    _previewTimer = Timer(Duration(milliseconds: closed ? 350 : 800), () async {
      final preview = await widget.account.linkPreview(url);
      if (mounted && serial == _previewSerial && preview != null) setState(() => _preview = preview);
    });
  }

  void _setPreview(Map<String, dynamic>? preview, String text) {
    _previewSerial++;
    _previewTimer?.cancel();
    _dismissedUrl = null;
    _lastUrl = firstUrl(text);
    _preview = preview;
  }

  void _dismissPreview() {
    _dismissedUrl = _lastUrl;
    _previewSerial++;
    _previewTimer?.cancel();
    setState(() => _preview = null);
  }

  // ── Панель смайлов ──

  // Только по щелчку: наведение на значок ничего не открывает
  /// Вернуть курсор в поле. На телефоне клавиатуру не поднимаем: она как была, так и остаётся.
  void _refocus() {
    if (!isMobile) _doc.focus();
  }

  void _clickSmile() {
    // Телефон: смайлы и GIF — листом снизу, а не окошком над кнопкой
    if (isMobile) {
      unawaited(showSheet<void>(
        context,
        fraction: .4,
        (sheet) => EmojiPicker(
          account: widget.account,
          autofocus: false,
          onPick: _doc.insert,
          gif: _gifAllowed ? widget.account.gif : null,
          onGif: (attachment) {
            Navigator.of(sheet).pop();
            sendGif(attachment);
          },
        ),
      ));
      return;
    }
    final open = !_popup.isShowing;
    setState(_popup.toggle);
    if (!open) _doc.focus();
  }

  // Начали отвечать, пересылать или править — поле получает фокус, а при правке и текст сообщения
  void _modeChanged() {
    final c = conversation;
    if (c == null) return;
    final editing = c.editing;
    if (editing?.id != _editingId) {
      _editingId = editing?.id;
      final value = editing?.text ?? widget.account.drafts[widget.chatId] ?? '';
      // Разметка ставится раньше, чем слушатель примет это за набор
      _markup = toMarkup(fromMarkup(value));
      _doc.load(value);
      // У правимого сообщения своя карточка — не спрашиваем её заново
      _setPreview(editing?.linkPreview, value);
      if (editing == null) {
        _lastUrl = null;
        _watchLink();
      }
      _doc.focus();
    }
    if (c.replyTo != _replying || c.forward != _forwarding) {
      _replying = c.replyTo;
      _forwarding = c.forward;
      if (_replying != null || _forwarding != null) _doc.focus();
    }
    if (mounted) setState(() {});
  }

  KeyEventResult _key(KeyEvent event) {
    final enter = event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (_mentions.isShowing && event is! KeyUpEvent) {
      final step = event.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : (event.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 0);
      if (step != 0) {
        setState(() => _picked = (_picked < 0 ? (step > 0 ? 0 : _suggested.length - 1) : (_picked + step) % _suggested.length));
        return KeyEventResult.handled;
      }
      if (enter && _picked >= 0) {
        _take(_suggested[_picked]);
        return KeyEventResult.handled;
      }
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final mod = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (mod && !keyboard.isAltPressed) {
      // В русской раскладке у клавиши другая буква — смотрим и на само место на клавиатуре
      bool pressed(LogicalKeyboardKey logical, PhysicalKeyboardKey physical) =>
          event.logicalKey == logical || (event.logicalKey.keyId > 0x7f && event.physicalKey == physical);
      final bit = keyboard.isShiftPressed
          ? (pressed(LogicalKeyboardKey.keyS, PhysicalKeyboardKey.keyS) ? Mark.secret : null)
          : pressed(LogicalKeyboardKey.keyB, PhysicalKeyboardKey.keyB)
              ? Mark.bold
              : pressed(LogicalKeyboardKey.keyI, PhysicalKeyboardKey.keyI)
                  ? Mark.italic
                  : pressed(LogicalKeyboardKey.keyE, PhysicalKeyboardKey.keyE)
                      ? Mark.code
                      : null;
      if (bit != null) {
        _doc.toggle(bit);
        return KeyEventResult.handled;
      }
      if (!keyboard.isShiftPressed && pressed(LogicalKeyboardKey.keyV, PhysicalKeyboardKey.keyV)) {
        unawaited(_paste());
        return KeyEventResult.handled;
      }
    }
    // Пока идёт набор с IME, Enter принадлежит ему
    if (!enter || !_doc.current.text.value.composing.isCollapsed) return KeyEventResult.ignored;
    // В блоке кода Enter переносит строку, а на пустой последней выводит из блока
    if (_doc.current.code && !mod) return _doc.leaveBlock() ? KeyEventResult.handled : KeyEventResult.ignored;
    if (keyboard.isShiftPressed && !mod) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  }

  // В секретном чате и при правке сообщения GIF не предлагается
  bool get _gifAllowed => !(conversation?.secret ?? false) && conversation?.editing == null;

  /// Выбранная GIF уходит сразу; набранный текст становится подписью.
  void sendGif(Map<String, dynamic> attachment) {
    if (!_gifAllowed) return;
    // Набранное станет подписью: не влезает — ничего не трогаем
    if (_tooLong(cleanText(_doc.markup))) return;
    // Приложенные файлы GIF заменяет
    widget.account.uploads.clear();
    _send(gif: attachment);
  }

  // Секретный чат: текст и имя файла уходят одним зашифрованным блоком, на сервер попадает только ссылка на файл и
  // его вектор. Пересылка, карточки ссылок и цитаты здесь не работают
  Future<void> _sendSecret(String text) async {
    final account = widget.account, c = conversation!, chatId = widget.chatId;
    final uploads = account.uploads;
    if (text.isEmpty && uploads.empty) return;
    if (uploads.busy) return showActionToast(context, 'Дождитесь окончания загрузки');
    if (!account.secrets.unlocked(chatId)) return showActionToast(context, 'Чат ещё не расшифрован на этом устройстве');
    final file = uploads.sealedFor == chatId ? uploads.attachment : null;
    final reply = c.replyTo;
    final attachment = file == null ? null : {'url': file['url'], 'enc': 1, 'fiv': file['fiv'], 'size': file['size']};
    final payload = SecretPayload(text, file == null ? null : {'n': file['name'], 'm': file['mime'], 's': file['size']});
    if (!payload.fits) return showActionToast(context, 'Сообщение слишком длинное для секретного чата — разделите его на части');
    final extra = <String, dynamic>{'attachment': ?attachment, 'reply_to_id': ?reply?.id};
    _markup = '';
    _doc.load('');
    _setPreview(null, '');
    _formatting = _previewing = false;
    if (_popup.isShowing) _popup.hide();
    uploads.clear(sent: true);
    c.cancelReply();
    c.cancelForward();
    setState(() {});
    _doc.focus();
    final sealed = await account.secrets.seal(chatId, payload);
    if (sealed == null) return;
    account.sendText(chatId, sealed.text, extra: {...extra, 'iv': sealed.iv}, view: {
      'iv': sealed.iv,
      'attachment': ?attachment,
      if (reply != null) ...{'reply_to_id': reply.id, 'reply_sender_name': reply.senderName, 'reply_sender_id': reply.senderId, 'reply_sender_tag': reply.senderTag},
    });
    if (c.hasMoreAfter) unawaited(c.loadLatest());
  }

  // Текст остаётся в поле: иначе сервер молча отрезал бы конец
  bool _tooLong(String text) {
    if ((conversation?.secret ?? false) || text.length <= maxMessageLength) return false;
    showActionToast(context, 'Сообщение слишком длинное: ${text.length} из $maxMessageLength знаков');
    return true;
  }

  void _send({Map<String, dynamic>? gif}) {
    final account = widget.account, c = conversation;
    final text = cleanText(_doc.markup);
    if (_tooLong(text)) return;
    if (c?.editing != null) {
      // Пустой текст — правка отменяется (submitEdit)
      // Сравниваем с тем, как поле само записало бы прежний текст: без правок «изменено» не появляется
      final changed = text != cleanText(toMarkup(fromMarkup(c!.editing!.text))) || _preview?['url'] != c.editing!.linkPreview?['url'];
      if (text.isNotEmpty && changed && !account.editMessage(c.editing!.id, text, linkPreview: _preview, setPreview: true)) {
        showActionToast(context, 'Нет связи с сервером');
        return;
      }
      setState(() => _formatting = _previewing = false);
      c.cancelEditing();
      return;
    }
    if (c?.secret ?? false) {
      unawaited(_sendSecret(text));
      return;
    }
    final forward = c?.forward, reply = c?.replyTo;
    final uploads = account.uploads;
    if (gif == null && text.isEmpty && forward == null && uploads.empty) return;
    if (uploads.busy) {
      showActionToast(context, 'Дождитесь окончания загрузки');
      return;
    }
    final extra = <String, dynamic>{};
    final view = <String, dynamic>{};
    final attachment = gif ?? uploads.attachment;
    if (attachment != null) {
      extra['attachment'] = attachment;
      // Сервер сам допишет тип и название — для ещё не отправленного пузыря они нужны сразу
      view['attachment'] = gif == null ? attachment : {...gif, 'mime': 'image/gif', 'name': 'GIF'};
    }
    if (reply != null) _addReply(extra, view, reply, c!.replyQuote);
    if (forward != null) extra['forward_data'] = forward;
    if (_preview != null) extra['link_preview'] = _preview;
    _markup = '';
    _doc.load('');
    _setPreview(null, '');
    _formatting = _previewing = false;
    if (_popup.isShowing) _popup.hide();
    account.sendText(widget.chatId, text, extra: extra, view: view);
    // Файлы теперь принадлежат сообщению
    uploads.clear(sent: true);
    c?.cancelReply();
    c?.cancelForward();
    // Ушли вглубь истории — после отправки возвращаемся к последним
    if (c?.hasMoreAfter ?? false) c!.loadLatest();
    setState(() {});
    _refocus();
  }

  // Изменилось что-то в поле: текст, оформление или место курсора
  void _typed() {
    final markup = _doc.markup;
    if (markup != _markup) {
      _markup = markup;
      if (conversation?.editing == null) {
        if (markup.isEmpty) {
          widget.account.drafts.remove(widget.chatId);
        } else {
          widget.account.drafts[widget.chatId] = markup;
          widget.account.sendTyping(widget.chatId);
        }
        widget.account.saveDrafts();
      }
      _watchLink();
    }
    _suggest();
    setState(() {});
  }

  void _command(int? bit) {
    if (bit == null) {
      _doc.toggleBlock();
    } else {
      _doc.toggle(bit);
    }
    _doc.focus();
  }

  Widget _upMenuOverlay(BuildContext context) => Positioned(
        width: 230,
        child: CompositedTransformFollower(
          link: _plus,
          targetAnchor: Alignment.bottomLeft,
          followerAnchor: Alignment.bottomLeft,
          offset: const Offset(0, -64),
          child: _upMenu.wrap(
            origin: Alignment.bottomLeft,
            TapRegion(
            groupId: _upMenu,
            onTapOutside: (_) => setState(_upMenu.hide),
            child: UpMenu(
              formatting: _formatting,
              onAttach: () {
                setState(_upMenu.hide);
                unawaited(_pickFiles());
              },
              onFormat: () {
                setState(() {
                  _upMenu.hide();
                  _formatting = !_formatting;
                });
                if (_formatting) _doc.focus();
              },
            ),
            ),
          ),
        ),
      );

  List<Widget> _bars(Tokens t) {
    final c = conversation;
    if (c == null) return const [];
    Widget bar(Widget child, VoidCallback onClose) => Container(
          height: 48,
          decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(12)),
          child: Stack(children: [
            Positioned(left: 7, top: 7, bottom: 7, width: 3, child: DecoratedBox(decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(2)))),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
              child: Row(children: [
                Expanded(child: child),
                const SizedBox(width: 8),
                Hover(
                  onTap: onClose,
                  builder: (context, hovered) => Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                    child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
                  ),
                ),
              ]),
            ),
          ]),
        );
    Widget quoted(String name, String text) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Line(name, uiText(12, 700, t.accent, line: 16)),
          Line(text, uiText(12, 400, t.muted, line: 16)),
        ]);
    final reply = c.replyTo, forward = c.forward;
    return [
      if (reply != null) bar(quoted(reply.senderName, c.replyQuote ?? messageSnippet(reply)), c.cancelReply),
      if (forward != null)
        bar(
            quoted('Переслано от ${forward['name'] ?? ''}',
                bareText('${forward['text'] ?? ''}').isEmpty && forward['attachment'] != null ? '📎 Вложение' : bareText('${forward['text'] ?? ''}')),
            c.cancelForward),
      if (c.editing != null)
        bar(Align(alignment: Alignment.centerLeft, child: Line('Редактирование', uiText(12, 400, t.accent, line: 16))), c.cancelEditing),
    ];
  }

  Widget _close(Tokens t, VoidCallback onTap) => Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
          child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
        ),
      );

  // Плашка карточки набранной ссылки (#lprev-bar)
  Widget _previewBar(Tokens t, Map<String, dynamic> preview) {
    final path = preview['image'] as String?;
    final image = path == null ? null : widget.account.fileUrl(path);
    var site = preview['site'] as String? ?? '';
    if (site.isEmpty) site = Uri.tryParse(preview['url'] as String? ?? '')?.host ?? '';
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(color: Color.alphaBlend(t.text.withValues(alpha: .07), t.surf2), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        if (image != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ColoredBox(
              color: t.hover,
              child: Image(image: CachedImage(image.toString(), MediaKind.other, MediaTier.small), width: 36, height: 36, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox(width: 36, height: 36)),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Line('${preview['title'] ?? ''}', uiText(12.5, 600, t.text, line: 17)),
            Line(site, uiText(12, 400, t.muted, line: 16)),
          ]),
        ),
        const SizedBox(width: 10),
        _close(t, _dismissPreview),
      ]),
    );
  }

  Widget _mentionList(BuildContext context) {
    final t = Tokens.of(context);
    final width = min(280.0, _pill.leaderSize?.width ?? 280);
    // Своя копия: пока список догасает, набранное уже могло его опустошить
    final suggested = _suggested;
    return Positioned(
      width: width,
      child: CompositedTransformFollower(
        link: _pill,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomLeft,
        offset: const Offset(0, -6),
        child: _mentions.wrap(
          origin: Alignment.bottomLeft,
          shift: const Offset(0, 4),
          Material(
          type: MaterialType.transparency,
          child: Container(
            constraints: const BoxConstraints(maxHeight: 264),
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemExtent: 44,
              itemCount: suggested.length,
              itemBuilder: (context, i) {
                final m = suggested[i];
                final id = (m['id'] as num?)?.toInt() ?? 0;
                return Hover(
                  onTap: () => _take(m),
                  builder: (context, hovered) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: hovered || i == _picked ? t.hover : null, borderRadius: BorderRadius.circular(12)),
                    child: Row(children: [
                      Avatar(
                        size: 32,
                        fontSize: 13,
                        letters: initials('${m['display_name'] ?? m['username']}'),
                        color: avatarColorName(id, m['tag'] as String?),
                        url: widget.account.avatarUrl('users', id),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                          Line('${m['display_name'] ?? m['username']}', uiText(13, 500, t.text, line: 17)),
                          Line('@${m['username'] ?? ''}', uiText(11.5, 400, t.muted, line: 15)),
                        ]),
                      ),
                    ]),
                  ),
                );
              },
            ),
          ),
          ),
        ),
      ),
    );
  }

  // Панель у кнопки: 372×432 над полем, правым краем по кнопке
  Widget _emojiPopup(BuildContext context) {
    final t = Tokens.of(context);
    final height = min(432.0, MediaQuery.sizeOf(context).height - 140);
    return Positioned(
      width: 372,
      height: height,
      child: CompositedTransformFollower(
        link: _pill,
        targetAnchor: Alignment.topRight,
        followerAnchor: Alignment.bottomRight,
        // Правый край кнопки — в 62 точках от края ряда; панель на 4 точки правее
        offset: const Offset(-58, -8),
        child: _popup.wrap(
          origin: Alignment.bottomRight,
          shift: const Offset(0, 6),
          TapRegion(
            groupId: _popup,
            onTapOutside: (_) {
              if (_popup.isShowing) setState(_popup.hide);
            },
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.popShadow),
                child: EmojiPicker(
                  account: widget.account,
                  searchFocus: _popupSearch,
                  onPick: insert,
                  gif: _gifAllowed ? widget.account.gif : null,
                  onGif: sendGif,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    // Открыли другую учётную запись — запись в этой отменяется
    if (!Visibility.of(context) && _voice.active) WidgetsBinding.instance.addPostFrameCallback((_) => _voice.cancel());
    final uploads = widget.account.uploads;
    final ready = cleanText(_markup).isNotEmpty || conversation?.forward != null || !uploads.empty;
    // Высота набранного известна только после раскладки
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final multi = (_field.currentContext?.size?.height ?? 0) > 24;
      if (mounted && multi != _multi) setState(() => _multi = multi);
    });
    final style = isMobile ? uiText(17 * appearance.textFactor / (17 / 14.5), 400, t.text, line: 22) : uiText(15, 400, t.text, line: 20);
    // Телефон: стеклянные круги, как в «Сообщениях»; цветная кнопка (отправить) — сплошная
    Widget square(Widget child, {Color? color, VoidCallback? onTap}) {
      if (isMobile) {
        final face = SizedBox(width: 44, height: 44, child: Center(child: child));
        if (color == null) return GlassButton(onTap: onTap ?? () {}, child: face);
        return Press(dim: true, onTap: onTap ?? () {}, child: DecoratedBox(decoration: ShapeDecoration(color: color, shape: const CircleBorder()), child: face));
      }
      return Hover(
        onTap: onTap ?? () {},
        builder: (context, hovered) => Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: color ?? t.surf2, borderRadius: BorderRadius.circular(12)),
          child: child,
        ),
      );
    }
    final preview = _preview;
    final bars = [
      if (widget.note != null) SoftNote(widget.note!),
      if (!uploads.empty) AttachStrip(uploads: uploads, onAdd: () => unawaited(_pickFiles())),
      for (final voice in widget.account.failedVoices)
        if (voice.chatId == widget.chatId) _voiceBar(t, voice),
      ..._bars(t),
      if (preview != null) _previewBar(t, preview),
      if (_formatting && _previewing)
        FormatPreview(
          bubble: cleanText(_markup).isEmpty
              ? null
              : PreviewBubble(account: widget.account, text: cleanText(_markup), linkPreview: preview, mentions: widget.mentions),
        ),
      if (_formatting)
        FormatBar(
          document: _doc,
          preview: _previewing,
          onCommand: _command,
          onPreview: () => setState(() => _previewing = !_previewing),
          onClose: () {
            setState(() => _formatting = false);
            _doc.focus();
          },
        ),
    ];
    // Телефон: панели нет — переписка растворяется к нижнему краю под стеклянными кнопками и полем
    Widget pill(Widget child) => isMobile
        ? Glass(radius: 22, child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: child))
        : Container(
            constraints: const BoxConstraints(minHeight: 48),
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
            child: child);
    return Container(
      padding: isMobile ? const EdgeInsets.fromLTRB(12, 8, 12, 6) : const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: isMobile
          ? BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [t.chatBg, t.chatBg.withValues(alpha: 0)], stops: const [.25, 1]))
          : BoxDecoration(color: t.sideBg, boxShadow: t.barShadowUp),
      child: OverlayPortal(
        controller: _mentions.controller,
        overlayChildBuilder: _mentionList,
        child: OverlayPortal(
          controller: _popup.controller,
          overlayChildBuilder: _emojiPopup,
          child: CompositedTransformTarget(
            link: _pill,
            child: Stack(clipBehavior: Clip.none, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        IgnorePointer(
          ignoring: _voice.active,
          child: AnimatedOpacity(
            opacity: !_voice.active ? 1 : (_voice.locked ? .35 : 0),
            duration: const Duration(milliseconds: 250),
            child: OverlayPortal(
          controller: _upMenu.controller,
          overlayChildBuilder: _upMenuOverlay,
          child: CompositedTransformTarget(
            link: _plus,
            child: TapRegion(
              groupId: _upMenu,
              child: KeyedSubtree(
                key: const ValueKey('plus-button'),
                child: square(
                  // Пока меню открыто, плюс повёрнут в крестик
                  AnimatedRotation(
                    turns: _upMenu.isShowing ? 3 / 8 : 0,
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOutBack,
                    child: Ic(AppIcon.attach, size: 20, color: t.text),
                  ),
                  onTap: () => isMobile ? _attachMenu() : setState(_upMenu.toggle),
                ),
              ),
            ),
          ),
        ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: pill(
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: const Cubic(.32, .72, 0, 1),
                alignment: Alignment.topCenter,
                child: bars.isEmpty
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                          for (final (i, bar) in bars.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: bar),
                        ]),
                      ),
              ),
              Stack(children: [
                IgnorePointer(
                  ignoring: _voice.active,
                  child: AnimatedOpacity(
                    opacity: _voice.active ? 0 : 1,
                    duration: const Duration(milliseconds: 250),
                    child: Row(children: [
                Expanded(
                  child: TypingField(
                    account: widget.account,
                    chatId: widget.chatId,
                    group: widget.group,
                    members: widget.members,
                    document: _doc,
                    style: style.copyWith(fontFamilyFallback: [...uiFontFallback, ...emojiFamilies]),
                    padding: isMobile ? EdgeInsets.fromLTRB(16, 11, 4, 11) : EdgeInsets.fromLTRB(20, _multi ? 11 : 14, 4, _multi ? 11 : 14),
                    multiline: _multi,
                    hidden: _voice.active,
                    elsewhere: widget.typingElsewhere,
                    hint: 'Сообщение…',
                    field: (hint) => KeyedSubtree(
                      key: _field,
                      child: RichInput(
                          document: _doc,
                          style: style.copyWith(fontFamilyFallback: [...uiFontFallback, ...emojiFamilies]),
                          hint: hint,
                          onPaste: () => unawaited(_paste())),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  // Щелчок по значку не считается щелчком мимо панели
                  child: TapRegion(
                    key: const ValueKey('smile-button'),
                    groupId: _popup,
                    child: IconBtn(quiet: true, icon: (color) => Ic(AppIcon.smile, size: 18, color: color), onTap: _clickSmile),
                  ),
                ),
              ]),
                  ),
                ),
                if (_voice.active) Positioned.fill(child: RecordBar(_voice)),
                Positioned.fill(child: CancelFlash(_voice.cancelled)),
              ]),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        // Пустое поле — микрофон, с текстом — отправка
        _sendButton(t, square, ready),
            ]),
              Positioned(left: 0, right: 0, bottom: 72, child: VoiceHint(_hint, on: _hintOn)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _sendButton(Tokens t, Widget Function(Widget child, {Color? color, VoidCallback? onTap}) square, bool ready) {
    final c = conversation;
    final recording = _voice.active;
    // Голосовые выключены администратором — микрофона нет, кнопка всегда «Отправить»
    if (!recording && (ready || !widget.account.voiceEnabled)) {
      return ready
          ? square(const Ic(AppIcon.send, size: 20, color: Colors.white), color: t.accentFill, onTap: () => _send())
          : square(Ic(AppIcon.send, size: 20, color: t.text2));
    }
    final canRecord = !ready && c?.editing == null && !(c?.secret ?? false);
    return Listener(
      onPointerDown: (e) => _micDown(e, canRecord),
      onPointerMove: (e) => _voice.drag(e.position.dx - _pressedAt.dx, e.position.dy - _pressedAt.dy),
      onPointerUp: (_) => _micUp(),
      onPointerCancel: (_) => _voice.release(interrupted: true),
      child: SizedBox(
        width: isMobile ? 44 : 48,
        height: isMobile ? 44 : 48,
        child: Stack(clipBehavior: Clip.none, children: [
          if (recording && _voice.locked)
            square(const Ic(AppIcon.send, size: 20, color: Colors.white), color: t.accentFill)
          else if (recording)
            HeldMic(_voice)
          else
            square(Ic(AppIcon.mic, size: 21, color: t.text2)),
          Positioned(right: 2, bottom: 76, child: LockPill(_voice)),
        ]),
      ),
    );
  }
}
