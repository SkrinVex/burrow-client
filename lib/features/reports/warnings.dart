import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';

final pendingWarningsProvider = FutureProvider.autoDispose<List<ModerationWarning>>((ref) async {
  if (!ref.watch(activeSupportsProvider(ServerFeatures.warnings))) return [];
  final api = ref.watch(apiProvider);
  if (api == null) return [];
  ref.watch(connStateProvider.select((state) => state.value));
  final sub = ref.watch(engineProvider)?.ephemeral.where((e) => e.type == 'moderation.refresh').listen((_) {
    if (ref.mounted) ref.invalidateSelf();
  });
  ref.onDispose(() => sub?.cancel());
  try {
    return await api.warnings();
  } catch (_) {
    final timer = Timer(const Duration(seconds: 30), ref.invalidateSelf);
    ref.onDispose(timer.cancel);
    return [];
  }
});

class WarningBanner extends ConsumerWidget {
  const WarningBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(pendingWarningsProvider).value;
    if (list == null || list.isEmpty) return const SizedBox.shrink();
    final c = Theme.of(context).colorScheme;
    final warning = list.last;
    return Material(
      color: c.errorContainer,
      child: ListTile(
        textColor: c.onErrorContainer,
        iconColor: c.onErrorContainer,
        leading: const Icon(Icons.gpp_maybe_outlined),
        title: Text(list.length == 1 ? 'Предупреждение от администрации' : 'Предупреждения · ${list.length}'),
        subtitle: const Text('Нажмите, чтобы прочитать'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          final api = ref.read(apiProvider);
          if (api == null) return;
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              scrollable: true,
              title: const Text('Предупреждение'),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Администрация сервера · ${warning.date}', style: Theme.of(ctx).textTheme.labelMedium),
                  const SizedBox(height: 12),
                  SelectableText(warning.comment),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Позже')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ознакомился')),
              ],
            ),
          );
          if (ok != true || !context.mounted || ref.read(apiProvider) != api) return;
          try {
            await api.ackWarning(warning.id);
            if (context.mounted) ref.invalidate(pendingWarningsProvider);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('Не удалось подтвердить прочтение. Попробуйте ещё раз.')));
            }
          }
        },
      ),
    );
  }
}

extension on ModerationWarning {
  String get date => DateFormat('dd.MM.yyyy HH:mm').format(DateTime.fromMillisecondsSinceEpoch(at));
}

Future<bool> issueWarning(
  BuildContext context,
  ApiClient api,
  String id,
  String username, {
  String? reportId,
  String note = '',
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _WarningDialog(api, id, username, reportId, note),
  );
  return result == true;
}

class _WarningDialog extends StatefulWidget {
  const _WarningDialog(this.api, this.id, this.username, this.reportId, this.note);
  final ApiClient api;
  final String id, username, note;
  final String? reportId;
  @override
  State<_WarningDialog> createState() => _WarningDialogState();
}

class _WarningDialogState extends State<_WarningDialog> {
  final text = TextEditingController();
  late final history = widget.api.warnings(userId: widget.id);
  bool busy = false;
  String? error;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> send() async {
    if (busy) return;
    final comment = text.text.trim();
    if (comment.isEmpty) {
      setState(() => error = 'Укажите причину предупреждения');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (widget.reportId != null) {
        await widget.api.adminResolveReport(
          widget.reportId!,
          action: 'warn_user',
          note: widget.note,
          comment: comment,
          closeRelated: false,
        );
      } else {
        await widget.api.warnUser(widget.id, comment);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiException ? e.message : 'Проверьте историю предупреждений перед повторной отправкой.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Выдать предупреждение'),
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Для @${widget.username}', style: t.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                widget.reportId == null ? 'Пользователь увидит ваш комментарий. Блокировки не будет.' : 'Пользователь увидит только этот комментарий. Жалоба будет закрыта, остальные останутся открытыми.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: text,
                enabled: !busy,
                maxLength: 500,
                minLines: 3,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Комментарий для пользователя',
                  hintText: 'Что нарушено и как это исправить',
                ),
              ),
              if (error != null) Text(error!, style: TextStyle(color: t.colorScheme.error)),
              FutureBuilder<List<ModerationWarning>>(
                future: history,
                builder: (_, snap) {
                  if (snap.hasError) return const Text('История недоступна');
                  final rows = snap.data;
                  if (rows == null) return const LinearProgressIndicator();
                  if (rows.isEmpty) return const Text('Предыдущих предупреждений нет');
                  return ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Последние предупреждения'),
                    children: [
                      for (final w in rows)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(w.comment),
                          subtitle: Text('${w.date} · ${w.read ? 'Прочитано' : 'Не подтверждено'}'),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Отмена')),
          FilledButton(onPressed: busy ? null : send, child: Text(busy ? 'Отправка…' : 'Отправить')),
        ],
      ),
    );
  }
}
