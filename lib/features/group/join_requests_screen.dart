import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';

/// Заявки на вступление: список с сервера, перечитывается по живым событиям
/// chat.join_request / chat.join_request_resolved. Заодно уточняет счётчик в движке.
final joinRequestsProvider = FutureProvider.autoDispose.family<List<JoinRequest>, String>((ref, chatId) async {
  final api = ref.watch(apiProvider);
  final engine = ref.watch(engineProvider);
  if (api == null) return const [];
  final list = await api.joinRequests(chatId);
  if (!ref.mounted) return list;
  engine?.setPendingRequests(chatId, [for (final r in list) r.user.id]);
  // Подписка — после своего же обновления счётчика, иначе он перезапускал бы загрузку.
  final sub = engine?.requestChanges.where((id) => id == chatId).listen((_) => ref.invalidateSelf());
  ref.onDispose(() => sub?.cancel());
  return list;
});

class JoinRequestsScreen extends ConsumerStatefulWidget {
  const JoinRequestsScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<JoinRequestsScreen> createState() => _JoinRequestsScreenState();
}

class _JoinRequestsScreenState extends ConsumerState<JoinRequestsScreen> {
  // Решённые здесь же: скрываем сразу, не дожидаясь ответа и события.
  final _done = <String>{};

  Future<void> _decide(JoinRequest r, {required bool approve}) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _done.add(r.user.id));
    try {
      await api.decideJoinRequest(widget.chatId, r.user.id, approve: approve);
      final channel = ref.read(chatInfoProvider(widget.chatId)).value?.type == 'channel';
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            approve ? '${r.user.title} теперь в ${channel ? 'канале' : 'группе'}' : 'Заявка ${r.user.title} отклонена',
          ),
        ),
      );
      if (approve) ref.invalidate(membersProvider(widget.chatId));
    } on ApiException catch (e) {
      if (mounted) setState(() => _done.remove(r.user.id));
      // Заявку уже решил другой админ или её отменили — просто обновим список.
      if (e.status == 404) {
        ref.invalidate(joinRequestsProvider(widget.chatId));
      } else {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      if (mounted) setState(() => _done.remove(r.user.id));
      messenger.showSnackBar(const SnackBar(content: Text('Нет связи с сервером')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final res = ref.watch(joinRequestsProvider(widget.chatId));
    final domain = ref.watch(sessionProvider).value?.domain ?? '';
    final list = [
      for (final r in res.value ?? const <JoinRequest>[])
        if (!_done.contains(r.user.id)) r,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Заявки')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(joinRequestsProvider(widget.chatId).future),
        child: res.isLoading && !res.hasValue
            ? const Center(child: CircularProgressIndicator())
            : res.hasError && !res.hasValue
            ? ListView(
                padding: readablePadding(context),
                children: [
                  Panel(
                    child: Row(
                      children: [
                        Expanded(child: Text(res.error is ApiException ? '${res.error}' : 'Не удалось загрузить')),
                        TextButton(
                          onPressed: () => ref.invalidate(joinRequestsProvider(widget.chatId)),
                          child: const Text('Повторить'),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : list.isEmpty
            ? ListView(
                padding: readablePadding(context, top: 80),
                children: [
                  Icon(Icons.how_to_reg_outlined, size: 64, color: t.colorScheme.onSurfaceVariant),
                  const SizedBox(height: 12),
                  Text('Заявок нет', textAlign: TextAlign.center, style: t.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Когда кто-то попросится вступить, заявка появится здесь.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                  ),
                ],
              )
            : ListView(
                padding: readablePadding(context),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: Text(
                      'Смахните вправо, чтобы принять, влево — чтобы отклонить.',
                      style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ),
                  Panel(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (final r in list)
                          Dismissible(
                            key: ValueKey(r.user.id),
                            background: _swipeBg(context, approve: true),
                            secondaryBackground: _swipeBg(context, approve: false),
                            onDismissed: (d) => _decide(r, approve: d == DismissDirection.startToEnd),
                            child: _RequestTile(
                              r: r,
                              domain: domain,
                              onApprove: () => _decide(r, approve: true),
                              onDecline: () => _decide(r, approve: false),
                              onOpen: () => unawaited(context.push('/user/${Uri.encodeComponent(r.user.address)}')),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _swipeBg(BuildContext context, {required bool approve}) {
    final c = Theme.of(context).colorScheme;
    return Container(
      color: approve ? c.primaryContainer : c.errorContainer,
      alignment: approve ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            approve ? Icons.check_rounded : Icons.close_rounded,
            color: approve ? c.onPrimaryContainer : c.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Text(
            approve ? 'Принять' : 'Отклонить',
            style: TextStyle(color: approve ? c.onPrimaryContainer : c.onErrorContainer),
          ),
        ],
      ),
    );
  }
}

/// «сегодня в 14:05» / «12 дек. в 9:30».
String _when(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final today = d.year == now.year && d.month == now.month && d.day == now.day;
  return today ? 'сегодня в ${DateFormat('HH:mm').format(d)}' : DateFormat("d MMM 'в' HH:mm", 'ru').format(d);
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({
    required this.r,
    required this.domain,
    required this.onApprove,
    required this.onDecline,
    required this.onOpen,
  });

  final JoinRequest r;
  final String domain;
  final VoidCallback onApprove;
  final VoidCallback onDecline;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final via = r.via == 'link' ? 'по ссылке' : 'по публичному имени';
    return ListTile(
      onTap: onOpen,
      leading: Avatar(title: r.user.title, seed: r.user.id, mediaId: r.user.avatarMedia, size: 42),
      title: Text(r.user.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${displayAddress(r.user.address, domain)} · ${_when(r.createdAt)} · $via',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Отклонить',
            icon: Icon(Icons.close_rounded, color: t.colorScheme.error),
            onPressed: onDecline,
          ),
          // Цвет значка явно: ListTile красит значки в trailing приглушённым цветом.
          IconButton.filled(
            tooltip: 'Принять',
            icon: Icon(Icons.check_rounded, color: t.colorScheme.onPrimary),
            onPressed: onApprove,
          ),
        ],
      ),
    );
  }
}
