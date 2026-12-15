import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';

String _formatReadTime(int ms) {
  if (ms <= 0) return 'Прочитано';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final today = dt.year == now.year && dt.month == now.month && dt.day == now.day;
  final hm = DateFormat('HH:mm').format(dt);
  if (today) return hm;
  return DateFormat("d MMM 'в' HH:mm", 'ru').format(dt);
}

String _readerPlural(int n) {
  final m10 = n % 10;
  final m100 = n % 100;
  if (m10 == 1 && m100 != 11) return '$n прочитал';
  return '$n прочитали';
}

/// Компактная плашка в контекстном меню своего сообщения: сразу показывает кто прочитал,
/// а нажатие открывает подробный список.
class ReadReceiptsMenuTile extends StatefulWidget {
  const ReadReceiptsMenuTile({
    super.key,
    required this.api,
    required this.messageId,
    required this.direct,
    this.voice = false,
    this.videoNote = false,
    this.onLoaded,
    required this.onTap,
  });

  final ApiClient api;
  final String messageId;
  final bool direct;
  final bool voice;
  final bool videoNote;
  final ValueChanged<MessageReads>? onLoaded;
  final VoidCallback onTap;

  @override
  State<ReadReceiptsMenuTile> createState() => _ReadReceiptsMenuTileState();
}

class _ReadReceiptsMenuTileState extends State<ReadReceiptsMenuTile> {
  MessageReads? _data;
  bool _loading = true;
  bool _failed = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant ReadReceiptsMenuTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messageId != widget.messageId || oldWidget.api != widget.api) {
      _data = null;
      _loading = true;
      _failed = false;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    try {
      final res = await widget.api.messageReads(widget.messageId);
      if (!mounted || gen != _loadGen) return;
      widget.onLoaded?.call(res);
      setState(() {
        _data = res;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final data = _data;

    final String title;
    final IconData icon;
    if (_loading) {
      title = 'Данные о прочтении…';
      icon = Icons.visibility_outlined;
    } else if (_failed || data == null) {
      title = 'Данные о прочтении';
      icon = Icons.visibility_outlined;
    } else if (widget.direct) {
      if (data.readers.isEmpty) {
        title = 'Ещё не прочитано';
        icon = Icons.done_rounded;
      } else {
        final r = data.readers.first;
        icon = Icons.done_all_rounded;
        if (r.listenedAt > 0 && (widget.voice || widget.videoNote)) {
          final kind = widget.videoNote ? 'Просмотрено' : 'Прослушано';
          title = '$kind · ${_formatReadTime(r.listenedAt)}';
        } else if (r.readAt > 0) {
          title = 'Прочитано · ${_formatReadTime(r.readAt)}';
        } else {
          title = 'Прочитано';
        }
      }
    } else {
      if (data.readCount <= 0) {
        title = 'Ещё никто не прочитал';
        icon = Icons.done_rounded;
      } else {
        icon = Icons.done_all_rounded;
        title = '${_readerPlural(data.readCount)} из ${data.totalOthers}';
      }
    }

    final readers = data?.readers ?? const <MessageReader>[];
    final preview = readers.take(3).toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: c.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 20, color: (data?.readCount ?? 0) > 0 ? c.primary : c.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (_loading)
                  const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                else if (preview.isNotEmpty) ...[
                  _MiniAvatarStack(readers: preview),
                  const SizedBox(width: 6),
                  Icon(Icons.chevron_right_rounded, size: 20, color: c.onSurfaceVariant),
                ] else
                  Icon(Icons.chevron_right_rounded, size: 20, color: c.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniAvatarStack extends StatelessWidget {
  const _MiniAvatarStack({required this.readers});

  final List<MessageReader> readers;

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).colorScheme.surfaceContainerHigh;
    const size = 24.0;
    const step = 16.0;
    final width = size + (readers.length - 1) * step;
    return SizedBox(
      width: width,
      height: size,
      child: Stack(
        children: [
          for (var i = readers.length - 1; i >= 0; i--)
            Positioned(
              left: i * step,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: bg, width: 1.5),
                ),
                child: Avatar(
                  title: readers[i].user.title,
                  seed: readers[i].user.id,
                  mediaId: readers[i].user.avatarMedia,
                  size: size - 3,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Подробный экран снизу с полным списком участников, прочитавших сообщение.
Future<void> showMessageInfoSheet(
  BuildContext context, {
  required ApiClient api,
  required String messageId,
  required bool direct,
  bool voice = false,
  bool videoNote = false,
  MessageReads? initial,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheetCtx) => _MessageInfoSheet(
    api: api,
    messageId: messageId,
    direct: direct,
    voice: voice,
    videoNote: videoNote,
    initial: initial,
    onOpenUser: (address) {
      Navigator.pop(sheetCtx);
      if (context.mounted) unawaited(context.push('/user/${Uri.encodeComponent(address)}'));
    },
  ),
);

class _MessageInfoSheet extends StatefulWidget {
  const _MessageInfoSheet({
    required this.api,
    required this.messageId,
    required this.direct,
    required this.voice,
    required this.videoNote,
    required this.initial,
    required this.onOpenUser,
  });

  final ApiClient api;
  final String messageId;
  final bool direct;
  final bool voice;
  final bool videoNote;
  final MessageReads? initial;
  final ValueChanged<String> onOpenUser;

  @override
  State<_MessageInfoSheet> createState() => _MessageInfoSheetState();
}

class _MessageInfoSheetState extends State<_MessageInfoSheet> {
  MessageReads? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _data = widget.initial;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final fresh = await widget.api.messageReads(widget.messageId, limit: 200);
      if (mounted) {
        setState(() {
          _data = fresh;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted && _data == null) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && _data == null) setState(() => _error = 'Не удалось загрузить данные');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final data = _data;
    final mediaAction = widget.videoNote ? 'Просмотрено' : 'Прослушано';

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520, maxHeight: MediaQuery.sizeOf(context).height * 0.72),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Данные сообщения',
                      style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (data != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: data.readCount > 0 ? c.primary.withValues(alpha: 0.14) : c.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            data.readCount > 0 ? Icons.done_all_rounded : Icons.done_rounded,
                            size: 16,
                            color: data.readCount > 0 ? c.primary : c.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            widget.direct
                                ? (data.readCount > 0 ? 'Прочитано' : 'Доставлено')
                                : '${data.readCount} из ${data.totalOthers}',
                            style: t.textTheme.labelMedium?.copyWith(
                              color: data.readCount > 0 ? c.primary : c.onSurfaceVariant,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.error),
                  ),
                )
              else if (data == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (data.readers.isEmpty)
                Panel(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
                  child: Row(
                    children: [
                      Icon(Icons.mark_chat_unread_outlined, color: c.onSurfaceVariant),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          widget.direct
                              ? 'Собеседник ещё не прочитал это сообщение'
                              : 'Пока никто не прочитал это сообщение',
                          style: TextStyle(color: c.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: Panel(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: data.readers.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, indent: 68, color: c.outlineVariant.withValues(alpha: 0.4)),
                      itemBuilder: (_, i) {
                        final r = data.readers[i];
                        final u = r.user;
                        final readText = r.readAt > 0 ? 'Прочитано · ${_formatReadTime(r.readAt)}' : 'Прочитано';
                        final showListened = r.listenedAt > 0 && (widget.voice || widget.videoNote);
                        final subtitle = showListened
                            ? '$mediaAction · ${_formatReadTime(r.listenedAt)}\n$readText'
                            : readText;
                        final canOpen = !u.deleted && u.address.isNotEmpty;
                        return ListTile(
                          leading: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, size: 42),
                          title: Text(u.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(subtitle, style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                          isThreeLine: showListened,
                          trailing: showListened
                              ? Icon(
                                  widget.videoNote ? Icons.play_circle_outline_rounded : Icons.hearing_rounded,
                                  size: 20,
                                  color: c.primary,
                                )
                              : null,
                          onTap: canOpen ? () => widget.onOpenUser(u.address) : null,
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
