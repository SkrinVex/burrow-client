import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/server_features.dart';

/// Один опрос для всех видимых групп. Не запрашиваем данные в фоне.
final activeRoomsProvider = StreamProvider.autoDispose<Map<String, int>>((ref) {
  if (!ref.watch(activeSupportsProvider(ServerFeatures.voiceMix))) return Stream.value(const {});
  final api = ref.watch(apiProvider);
  if (api == null) return Stream.value(const {});
  return pollWhileVisible(ref, api.activeVoiceRooms, onError: const {});
});
Stream<T> pollWhileVisible<T>(Ref ref, Future<T> Function() fetch, {T? onError}) {
  final stream = StreamController<T>();
  Timer? timer;
  var busy = false, visible = true;
  bool foreground() =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  Future<void> refresh() async {
    timer?.cancel();
    if (!visible || !foreground() || busy || stream.isClosed) return;
    busy = true;
    try {
      final counts = await fetch();
      if (!stream.isClosed) stream.add(counts);
    } catch (_) {
      if (!stream.isClosed && onError != null) stream.add(onError);
    } finally {
      busy = false;
      if (!stream.isClosed && visible && foreground()) timer = Timer(const Duration(seconds: 10), refresh);
    }
  }

  final life = AppLifecycleListener(onStateChange: (_) => refresh());
  ref.onCancel(() {
    visible = false;
    timer?.cancel();
  });
  ref.onResume(() {
    visible = true;
    unawaited(refresh());
  });
  ref.onDispose(() {
    timer?.cancel();
    life.dispose();
    unawaited(stream.close());
  });
  unawaited(refresh());
  return stream.stream;
}

class VoiceActivity extends ConsumerWidget {
  const VoiceActivity(this.chatId, {super.key, this.onJoin});
  final String chatId;
  final VoidCallback? onJoin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(activeRoomsProvider.select((a) => a.value?[chatId] ?? 0));
    if (count == 0) return const SizedBox.shrink();
    final t = Theme.of(context);
    final c = t.colorScheme;
    final label = 'В голосовой комнате · $count';
    if (onJoin == null) {
      return Semantics(
        label: label,
        excludeSemantics: true,
        child: Container(
          margin: const EdgeInsets.only(left: 5),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: c.primaryContainer, borderRadius: BorderRadius.circular(16)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.graphic_eq_rounded, size: 15, color: c.onPrimaryContainer),
              const SizedBox(width: 3),
              Text(
                '$count',
                style: t.textTheme.labelMedium?.copyWith(color: c.onPrimaryContainer, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      );
    }
    return Material(
      color: c.primaryContainer,
      child: InkWell(
        onTap: onJoin,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Icon(Icons.graphic_eq_rounded, color: c.onPrimaryContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(label, style: t.textTheme.titleSmall?.copyWith(color: c.onPrimaryContainer)),
                ),
                Text('Открыть', style: t.textTheme.labelLarge?.copyWith(color: c.onPrimaryContainer)),
                Icon(Icons.chevron_right_rounded, color: c.onPrimaryContainer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
