import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/server_features.dart';
import '../reports/warnings.dart';
import '../../core/api/models.dart';
import '../../core/text/last_seen.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';

/// Понятный текст ошибки управления людьми.
String explainAdminError(ApiException e) => switch (e.code) {
  'admin_network' =>
    'Управление сервером открыто только из сетей, которые указал владелец сервера — например, через VPN.',
  'forbidden' => 'Это может только администратор сервера.',
  _ => e.message,
};

/// Люди на сервере: поиск, кто в сети, кто заблокирован, кто админ.
class PeopleScreen extends ConsumerStatefulWidget {
  const PeopleScreen({super.key});

  @override
  ConsumerState<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends ConsumerState<PeopleScreen> {
  static const _page = 50;

  final _query = TextEditingController();
  Timer? _debounce;
  List<Account>? _items;
  int _total = 0;
  bool _loadingMore = false;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final req = ++_request;
    if (more) setState(() => _loadingMore = true);
    try {
      final r = await api.accounts(query: _query.text.trim(), limit: _page, offset: more ? _items?.length ?? 0 : 0);
      if (!mounted || req != _request) return;
      setState(() {
        _items = more ? [...?_items, ...r.users] : r.users;
        _total = r.total;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted && req == _request) setState(() => _error = explainAdminError(e));
    } finally {
      if (mounted && req == _request) setState(() => _loadingMore = false);
    }
  }

  void _search(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _load);
  }

  Future<void> _open(Account a) async {
    // Список обновляется всегда: результат через pop() с системной кнопкой «назад» ненадёжен.
    await context.push('/settings/people/${Uri.encodeComponent(a.user.id)}', extra: a);
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Люди')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: readablePadding(context, top: 8),
          children: [
            TextField(
              controller: _query,
              onChanged: _search,
              decoration: InputDecoration(
                hintText: 'Поиск по имени или @username',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Очистить',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _query.clear();
                          _load();
                        },
                      ),
              ),
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.colorScheme.error),
                ),
              )
            else if (items == null)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  _query.text.isEmpty ? 'Пока никого нет' : 'Никого не нашлось',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Text(
                  'Всего: $_total',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [for (final a in items) _AccountTile(a, onTap: () => _open(a))]),
              ),
              if (items.length < _total)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Center(
                    child: _loadingMore
                        ? const CircularProgressIndicator()
                        : TextButton(onPressed: () => _load(more: true), child: const Text('Показать ещё')),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile(this.a, {required this.onTap});

  final Account a;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final u = a.user;
    return ListTile(
      onTap: onTap,
      leading: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, size: 44, online: u.online && !a.blocked),
      title: Row(
        children: [
          Flexible(child: Text(u.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (a.isAdmin) ...[const SizedBox(width: 8), _Badge('админ', color: t.colorScheme.primary)],
          if (a.blocked) ...[const SizedBox(width: 8), _Badge('заблокирован', color: t.colorScheme.error)],
        ],
      ),
      subtitle: Text(
        '@${u.username} · ${a.blocked ? 'не может войти' : lastSeenLabel(online: u.online, lastSeen: a.seenAt)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Один человек: блокировка, код сброса пароля, права администратора, удаление.
class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key, required this.id, this.initial});

  final String id;
  final Account? initial;

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  Account? _a;
  String? _error;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _a = widget.initial;
    _refresh();
  }

  Future<void> _refresh() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    try {
      final a = await api.account(widget.id);
      if (mounted) setState(() => _a = a);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = explainAdminError(e));
    }
  }

  Future<void> _run(String what, Future<Account?> Function() action, {String? done}) async {
    setState(() => _busy = what);
    try {
      final a = await action();
      if (!mounted) return;
      setState(() {
        if (a != null) _a = a;
      });
      if (done != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(explainAdminError(e))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<bool> _confirm(String title, String text, String action, {bool danger = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error) : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _toggleBlock(Account a) async {
    final api = ref.read(apiProvider)!;
    if (!a.blocked &&
        !await _confirm(
          'Заблокировать @${a.user.username}?',
          'Человек сразу выйдет со всех устройств и не сможет войти, пока вы не снимете блокировку. '
              'Переписка и группы сохранятся.',
          'Заблокировать',
          danger: true,
        )) {
      return;
    }
    await _run(
      'block',
      () => api.setBlocked(a.user.id, blocked: !a.blocked),
      done: a.blocked ? 'Блокировка снята' : 'Заблокирован',
    );
  }

  Future<void> _toggleAdmin(Account a) async {
    final api = ref.read(apiProvider)!;
    final ok = await _confirm(
      a.isAdmin ? 'Снять права администратора?' : 'Сделать администратором?',
      a.isAdmin
          ? '@${a.user.username} больше не сможет управлять сервером.'
          : '@${a.user.username} сможет менять настройки сервера, приглашать, блокировать и удалять людей.',
      a.isAdmin ? 'Снять' : 'Назначить',
    );
    if (ok) await _run('admin', () => api.setServerAdmin(a.user.id, admin: !a.isAdmin));
  }

  Future<void> _resetCode(Account a) async {
    final api = ref.read(apiProvider)!;
    final ok = await _confirm(
      'Сбросить пароль?',
      'Вы получите одноразовый код на сутки. Передайте его @${a.user.username} лично: на экране входа '
          'нужно нажать «Забыли пароль?» и ввести код. Текущий пароль продолжит работать, пока код не использован.',
      'Получить код',
    );
    if (!ok) return;
    ResetCode? code;
    await _run('reset', () async {
      code = await api.createResetCode(a.user.id);
      return null;
    });
    if (code != null && mounted) await _showCode(a, code!);
  }

  Future<void> _showCode(Account a, ResetCode code) async {
    final t = Theme.of(context);
    final until = DateFormat('d MMMM, HH:mm', 'ru').format(DateTime.fromMillisecondsSinceEpoch(code.expiresAt));
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Код сброса пароля'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: t.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                code.code,
                textAlign: TextAlign.center,
                style: t.textTheme.headlineSmall?.copyWith(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Для @${a.user.username}. Действует до $until, один раз.'),
            const SizedBox(height: 8),
            Text(
              'Код больше не покажется. Передайте его лично — не в общий чат.',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code.code));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Код скопирован')));
            },
            icon: const Icon(Icons.copy_rounded),
            label: const Text('Скопировать'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Готово')),
        ],
      ),
    );
  }

  Future<void> _delete(Account a) async {
    final api = ref.read(apiProvider)!;
    final typed = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final t = Theme.of(context);
          final match = typed.text.trim().replaceFirst('@', '').toLowerCase() == a.user.username.toLowerCase();
          return AlertDialog(
            title: Text('Удалить @${a.user.username}?'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Это нельзя отменить. Человек выйдет со всех устройств, профиль сотрётся, '
                    'он покинет группы и каналы. Его сообщения останутся у собеседников от «Удалённого аккаунта». '
                    'Имя пользователя больше никто не сможет занять.',
                  ),
                  const SizedBox(height: 16),
                  Text('Чтобы подтвердить, введите @${a.user.username}', style: t.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  TextField(
                    controller: typed,
                    autofocus: true,
                    autocorrect: false,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(hintText: a.user.username, prefixText: '@'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: t.colorScheme.error),
                onPressed: match ? () => Navigator.pop(context, true) : null,
                child: const Text('Удалить навсегда'),
              ),
            ],
          );
        },
      ),
    );
    typed.dispose();
    if (ok == true) await _run('delete', () => api.deleteAccount(a.user.id), done: 'Аккаунт удалён');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final a = _a;
    final me = ref.watch(meProvider).value;
    final self = me != null && a != null && me.id == a.user.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Человек')),
      body: a == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!, style: TextStyle(color: t.colorScheme.error)),
            )
          : ListView(
              padding: readablePadding(context, top: 8),
              children: [
                Panel(
                  child: Column(
                    children: [
                      Avatar(
                        title: a.user.title,
                        seed: a.user.id,
                        mediaId: a.user.avatarMedia,
                        size: 88,
                        online: a.user.online && !a.blocked,
                      ),
                      const SizedBox(height: 12),
                      Text(a.user.title, style: t.textTheme.titleLarge, textAlign: TextAlign.center),
                      const SizedBox(height: 4),
                      SelectableText(
                        a.user.deleted ? 'аккаунт удалён' : a.user.address,
                        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                      ),
                      if (a.isAdmin || a.blocked || self) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            if (a.isAdmin) _Badge('администратор', color: t.colorScheme.primary),
                            if (a.blocked) _Badge('заблокирован', color: t.colorScheme.error),
                            if (self) _Badge('это вы', color: t.colorScheme.tertiary),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (!a.user.deleted) ...[
                  const SectionLabel('Сведения'),
                  Panel(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.schedule_rounded),
                          title: const Text('Последний визит'),
                          subtitle: Text(lastSeenLabel(online: a.user.online, lastSeen: a.seenAt)),
                        ),
                        ListTile(
                          leading: const Icon(Icons.devices_rounded),
                          title: const Text('Вошёл на устройствах'),
                          subtitle: Text(a.sessions == 0 ? 'ни на одном' : '${a.sessions}'),
                        ),
                        if (a.blocked && a.blockedAt != null)
                          ListTile(
                            leading: const Icon(Icons.block_rounded),
                            title: const Text('Заблокирован'),
                            subtitle: Text(
                              DateFormat(
                                'd MMMM yyyy, HH:mm',
                                'ru',
                              ).format(DateTime.fromMillisecondsSinceEpoch(a.blockedAt!)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SectionLabel('Действия'),
                  if (self)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'Со своим аккаунтом здесь ничего сделать нельзя: пароль меняется в профиле, '
                        'а права администратора может снять только другой администратор.',
                        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                      ),
                    )
                  else
                    Panel(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          if (!a.isAdmin && ref.watch(activeSupportsProvider(ServerFeatures.warnings)))
                            _Action(
                              icon: Icons.gpp_maybe_outlined,
                              title: 'Выдать предупреждение',
                              subtitle: 'Комментарий и история предупреждений',
                              busy: false,
                              onTap: _busy != null
                                  ? null
                                  : () async {
                                      final api = ref.read(apiProvider);
                                      if (api == null) return;
                                      final ok = await issueWarning(context, api, a.user.id, a.user.username);
                                      if (context.mounted && ok) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(const SnackBar(content: Text('Предупреждение отправлено')));
                                      }
                                    },
                            ),
                          _Action(
                            icon: Icons.password_rounded,
                            title: 'Сбросить пароль',
                            subtitle: 'Одноразовый код на сутки',
                            busy: _busy == 'reset',
                            onTap: _busy != null || a.blocked ? null : () => _resetCode(a),
                          ),
                          _Action(
                            icon: a.isAdmin ? Icons.remove_moderator_outlined : Icons.add_moderator_outlined,
                            title: a.isAdmin ? 'Снять права администратора' : 'Сделать администратором',
                            busy: _busy == 'admin',
                            onTap: _busy != null || a.blocked ? null : () => _toggleAdmin(a),
                          ),
                          _Action(
                            icon: a.blocked ? Icons.lock_open_rounded : Icons.block_rounded,
                            title: a.blocked ? 'Разблокировать' : 'Заблокировать',
                            subtitle: a.isAdmin ? 'Сначала снимите права администратора' : null,
                            danger: !a.blocked,
                            busy: _busy == 'block',
                            onTap: _busy != null || a.isAdmin ? null : () => _toggleBlock(a),
                          ),
                          _Action(
                            icon: Icons.delete_forever_outlined,
                            title: 'Удалить аккаунт',
                            subtitle: a.isAdmin ? 'Сначала снимите права администратора' : null,
                            danger: true,
                            busy: _busy == 'delete',
                            onTap: _busy != null || a.isAdmin ? null : () => _delete(a),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.title,
    this.subtitle,
    this.danger = false,
    this.busy = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool danger;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final color = danger && onTap != null ? t.colorScheme.error : null;
    return ListTile(
      enabled: onTap != null,
      onTap: onTap,
      leading: Icon(icon, color: color),
      title: Text(title, style: TextStyle(color: color)),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
    );
  }
}
