// Вкладки «Медиа», «Файлы» и «Ссылки» окон человека и группы (renderChatMedia в app.js): по месяцам,
// со страницами по мере прокрутки. Из просмотра снимок можно переслать, своё сообщение — удалить.
import 'mobile/ios.dart';
import '../platform/mobile.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/downloads.dart';
import '../core/flag.dart';
import '../core/format.dart';
import '../core/media_cache.dart';
import '../platform/open_url.dart';
import 'cached_image.dart';
import 'design/motion.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'viewer.dart';

const _fileIcon = AppIcon('<path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/><path d="M14 2v4a2 2 0 0 0 2 2h4"/>');
const _playIcon = AppIcon('<polygon points="6 3 20 12 6 21 6 3" fill="currentColor"/>');

class MediaTab extends StatefulWidget {
  const MediaTab({super.key, required this.account, required this.chatId, required this.kind});

  final AccountSession account;
  final int chatId;
  /// media, files или links.
  final String kind;

  @override
  State<MediaTab> createState() => _MediaTabState();
}

class _MediaTabState extends State<MediaTab> {
  final _items = <Map<String, dynamic>>[];
  var _loading = true, _busy = false, _more = false, _failed = false;
  int? _cursor;

  StreamSubscription<Map<String, dynamic>>? _events;
  /// Пока страница шла, в чате что-то изменилось.
  var _outdated = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _events = widget.account.events.listen(_changed);
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    super.dispose();
  }

  // Пока окно открыто, в чате прислали, удалили или стёрли: список берётся заново
  void _changed(Map<String, dynamic> event) {
    final message = event['message'];
    final chat = ((message is Map ? message['chat_id'] : event['chat_id']) as num?)?.toInt();
    if (chat != widget.chatId || !const ['message', 'message_edited', 'message_deleted', 'chat_cleared'].contains(event['type'])) return;
    // Обычное сообщение без вложения и ссылки список не меняет
    if (event['type'] == 'message' && message is Map && message['attachment'] == null && !'${message['text']}'.contains('://')) return;
    if (_busy) {
      _outdated = true;
      return;
    }
    _cursor = null;
    unawaited(_load(fresh: true));
  }

  Future<void> _load({bool fresh = false}) async {
    if (_busy) return;
    _busy = true;
    final page = await widget.account.chatMedia(widget.chatId, widget.kind, before: _cursor);
    _busy = false;
    if (!mounted) return;
    if (_outdated) {
      _outdated = false;
      _cursor = null;
      return _load(fresh: true);
    }
    setState(() {
      _loading = false;
      if (page == null) {
        _failed = _items.isEmpty;
        _more = false;
        return;
      }
      if (fresh) _items.clear();
      _items.addAll((page['items'] as List? ?? const []).cast<Map<String, dynamic>>());
      _more = flag(page['more']);
      _cursor = (page['cursor'] as num?)?.toInt();
    });
  }

  Map<String, dynamic> _att(Map<String, dynamic> item) => (item['att'] as Map?)?.cast<String, dynamic>() ?? const {};
  int _at(Map<String, dynamic> item) => (item['sent_at'] as num?)?.toInt() ?? 0;
  int _message(Map<String, dynamic> item) => (item['message_id'] as num?)?.toInt() ?? 0;

  Future<void> _view(int index) async {
    final account = widget.account;
    final items = <ViewerItem>[];
    final sources = <Map<String, dynamic>>[];
    var start = 0;
    for (final (i, item) in _items.indexed) {
      final att = _att(item);
      final url = account.fileUrl('${att['url']}');
      if (url == null) continue;
      if (i == index) start = items.length;
      final video = '${att['mime']}'.startsWith('video/');
      sources.add(item);
      items.add(ViewerItem(
        url: url,
        thumb: att['thumb'] == null ? (video ? null : url) : account.fileUrl('${att['thumb']}'),
        name: att['name'] as String? ?? (video ? 'video' : 'image'),
        video: video,
        sender: '${item['sender_name'] ?? ''}',
        sentAt: _at(item),
        caption: '${item['caption'] ?? ''}',
        messageId: _message(item),
        mine: item['sender_id'] == account.userId,
      ));
    }
    if (items.isEmpty) return;
    final result = await showViewer(context, items, start);
    if (result == null || !mounted) return;
    final source = sources[items.indexOf(result.item)];
    if (result.action == ViewerAction.delete) {
      if (!await confirmDialog(context, 'Удалить сообщение? Оно исчезнет у всех участников.') || !mounted) return;
      if (!account.deleteMessage(_message(source))) return showActionToast(context, 'Нет связи с сервером');
      setState(() => _items.removeWhere((i) => _message(i) == _message(source)));
      return;
    }
    final caption = '${source['caption'] ?? ''}';
    final data = <String, dynamic>{
      'user_id': source['sender_id'] ?? 0,
      'name': source['sender_name'] ?? '',
      'text': caption.length > 200 ? caption.substring(0, 200) : caption,
      'attachment': _att(source),
      'is_bot': false,
      'src': _message(source),
    };
    final target = await forwardDialog(context, account);
    if (target == null) return;
    final chatId = target.chatId ?? await account.directChat(target.userId!);
    if (chatId == null || !mounted) return;
    Navigator.of(context).pop(); // окно человека или группы
    account.openChat(chatId);
    account.conversation?.setForward(data);
  }

  Future<void> _download(Map<String, dynamic> att) async {
    final url = widget.account.fileUrl('${att['url']}');
    if (url == null) return;
    final saved = downloads.pathOf(url);
    if (saved != null) {
      if (!await openSaved(saved) && mounted) showActionToast(context, 'Не удалось открыть файл');
      return;
    }
    final path = await downloads.fetch(url, att['name'] as String? ?? 'file');
    if (mounted) showActionToast(context, path == null ? 'Не удалось скачать файл' : 'Файл сохранён в «Загрузки»');
  }

  Widget _tile(Tokens t, int index) {
    final att = _att(_items[index]);
    final video = '${att['mime']}'.startsWith('video/');
    final picture = att['thumb'] ?? (video ? null : att['url']);
    final url = picture == null ? null : widget.account.fileUrl('$picture');
    return Tooltip(
      message: '${_items[index]['sender_name'] ?? ''}, ${mediaWhen(_at(_items[index]))}',
      child: Builder(builder: (context) => GestureDetector(
        onTap: () {
          if (url != null && !video) ViewerOrigin.tapped(context, CachedImage('$url', MediaKind.photo, MediaTier.small));
          unawaited(_view(index));
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.zoomIn,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(isMobile ? 10 : 8),
            child: ColoredBox(
              color: t.hover,
              child: Stack(fit: StackFit.expand, children: [
                if (url != null) Image(image: CachedImage('$url', video ? MediaKind.video : MediaKind.photo, MediaTier.small), fit: BoxFit.cover, frameBuilder: fadeLoaded, errorBuilder: (_, _, _) => const SizedBox()),
                if (video)
                  const Positioned(
                    left: 5,
                    bottom: 5,
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: Color(0x8C000000), shape: BoxShape.circle),
                        child: Center(child: Padding(padding: EdgeInsets.only(left: 1), child: Ic(_playIcon, size: 12, color: Colors.white))),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      )),
    );
  }

  Widget _row(Tokens t, AppIcon icon, String title, String about, VoidCallback onTap) => isMobile
      ? Press(
          onTap: onTap,
          radius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: ShapeDecoration(color: t.accentSoft, shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12))),
                child: Center(child: Ic(icon, size: 21, color: t.accentInk)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Line(title, uiText(17, 400, t.text, line: 22)),
                  Line(about, uiText(13, 400, t.muted, line: 17)),
                ]),
              ),
            ]),
          ),
        )
      : Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
          decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(12)),
              child: Center(child: Ic(icon, size: 20, color: t.accentInk)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Line(title, uiText(13.5, 600, t.text, line: 18)),
                Line(about, uiText(12, 400, t.muted, line: 16)),
              ]),
            ),
          ]),
        ),
      );

  Widget _entry(Tokens t, int index) {
    final item = _items[index];
    if (widget.kind == 'files') {
      final att = _att(item);
      final size = (att['size'] as num?)?.toInt() ?? 0;
      return _row(t, _fileIcon, att['name'] as String? ?? 'Файл',
          [mediaSize(size), '${item['sender_name'] ?? ''}', mediaWhen(_at(item))].where((s) => s.isNotEmpty).join(' · '), () => unawaited(_download(att)));
    }
    final link = '${(item['urls'] as List?)?.firstOrNull ?? ''}';
    final short = link.replaceFirst(RegExp(r'^https?://'), '');
    return _row(t, AppIcon.link, '${item['title'] ?? item['site'] ?? link}',
        '${short.length > 70 ? short.substring(0, 70) : short} · ${item['sender_name'] ?? ''} · ${mediaWhen(_at(item))}', () async {
      if (webUrl(link) == null) return;
      if (await linkDialog(context, link)) await openInBrowser(link);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget note(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Text(text, textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling));
    final empty = widget.kind == 'media' ? 'Фото и видео пока нет' : widget.kind == 'files' ? 'Файлов пока нет' : 'Ссылок пока нет';
    if (_loading) return Align(alignment: Alignment.topCenter, child: isMobile ? const Padding(padding: EdgeInsets.only(top: 40), child: Spinner(size: 20)) : note('Загрузка…'));
    if (_failed) return Align(alignment: Alignment.topCenter, child: note('Нет соединения с сервером'));
    if (_items.isEmpty) return Align(alignment: Alignment.topCenter, child: note(empty));

    // Месяцы идут подряд: у каждого свой заголовок и своя сетка или список
    final months = <(String, List<int>)>[];
    for (var i = 0; i < _items.length; i++) {
      final month = mediaMonth(_at(_items[i]));
      if (months.isEmpty || months.last.$1 != month) months.add((month, []));
      months.last.$2.add(i);
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (_more && n.metrics.extentAfter < 400) unawaited(_load());
        return false;
      },
      child: CustomScrollView(primary: false, slivers: [
        for (final (month, indexes) in months) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
              child: Text(isMobile ? '${month[0].toUpperCase()}${month.substring(1).toLowerCase()}' : month.toUpperCase(),
                  style: isMobile ? uiText(15, 600, t.muted, line: 20) : uiText(11, 700, t.muted, line: 14, spacing: .77), textScaler: TextScaler.noScaling),
            ),
          ),
          if (widget.kind == 'media')
            SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: isMobile ? 3 : 4, mainAxisSpacing: 3, crossAxisSpacing: 3),
              delegate: SliverChildBuilderDelegate((context, i) => _tile(t, indexes[i]), childCount: indexes.length),
            )
          else
            SliverList(delegate: SliverChildBuilderDelegate((context, i) => _entry(t, indexes[i]), childCount: indexes.length)),
        ],
        SliverToBoxAdapter(child: _more ? note('Загрузка…') : const SizedBox(height: 16)),
      ]),
    );
  }
}
