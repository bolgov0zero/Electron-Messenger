// Меню выделенного текста в поле сообщения на iPhone — системное (iOS 16+), форматирование живёт прямо в нём:
// «Стиль» открывает в том же меню «Жирный / Курсив / Моно / Скрытый / Блок кода». Отдельной панели на телефоне нет.
import 'package:material_ui/material_ui.dart';

import '../../core/rich_text.dart';
import '../../platform/app_shell.dart';
import '../rich_input.dart';

/// Открыто ли в меню поле стилей.
final _styling = Expando<bool>();

class FormatMenu extends StatefulWidget {
  const FormatMenu({super.key, required this.state, required this.document, this.onPaste});

  final EditableTextState state;
  final RichDocument document;

  /// Своя вставка: берёт из буфера и картинку.
  final VoidCallback? onPaste;

  @override
  State<FormatMenu> createState() => _FormatMenuState();
}

class _FormatMenuState extends State<FormatMenu> {
  /// Картинка в буфере: системный пункт «Вставить» вставляет только текст.
  var _image = false;

  @override
  void initState() {
    super.initState();
    shellCall<bool>('clipboardHasImage').then((has) {
      if (mounted && has == true) setState(() => _image = true);
    });
  }

  void _style(int? bit) {
    _styling[widget.document] = false;
    if (bit == null) {
      widget.document.toggleBlock();
    } else {
      widget.document.toggle(bit);
    }
    widget.state.hideToolbar();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final selected = !state.textEditingValue.selection.isCollapsed;
    final styling = selected && (_styling[widget.document] ?? false);
    final List<IOSSystemContextMenuItem> items;
    if (styling) {
      items = [
        IOSSystemContextMenuItemCustom(title: 'Жирный', onPressed: () => _style(Mark.bold)),
        IOSSystemContextMenuItemCustom(title: 'Курсив', onPressed: () => _style(Mark.italic)),
        IOSSystemContextMenuItemCustom(title: 'Моно', onPressed: () => _style(Mark.code)),
        IOSSystemContextMenuItemCustom(title: 'Скрытый', onPressed: () => _style(Mark.secret)),
        IOSSystemContextMenuItemCustom(title: 'Блок кода', onPressed: () => _style(null)),
      ];
    } else {
      items = [...SystemContextMenu.getDefaultItems(state)];
      if (selected) {
        // Сразу после «Вырезать» и «Копировать» — чтобы был виден без пролистывания
        final at = items.length < 2 ? items.length : 2;
        items.insert(
            at,
            IOSSystemContextMenuItemCustom(
                title: 'Стиль',
                onPressed: () {
                  _styling[widget.document] = true;
                  // Нажатие пункта закрывает меню; когда оно закрылось, открываем снова — уже со стилями
                  Future<void>.delayed(const Duration(milliseconds: 250), () {
                    if (!state.mounted) return;
                    state.hideToolbar(false);
                    state.showToolbar();
                  });
                }));
      }
      if (_image && widget.onPaste != null) {
        items.add(IOSSystemContextMenuItemCustom(
            title: 'Вставить фото',
            onPressed: () {
              state.hideToolbar();
              widget.onPaste!();
            }));
      }
    }
    return SystemContextMenu.editableText(key: ValueKey(styling), editableTextState: state, items: items);
  }
}

/// Меню закрыли, ничего не выбрав: в следующий раз снова обычное.
void resetFormatMenu(RichDocument document) => _styling[document] = false;
