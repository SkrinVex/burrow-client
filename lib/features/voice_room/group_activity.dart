import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/server_features.dart';
import 'activity.dart';

final groupActivityProvider = StreamProvider.autoDispose.family<List<GroupEvent>, String>((ref, chat) {
  if (!ref.watch(activeSupportsProvider(ServerFeatures.groupActivity))) return Stream.value(const []);
  final api = ref.watch(apiProvider);
  if (api == null) return Stream.value(const []);
  return pollWhileVisible(ref, () async {
    final raw = await api.groupActivity(chat);
    return [
      for (final row in raw)
        if (row['at'] is int && row['kind'] is String)
          GroupEvent(row['at'] as int, row['kind'] as String, row['username'] as String? ?? ''),
    ];
  });
});

class GroupEvent {
  const GroupEvent(this.at, this.kind, this.username);
  final int at;
  final String kind, username;
  String get text {
    final name = username.isEmpty ? 'Удалённый аккаунт' : '@$username';
    return switch (kind) {
      'voice_start' => '$name начинает голосовой чат',
      'voice_end' => 'Голосовой чат завершён',
      'voice_join' => '$name в голосовой комнате',
      'voice_leave' => '$name покидает голосовую комнату',
      'join' => '$name вступает в группу',
      'leave' => '$name выходит из группы',
      'removed' => 'Участник исключён из группы · $name',
      _ => '',
    };
  }

  // Между соседними сообщениями. Служебные события не меняют chat_seq,
  // позиции прокрутки, отметки прочтения и счётчики непрочитанных.
  static Map<int, List<GroupEvent>> positions(List<GroupEvent> events, List<int> times, {required bool hasOlder}) {
    final result = <int, List<GroupEvent>>{};
    var i = 0;
    for (final e in events) {
      if (e.text.isEmpty) continue;
      while (i < times.length && times[i] <= e.at) {
        i++;
      }
      if (i == 0 && times.isNotEmpty && hasOlder) continue;
      (result[i] ??= []).add(e);
    }
    return result;
  }
}

class EventPill extends StatelessWidget {
  const EventPill(this.event, {super.key});
  final GroupEvent event;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), c = t.colorScheme;
    final date = DateTime.fromMillisecondsSinceEpoch(event.at);
    final time = DateFormat(DateUtils.isSameDay(date, DateTime.now()) ? 'HH:mm' : 'dd.MM · HH:mm').format(date);
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              event.kind.startsWith('voice_')
                  ? Icons.graphic_eq_rounded
                  : event.kind == 'join'
                  ? Icons.person_add_alt_1_rounded
                  : Icons.person_remove_outlined,
              size: 16,
              color: c.primary,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                event.text,
                textAlign: TextAlign.center,
                style: t.textTheme.labelMedium?.copyWith(color: c.onSurface),
              ),
            ),
            const SizedBox(width: 8),
            Text(time, style: t.textTheme.labelSmall?.copyWith(color: c.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
