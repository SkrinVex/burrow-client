import 'package:intl/intl.dart';

/// «в сети», «был(а) 5 минут назад», «был(а) вчера в 21:40» — как в Telegram.
/// Пол собеседника неизвестен, поэтому «был(а)».
String lastSeenLabel({required bool online, required int lastSeen, bool hidden = false, DateTime? now}) {
  if (online) return 'в сети';
  if (hidden) return 'был(а) недавно';
  if (lastSeen <= 0) return 'не в сети';
  final n = now ?? DateTime.now();
  final t = DateTime.fromMillisecondsSinceEpoch(lastSeen);
  final d = n.difference(t);
  if (d.inSeconds < 60) return 'был(а) только что';
  if (d.inMinutes < 60) return 'был(а) ${_plural(d.inMinutes, 'минуту', 'минуты', 'минут')} назад';
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  final hm = DateFormat.Hm().format(t);
  if (day == today) return 'был(а) сегодня в $hm';
  if (today.difference(day).inDays == 1) return 'был(а) вчера в $hm';
  if (n.year == t.year) return 'был(а) ${DateFormat('d MMMM', 'ru').format(t)} в $hm';
  return 'был(а) ${DateFormat('dd.MM.yyyy').format(t)}';
}

String _plural(int n, String one, String few, String many) {
  final m10 = n % 10, m100 = n % 100;
  final w = m10 == 1 && m100 != 11
      ? one
      : m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)
      ? few
      : many;
  return '$n $w';
}

/// «3 участника», «21 участник».
String membersLabel(int n, {bool channel = false}) =>
    channel ? _plural(n, 'подписчик', 'подписчика', 'подписчиков') : _plural(n, 'участник', 'участника', 'участников');
