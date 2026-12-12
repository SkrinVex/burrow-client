import 'package:material_ui/material_ui.dart';

/// Подтверждение удаления группы или канала у всех. [moderator] — удаляет администратор сервера.
Future<bool?> confirmDeleteChat(
  BuildContext context, {
  required bool channel,
  required bool moderator,
  bool public = false,
}) {
  final what = channel ? 'канал' : 'группу';
  return showDialog<bool>(
    context: context,
    builder: (context) {
      final t = Theme.of(context);
      return AlertDialog(
        title: Text('Удалить $what?'),
        content: Text(
          [
            channel
                ? 'Канал пропадёт у всех подписчиков вместе со всеми постами.'
                : 'Группа пропадёт у всех участников вместе со всей перепиской.',
            public
                ? 'Публичное имя освободится, ссылки-приглашения перестанут работать. Отменить это нельзя.'
                : 'Ссылки-приглашения перестанут работать. Отменить это нельзя.',
            if (moderator) 'Вы удаляете как администратор сервера.',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: t.colorScheme.error, foregroundColor: t.colorScheme.onError),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      );
    },
  );
}
