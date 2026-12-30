// Окно «Журнал работы» (#modal-diag): строки diag.log, копирование всего или выделенного.
import 'people_dialogs.dart' show WindowCard;
import '../platform/mobile.dart';
import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/diag.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'settings/kit.dart';

Future<void> diagDialog(BuildContext context) => showModal<void>(context, (_) => const _DiagLog());

class _DiagLog extends StatefulWidget {
  const _DiagLog();

  @override
  State<_DiagLog> createState() => _DiagLogState();
}

class _DiagLogState extends State<_DiagLog> {
  final _text = TextEditingController();
  final _vertical = ScrollController(), _horizontal = ScrollController();
  var _selected = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      final selected = !_text.selection.isCollapsed && _text.selection.isValid;
      if (selected != _selected) setState(() => _selected = selected);
    });
    _load();
  }

  void _load() {
    final text = Diag.current?.read() ?? '';
    _text.value = TextEditingValue(text: text.trim().isEmpty ? 'Журнал пока пуст' : text.trimRight());
    // Новые записи внизу
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_vertical.hasClients) _vertical.jumpTo(_vertical.position.maxScrollExtent);
    });
  }

  void _copy({required bool all}) {
    final text = all ? _text.text : _text.selection.textInside(_text.text);
    if (text.isEmpty) return showActionToast(context, 'Сначала выделите нужные строки');
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    showActionToast(context, all ? 'Журнал скопирован' : 'Выделенное скопировано');
  }

  @override
  void dispose() {
    _text.dispose();
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final window = MediaQuery.sizeOf(context);
    const style = TextStyle(fontFamily: 'Mono1', fontFamilyFallback: ['Mono0', 'Mono1', 'Mono2', 'Mono3', 'monospace'], fontSize: 12, height: 1.6, letterSpacing: 0);
    // Строки не переносятся (white-space: pre): ширина по самой длинной
    final longest = _text.text.split('\n').fold(0, (n, line) => max(n, line.length));
    // Телефон: лист iOS, строки переносятся, выделение — системное
    if (isMobile) {
      return WindowCard(
        title: 'Журнал',
        height: 1,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: ListView(controller: _vertical, padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), children: [
              TextField(
                contextMenuBuilder: inputMenu,
                controller: _text,
                readOnly: true,
                maxLines: null,
                style: style.copyWith(color: t.text, fontSize: 12),
                decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none, constraints: BoxConstraints()),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(children: [
              Expanded(child: SettingsButton('Обновить', wide: true, onTap: () => setState(_load))),
              const SizedBox(width: 10),
              Expanded(child: SettingsButton('Копировать всё', kind: ButtonKind.solid, wide: true, onTap: () => _copy(all: true))),
            ]),
          ),
        ]),
      );
    }
    return Container(
      width: min(820, window.width - 48),
      height: min(560, window.height - 48),
      decoration: modalCard(t),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 18, 8),
          child: Row(children: [
            Expanded(child: Text('Журнал работы', style: uiText(14, 700, t.text, line: 18), textScaler: TextScaler.noScaling)),
            Hover(
              onTap: () => Navigator.of(context).pop(),
              builder: (context, hovered) => Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.hover, borderRadius: BorderRadius.circular(12)),
                child: Ic(AppIcon.close, size: 14, color: hovered ? t.text : t.muted),
              ),
            ),
          ]),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 18),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(14)),
            child: LayoutBuilder(
              builder: (context, box) => Scrollbar(
                controller: _vertical,
                child: SingleChildScrollView(
                  controller: _vertical,
                  child: Scrollbar(
                    controller: _horizontal,
                    child: SingleChildScrollView(
                      controller: _horizontal,
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: max(box.maxWidth, longest * 7.3 + 8),
                        child: TextField(
                          contextMenuBuilder: inputMenu,
                          controller: _text,
                          readOnly: true,
                          maxLines: null,
                          style: style.copyWith(color: t.text),
                          decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none, constraints: BoxConstraints()),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
          child: Row(children: [
            Expanded(
              child: Text('Выделите строки и нажмите «Копировать выделенное»',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
            ),
            const SizedBox(width: 8),
            SettingsButton('Обновить', onTap: () => setState(_load)),
            const SizedBox(width: 8),
            SettingsButton('Копировать выделенное', onTap: _selected ? () => _copy(all: false) : null),
            const SizedBox(width: 8),
            SettingsButton('Копировать всё', kind: ButtonKind.solid, onTap: () => _copy(all: true)),
          ]),
        ),
      ]),
    );
  }
}
