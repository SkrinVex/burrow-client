import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/sync/sync_engine.dart' show ReportEvent, SyncEngine;
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import '../../widgets/pill_switch.dart';
import '../settings/people_screen.dart' show explainAdminError;

String _reportTime(int ms) {
  if (ms <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final today = dt.year == now.year && dt.month == now.month && dt.day == now.day;
  if (today) return DateFormat('HH:mm').format(dt);
  return DateFormat('d MMM, HH:mm', 'ru').format(dt);
}

String _resolutionLabel(String action) => switch (action) {
  'dismiss' => 'Отклонена',
  'resolve' => 'Решена',
  'delete_message' => 'Сообщение удалено',
  'delete_chat' => 'Чат удалён',
  'warn_user' => 'Предупреждение отправлено',
  'block_user' => 'Пользователь заблокирован',
  'delete_user' => 'Аккаунт удалён',
  _ => 'Закрыта',
};

/// Очередь жалоб для администратора сервера: фильтры по статусу/типу, превью и переход в карточку.
class AdminReportsScreen extends ConsumerStatefulWidget {
  const AdminReportsScreen({super.key});

  @override
  ConsumerState<AdminReportsScreen> createState() => _AdminReportsScreenState();
}

class _AdminReportsScreenState extends ConsumerState<AdminReportsScreen> {
  static const _page = 50;

  String _status = 'open';
  String _targetType = 'all';
  List<ReportSummary>? _items;
  int _openCount = 0;
  bool _hasMore = false;
  bool _loadingMore = false;
  String? _error;
  int _request = 0;
  StreamSubscription<ReportEvent>? _eventsSub;
  SyncEngine? _subscribedEngine;

  @override
  void initState() {
    super.initState();
    ref.listenManual(engineProvider, (_, engine) => _bindEngine(engine), fireImmediately: true);
    unawaited(_load());
  }

  void _bindEngine(SyncEngine? engine) {
    if (identical(engine, _subscribedEngine)) return;
    _eventsSub?.cancel();
    _eventsSub = null;
    final switched = _subscribedEngine != null;
    _subscribedEngine = engine;
    // Обновляем список в фоне при появлении новой/закрытой жалобы или смене аккаунта.
    if (engine != null) {
      _eventsSub = engine.reportEvents.listen((_) {
        if (mounted) unawaited(_load());
      });
    }
    if (switched && mounted) {
      setState(() {
        _items = null;
        _hasMore = false;
        _error = null;
      });
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _eventsSub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final req = ++_request;
    if (more) setState(() => _loadingMore = true);
    try {
      if (!await api.supports(ServerFeatures.reports)) {
        if (mounted && req == _request) {
          setState(() {
            _hasMore = false;
            _error = 'Жалобы не поддерживаются этим сервером';
          });
        }
        return;
      }
      final before = more && (_items?.isNotEmpty ?? false) ? _items!.last.createdAt : 0;
      final res = await api.adminReports(status: _status, targetType: _targetType, before: before, limit: _page);
      if (!mounted || req != _request) return;
      ref.read(engineProvider)?.setOpenReportsCount(res.openCount);
      final List<ReportSummary> nextItems;
      if (more && _items != null) {
        final seen = _items!.map((e) => e.id).toSet();
        nextItems = [..._items!, ...res.reports.where((e) => seen.add(e.id))];
      } else {
        nextItems = res.reports;
      }
      setState(() {
        _openCount = res.openCount;
        _items = nextItems;
        _hasMore = res.reports.length >= _page;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted || req != _request) return;
      final msg = explainAdminError(e);
      if (more && _items != null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
      } else {
        setState(() => _error = msg);
      }
    } catch (_) {
      if (!mounted || req != _request) return;
      const msg = 'Не удалось загрузить жалобы';
      if (more && _items != null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text(msg)));
      } else {
        setState(() => _error = msg);
      }
    } finally {
      if (mounted && req == _request) setState(() => _loadingMore = false);
    }
  }

  Future<void> _open(ReportSummary r) async {
    await context.push('/settings/reports/${Uri.encodeComponent(r.id)}');
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final items = _items;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('Жалобы'),
            if (_openCount > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: c.errorContainer, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  '$_openCount',
                  style: t.textTheme.labelMedium?.copyWith(color: c.onErrorContainer, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: readablePadding(context, top: 8),
          children: [
            Panel(
              padding: const EdgeInsets.all(10),
              child: PillSwitch<String>(
                options: const [('open', 'Открытые'), ('resolved', 'Решённые'), ('dismissed', 'Отклонённые')],
                value: _status,
                onChanged: (v) {
                  if (v == _status) return;
                  setState(() {
                    _status = v;
                    _items = null;
                    _hasMore = false;
                    _error = null;
                  });
                  unawaited(_load());
                },
              ),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (code, label) in const [
                    ('all', 'Все'),
                    ('message', 'Сообщения'),
                    ('chat', 'Чаты и каналы'),
                    ('user', 'Люди'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: _targetType == code,
                        onSelected: (sel) {
                          if (!sel || _targetType == code) return;
                          setState(() {
                            _targetType = code;
                            _items = null;
                            _hasMore = false;
                            _error = null;
                          });
                          unawaited(_load());
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Panel(
                child: Column(
                  children: [
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.error),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.tonal(onPressed: _load, child: const Text('Повторить')),
                  ],
                ),
              )
            else if (items == null)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (items.isEmpty)
              Panel(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
                child: Column(
                  children: [
                    Icon(
                      _status == 'open' ? Icons.verified_user_outlined : Icons.inbox_outlined,
                      size: 44,
                      color: c.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _status == 'open' ? 'Открытых жалоб нет' : 'Здесь пока пусто',
                      style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _status == 'open'
                          ? 'Когда пользователи отправят жалобу на сообщение, чат или аккаунт, она появится здесь.'
                          : 'В выбранном фильтре нет записей.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                  ],
                ),
              )
            else ...[
              for (final r in items) ...[_ReportCard(report: r, onTap: () => _open(r)), const SizedBox(height: 8)],
              if (_hasMore)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: _loadingMore
                        ? const CircularProgressIndicator()
                        : OutlinedButton(onPressed: () => _load(more: true), child: const Text('Показать ещё')),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report, required this.onTap});

  final ReportSummary report;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final r = report;
    final avatar = r.targetChat?.avatarMedia ?? r.targetUser?.avatarMedia;
    final reporterTitle = r.reporter?.title ?? 'Пользователь';

    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Avatar(
                title: r.displayTitle,
                seed: r.targetId,
                mediaId: avatar,
                icon: r.targetType == 'chat'
                    ? (r.targetChat?.isChannel == true ? Icons.campaign_rounded : Icons.group_rounded)
                    : (r.targetType == 'message' ? Icons.chat_bubble_outline_rounded : null),
                size: 42,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            r.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _reportTime(r.createdAt),
                          style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${r.typeLabel} · от $reporterTitle',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _Tag(
                label: r.reasonEnum.title,
                bg: r.isOpen ? c.errorContainer : c.surfaceContainerHighest,
                fg: r.isOpen ? c.onErrorContainer : c.onSurfaceVariant,
              ),
              if (!r.isOpen)
                _Tag(
                  label: _resolutionLabel(r.resolutionAction),
                  bg: r.isDismissed ? c.surfaceContainerHighest : c.primaryContainer,
                  fg: r.isDismissed ? c.onSurfaceVariant : c.onPrimaryContainer,
                ),
              if (r.sameTargetOpenCount > 1)
                _Tag(
                  label: '+${r.sameTargetOpenCount - 1} похожих',
                  bg: c.secondaryContainer,
                  fg: c.onSecondaryContainer,
                ),
            ],
          ),
          if (r.preview.isNotEmpty || r.details.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                [if (r.preview.isNotEmpty) r.preview, if (r.details.isNotEmpty) '«${r.details}»'].join('\n'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodySmall,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w600),
    ),
  );
}
