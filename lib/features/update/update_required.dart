import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/app_version.dart';
import '../../core/sync/sync_engine.dart' show AccountInfo;
import '../../widgets/burrow_logo.dart';

/// Поверх приложения: экран «Нужно обновить», если сервер открытого аккаунта
/// не пускает эту версию (`426 client_outdated`). Остальные аккаунты работают как обычно.
class UpdateGate extends ConsumerWidget {
  const UpdateGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider).value;
    final active = sessions?.active;
    return ValueListenableBuilder(
      valueListenable: ClientOutdated.notifier,
      builder: (context, _, _) {
        final info = active == null ? null : ClientOutdated.of(active.apiBase);
        return Stack(
          fit: StackFit.expand,
          children: [
            // Приложение под экраном остаётся живым: навигатор и открытые экраны не пересоздаются,
            // но до него не добраться ни фокусом, ни экранным диктором.
            ExcludeSemantics(
              excluding: info != null,
              child: ExcludeFocus(excluding: info != null, child: child),
            ),
            if (info != null && active != null)
              UpdateRequiredScreen(
                account: active,
                info: info,
                others: [
                  for (final a in sessions!.all)
                    if (a.id != active.id) a,
                ],
              ),
          ],
        );
      },
    );
  }
}

class UpdateRequiredScreen extends ConsumerStatefulWidget {
  const UpdateRequiredScreen({super.key, required this.account, required this.info, this.others = const []});

  final AccountInfo account;
  final OutdatedInfo info;

  /// Другие аккаунты: можно переключиться на них, не обновляясь.
  final List<AccountInfo> others;

  @override
  ConsumerState<UpdateRequiredScreen> createState() => _UpdateRequiredScreenState();
}

class _UpdateRequiredScreenState extends ConsumerState<UpdateRequiredScreen> {
  bool _checking = false;
  String? _error;

  Future<void> _download() async {
    final ok = await launchUrl(
      Uri.parse(widget.info.url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok && mounted) setState(() => _error = 'Не удалось открыть ${widget.info.url}');
  }

  /// Порог могли снять: любой успешный ответ сервера убирает этот экран.
  Future<void> _check() async {
    final api = ref.read(apiForProvider(widget.account.id));
    if (api == null) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      await api.me();
    } catch (e) {
      debugPrint('update check: $e');
      if (mounted && ClientOutdated.of(widget.account.apiBase) != null) {
        setState(() => _error = 'Сервер по-прежнему просит обновиться');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final min = widget.info.minVersion;
    final muted = TextStyle(color: t.colorScheme.onSurfaceVariant);
    // «Назад» не закрывает экраны под этим и не сворачивает приложение незаметно для человека.
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const BurrowLogo(size: 72, framed: true),
                    const SizedBox(height: 24),
                    Text('Нужно обновить приложение', style: t.textTheme.headlineSmall, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    Text(
                      min.isEmpty
                          ? 'Сервер ${widget.account.domain} больше не работает с этой версией Burrow.'
                          : 'Сервер ${widget.account.domain} работает с Burrow $min и новее.',
                      textAlign: TextAlign.center,
                      style: t.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'У вас $appVersion. Сообщения не потеряются: '
                      'после обновления всё догрузится, а неотправленное уйдёт.',
                      textAlign: TextAlign.center,
                      style: muted,
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _download,
                        icon: const Icon(Icons.download),
                        label: const Text('Скачать обновление'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: _checking ? null : _check,
                        child: _checking
                            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Text('Проверить снова'),
                      ),
                    ),
                    // Место под ошибку есть всегда: кнопки не съезжают из-под пальца.
                    Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      alignment: Alignment.center,
                      child: _error == null
                          ? null
                          : Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: t.colorScheme.error),
                            ),
                    ),
                    if (widget.others.isNotEmpty) ...[
                      Text('Другие аккаунты', style: muted),
                      const SizedBox(height: 4),
                      for (final a in widget.others)
                        ListTile(
                          leading: const Icon(Icons.swap_horiz),
                          title: Text('@${a.username}:${a.domain}'),
                          onTap: () => ref.read(sessionsProvider.notifier).switchTo(a.id),
                        ),
                    ],
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: () => ref.read(sessionsProvider.notifier).logout(widget.account.id),
                      child: Text('Выйти из аккаунта', style: muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Какую свежую версию человек уже отклонил («Позже»): плашка вернётся только с новой версией.
/// null — ещё не прочитали файл (плашку пока не показываем, чтобы не мигала).
class DismissedUpdate extends Notifier<String?> {
  @override
  String? build() {
    unawaited(_load());
    return null;
  }

  Future<File> _file() async => File('${(await getApplicationSupportDirectory()).path}/dismissed_update');

  Future<void> _load() async {
    try {
      final f = await _file();
      state = await f.exists() ? (await f.readAsString()).trim() : '';
    } catch (_) {
      state = ''; // нет папки данных (тесты)
    }
  }

  void dismiss(String version) {
    state = version;
    unawaited(() async {
      try {
        await (await _file()).writeAsString(version);
      } catch (_) {}
    }());
  }
}

final dismissedUpdateProvider = NotifierProvider<DismissedUpdate, String?>(DismissedUpdate.new);

/// Свежая версия приложения, которую назвал сервер открытого аккаунта, если она новее этой сборки
/// и человек её ещё не отклонил.
final availableUpdateProvider = Provider<({String version, String url})?>((ref) {
  final id = ref.watch(sessionProvider).value?.id;
  if (id == null) return null;
  final f = ref.watch(serverFeaturesProvider(id)).value;
  final latest = f?.latestClientVersion;
  final dismissed = ref.watch(dismissedUpdateProvider);
  if (f == null || dismissed == null || !olderThan(latest) || dismissed == latest) return null;
  final url = f.downloadUrl;
  return (version: latest!, url: url != null && safeDownloadUrl(url) ? url : defaultDownloadUrl);
});

/// Плашка над списком чатов: «Доступна версия 0.1.60» — работать она не мешает.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(availableUpdateProvider);
    final t = Theme.of(context);
    final c = t.colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: update == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Material(
                color: c.secondaryContainer,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.system_update_rounded, color: c.onSecondaryContainer),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Доступна версия ${update.version}',
                                  style: t.textTheme.titleSmall?.copyWith(
                                    color: c.onSecondaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'У вас $appVersion',
                                  style: t.textTheme.bodySmall?.copyWith(color: c.onSecondaryContainer),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        children: [
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: c.onSecondaryContainer),
                            onPressed: () => ref.read(dismissedUpdateProvider.notifier).dismiss(update.version),
                            child: const Text('Позже'),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: c.onSecondaryContainer),
                            onPressed: () => launchUrl(
                              Uri.parse(update.url),
                              mode: LaunchMode.externalApplication,
                            ).catchError((_) => false),
                            child: const Text('Скачать'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
