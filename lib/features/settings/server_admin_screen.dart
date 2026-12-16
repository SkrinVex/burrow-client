import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/app_version.dart';
import '../../widgets/panel.dart';
import '../../widgets/pill_switch.dart';
import '../chat/attachments.dart' show formatSize;

final _statsProvider = FutureProvider.autoDispose<ServerStats?>((ref) async {
  final api = ref.watch(apiProvider);
  return api?.serverStats();
});

/// Управление сервером для администратора: статистика и настройки,
/// которые меняются без перезапуска (регистрация, лимиты, хранение).
class ServerAdminScreen extends ConsumerStatefulWidget {
  const ServerAdminScreen({super.key});

  @override
  ConsumerState<ServerAdminScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends ConsumerState<ServerAdminScreen> {
  List<ServerSetting>? _items;
  String? _error;
  final _saving = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    try {
      final items = await api.serverSettings();
      if (mounted) {
        setState(() {
          _items = items;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = _explain(e));
    }
  }

  static String _explain(ApiException e) => switch (e.code) {
    'admin_network' =>
      'Управление сервером открыто только из сетей, которые указал владелец сервера — например, через VPN.',
    'forbidden' => 'Это может только администратор сервера.',
    _ => e.message,
  };

  Future<void> _apply(String key, Future<List<ServerSetting>> Function() run) async {
    setState(() => _saving.add(key));
    try {
      final items = await run();
      if (!mounted) return;
      setState(() => _items = items);
      if (key.startsWith('client.')) {
        final api = ref.read(apiProvider);
        final id = ref.read(sessionProvider).value?.id;
        if (api != null) ServerFeatures.forget(api.origin);
        if (id != null) ref.invalidate(serverFeaturesProvider(id));
      }
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_explain(e))));
    } finally {
      if (mounted) setState(() => _saving.remove(key));
    }
  }

  void _set(ServerSetting s, Object value) {
    final api = ref.read(apiProvider);
    if (api != null) _apply(s.key, () => api.setServerSettings({s.key: value}));
  }

  void _reset(ServerSetting s) {
    final api = ref.read(apiProvider);
    if (api != null) _apply(s.key, () => api.resetServerSetting(s.key));
  }

  ServerSetting? _find(String key) {
    for (final s in _items ?? const <ServerSetting>[]) {
      if (s.key == key) return s;
    }
    return null;
  }

  /// Число, версия или ссылка. Диалог сам владеет полем ввода: контроллер живёт,
  /// пока диалог не доиграет анимацию закрытия.
  Future<void> _edit(ServerSetting s) async {
    final result = await showDialog<Object>(context: context, builder: (_) => _EditDialog(s));
    if (result == 'reset') {
      _reset(s);
    } else if (result is int && result != s.value) {
      _set(s, result);
    } else if (result is String && s.type != 'int' && result != (s.value ?? '')) {
      _set(s, result);
    }
  }

  static const _registration = [('invite_only', 'По приглашениям'), ('open', 'Всем'), ('closed', 'Закрыта')];

  // Порядок и разделы экрана; ключи, которых нет на старом сервере, просто не показываются.
  static const _sections = [
    ('Файлы', ['limits.max_file_mb', 'limits.user_quota_mb', 'storage.max_total_mb']),
    (
      'Ограничения на человека',
      [
        'limits.messages_per_minute',
        'limits.writes_per_minute',
        'limits.reactions_per_minute',
        'limits.uploads_per_hour',
        'limits.max_message_chars',
        'limits.lookups_per_minute',
        'limits.auth_per_minute',
      ],
    ),
    ('Устройства', ['limits.max_sessions', 'limits.session_idle_days']),
    ('Хранение', ['retention.messages_days', 'retention.events_days', 'retention.unsent_file_hours']),
    ('Приложение', ['client.min_version', 'client.latest_version', 'client.download_url', 'client.direct_updates']),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final stats = ref.watch(_statsProvider).value;
    final reg = _find('registration');
    final preview = _find('push.preview');
    final supportsReports = ref.watch(activeSupportsProvider(ServerFeatures.reports));
    final openReports = ref.watch(openReportsCountProvider).value ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Сервер')),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(_statsProvider);
          await _load();
        },
        child: ListView(
          padding: readablePadding(context, top: 8),
          children: [
            // Карточка есть всегда (с прочерками, пока грузится), чтобы список не сдвигался.
            _StatsCard(stats),
            if (supportsReports) ...[
              const SizedBox(height: 12),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: Badge(
                    isLabelVisible: openReports > 0,
                    label: Text('$openReports'),
                    child: const Icon(Icons.flag_outlined),
                  ),
                  title: const Text('Жалобы'),
                  subtitle: Text(openReports > 0 ? 'Открытых жалоб: $openReports' : 'Очередь модерации и проверок'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/settings/reports'),
                ),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.colorScheme.error),
                ),
              )
            else if (_items == null)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
                child: Text(
                  'Изменения действуют сразу, без перезапуска сервера. '
                  'Значения по умолчанию заданы в переменных окружения.',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ),
              if (reg != null) ...[
                const SectionLabel('Регистрация'),
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PillSwitch<String>(
                        options: _registration,
                        value: '${reg.value}',
                        onChanged: (v) => v == reg.value ? null : _set(reg, v),
                      ),
                      const SizedBox(height: 12),
                      Text(switch ('${reg.value}') {
                        'open' => 'Зарегистрироваться может любой, кто знает адрес сервера.',
                        'closed' => 'Новые аккаунты не создаются, даже по приглашению.',
                        _ => 'Новые люди приходят только с кодом приглашения.',
                      }, style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
                      if (reg.value != 'closed')
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => context.push('/settings/invites'),
                            icon: const Icon(Icons.confirmation_number_outlined),
                            label: const Text('Приглашения'),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (preview != null) ...[
                const SectionLabel('Уведомления'),
                Panel(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: SwitchListTile(
                    value: preview.value == true,
                    onChanged: _saving.contains(preview.key) ? null : (v) => _set(preview, v),
                    title: Text(preview.title),
                    subtitle: preview.help.isEmpty ? null : Text(preview.help),
                  ),
                ),
              ],
              for (final (title, keys) in _sections)
                if (keys.any((k) => _find(k) != null)) ...[
                  SectionLabel(title),
                  Panel(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (final k in keys)
                          if (_find(k) case final s?)
                            if (s.type == 'bool')
                              SwitchListTile(
                                title: Text(s.title),
                                subtitle: s.help.isEmpty ? null : Text(s.help),
                                value: s.value == true,
                                onChanged: _saving.contains(k) ? null : (value) => _set(s, value),
                              )
                            else
                              _NumberTile(s, busy: _saving.contains(k), onTap: () => _edit(s)),
                      ],
                    ),
                  ),
                ],
            ],
          ],
        ),
      ),
    );
  }
}

class _NumberTile extends StatelessWidget {
  const _NumberTile(this.s, {required this.busy, required this.onTap});

  final ServerSetting s;
  final bool busy;
  final VoidCallback onTap;

  String get _value {
    final v = s.value;
    if (s.type != 'int') {
      final text = '${v ?? ''}';
      if (text.isEmpty) return 'не задано';
      return s.type == 'url' ? (Uri.tryParse(text)?.host ?? text) : text;
    }
    if (v == 0 && s.help.contains('0 —')) {
      return s.help.substring(s.help.indexOf('0 —') + 4).split(';').first.trim();
    }
    if (s.unit == 'МБ' && v is int && v >= 1024 && v % 1024 == 0) return '${v ~/ 1024} ГБ';
    return '$v ${s.unit}'.trim();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListTile(
      title: Text(s.title),
      subtitle: s.help.isEmpty || s.help.startsWith('0 —') ? null : Text(s.help),
      onTap: busy ? null : onTap,
      trailing: busy
          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s.overridden)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Tooltip(
                      message: 'Изменено, по умолчанию ${s.defaultValue}',
                      child: Icon(Icons.circle, size: 8, color: t.colorScheme.primary),
                    ),
                  ),
                Text(_value, style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
              ],
            ),
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard(this.s);

  final ServerStats? s;

  @override
  Widget build(BuildContext context) {
    final s = this.s;
    final t = Theme.of(context);
    Widget cell(String value, String label) => Expanded(
      child: Column(
        children: [
          Text(value, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          Text(label, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
    return Panel(
      child: Column(
        children: [
          Row(
            children: [
              cell(s == null ? '—' : '${s.users}', 'людей'),
              cell(s == null ? '—' : '${s.chats}', 'чатов'),
              cell(s == null ? '—' : '${s.messagesToday}', 'сообщ. за сутки'),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              cell(s == null ? '—' : '${s.messages}', 'сообщений'),
              cell(s == null ? '—' : formatSize(s.mediaBytes), 'файлы'),
              cell(s == null ? '—' : formatSize(s.databaseBytes), 'база'),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditDialog extends StatefulWidget {
  const _EditDialog(this.s);

  final ServerSetting s;

  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final _ctl = TextEditingController(text: '${widget.s.value ?? ''}');

  ServerSetting get s => widget.s;
  bool get _number => s.type == 'int';
  bool get _version => s.type == 'version';

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, _number ? int.tryParse(_ctl.text) : _ctl.text.trim());

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final mine = currentVersion?.toString();
    return AlertDialog(
      title: Text(s.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctl,
            autofocus: true,
            keyboardType: _number || _version ? TextInputType.number : TextInputType.url,
            inputFormatters: _number
                ? [FilteringTextInputFormatter.digitsOnly]
                : _version
                ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))]
                : null,
            decoration: InputDecoration(
              suffixText: _number ? s.unit : null,
              hintText: _version ? '0.1.60' : (_number ? null : 'https://…'),
              helperText: s.help.isEmpty ? null : s.help,
              helperMaxLines: 3,
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 12),
          if (_number)
            Text('По умолчанию: ${s.defaultValue} ${s.unit}'.trim(), style: muted)
          else if (_version)
            Text('У вас $appVersion', style: muted),
        ],
      ),
      actions: [
        if (_version && mine != null) TextButton(onPressed: () => _ctl.text = mine, child: const Text('Моя версия')),
        if (s.overridden) TextButton(onPressed: () => Navigator.pop(context, 'reset'), child: const Text('Сбросить')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: _save, child: const Text('Сохранить')),
      ],
    );
  }
}
