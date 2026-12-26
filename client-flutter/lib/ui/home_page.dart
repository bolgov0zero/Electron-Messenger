import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/models.dart';
import '../core/socket.dart';

/// Пока только список чатов и состояние связи: этап 1 доказывает вход и живые события. Лента — этап 2.
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.account});

  final AccountSession account;

  Future<void> _logout(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти из учётной записи?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Выйти')),
        ],
      ),
    );
    if (sure == true) await account.logout(intentional: true);
  }

  @override
  Widget build(BuildContext context) {
    final session = account.session!;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Row(children: [
        SizedBox(
          width: 320,
          child: Material(
            color: scheme.surface,
            child: Column(children: [
              ListTile(
                title: Text(session.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(session.server),
                trailing: IconButton(tooltip: 'Выйти', icon: const Icon(Icons.logout), onPressed: () => _logout(context)),
              ),
              if (account.link != LinkState.online)
                Container(
                  width: double.infinity,
                  color: scheme.errorContainer,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Text('Нет связи с сервером, подключаюсь…', style: TextStyle(color: scheme.onErrorContainer)),
                ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: account.chats.length,
                  itemBuilder: (context, i) => _ChatRow(chat: account.chats[i], myId: session.userId),
                ),
              ),
            ]),
          ),
        ),
        const VerticalDivider(width: 1),
        const Expanded(child: Center(child: Text('Переписка появится на следующем этапе'))),
      ]),
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({required this.chat, required this.myId});

  final Chat chat;
  final int myId;

  String get _time {
    if (chat.lastSentAt == 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(chat.lastSentAt * 1000);
    String two(int v) => v.toString().padLeft(2, '0');
    final now = DateTime.now();
    final today = t.year == now.year && t.month == now.month && t.day == now.day;
    return today ? '${two(t.hour)}:${two(t.minute)}' : '${two(t.day)}.${two(t.month)}';
  }

  @override
  Widget build(BuildContext context) {
    final title = chat.title(myId);
    return ListTile(
      leading: CircleAvatar(child: Text(title.characters.take(1).toString().toUpperCase())),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(chat.preview(myId), maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, spacing: 4, children: [
        Text(_time, style: Theme.of(context).textTheme.labelSmall),
        if (chat.unread > 0) Badge(label: Text(chat.unread > 999 ? '999+' : '${chat.unread}')),
      ]),
    );
  }
}
