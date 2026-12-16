import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../profile/personal.dart';
import '../links/qr_scanner_screen.dart';
import '../../core/api/server_features.dart';
import '../../app/server_features.dart';
import '../../core/app_version.dart';
import '../../core/desktop/tray.dart';
import '../../core/media/media_cache.dart';
import '../../core/push/fcm.dart';
import '../../core/push/notifications.dart';
import '../../core/push/push_prefs.dart';
import '../chat/attachments.dart' show formatSize;
import '../../widgets/avatar.dart';
import '../../widgets/burrow_logo.dart';
import '../../widgets/panel.dart';
import '../../widgets/pill_switch.dart';
import 'about.dart';
import 'appearance_screen.dart';
import 'wallpaper.dart';
import 'accounts.dart';
import 'push_settings.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider).value;
    final me = ref.watch(meProvider).value;
    final mode = ref.watch(themeModeProvider);
    final about = s == null ? null : ref.watch(aboutProvider(s.apiBase)).value;
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      // Не ListView: ленивый список пересоздавал блоки вне экрана, они заново грузились
      // с другой высотой — и список прыгал при касании.
      body: SingleChildScrollView(
        padding: readablePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (s != null)
              Panel(
                onTap: () => context.push('/profile'),
                child: Row(
                  children: [
                    Avatar(title: me?.title ?? s.username, seed: s.userId, mediaId: me?.avatarMedia, size: 64),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            me?.title ?? '@${s.username}',
                            style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text('@${s.username}:${s.domain}', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: t.colorScheme.onSurfaceVariant),
                  ],
                ),
              ),
            const SectionLabel('Оформление'),
            Panel(
              child: PillSwitch<ThemeMode>(
                options: const [
                  (ThemeMode.dark, 'Тёмная'),
                  (ThemeMode.light, 'Светлая'),
                  (ThemeMode.system, 'Системная'),
                ],
                value: mode,
                onChanged: ref.read(themeModeProvider.notifier).set,
              ),
            ),
            const SizedBox(height: 8),
            Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.palette_outlined),
                    title: const Text('Палитра и пузыри'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AppearanceScreen())),
                  ),
                  ListTile(
                    leading: const Icon(Icons.wallpaper_rounded),
                    title: const Text('Фон всех чатов'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => editWallpaper(context, ref),
                  ),
                ],
              ),
            ),
            if (ref.watch(activeSupportsProvider(ServerFeatures.personalPrivacy))) ...[
              const SectionLabel('Приватность'),
              const PrivacyPanel(),
            ],
            const PushSettings(),
            const SectionLabel('Уведомления'),
            const _NotifySettings(),
            if (ref.watch(activeSupportsProvider('two_factor'))) ...[
              const SectionLabel('Безопасность'),
              if (qrScannerAvailable &&
                  s != null &&
                  s.apiBase.startsWith('https://') &&
                  ref.watch(activeSupportsProvider(ServerFeatures.qrLogin))) ...[
                Panel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.qr_code_scanner_rounded),
                    title: const Text('Подключить устройство'),
                    subtitle: const Text('Сканировать QR-код для входа'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const QrScannerScreen())),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Panel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Двухфакторная защита'),
                  subtitle: Text(me == null ? '' : (me.twoFactor ? 'Включена' : 'Выключена')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/settings/2fa'),
                ),
              ),
            ],
            const SectionLabel('Данные'),
            const _CacheTile(),
            if (me?.isAdmin ?? false) ...[
              const SectionLabel('Сервер'),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.dns_outlined),
                      title: const Text('Управление сервером'),
                      subtitle: const Text('Регистрация, лимиты, статистика'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/settings/server'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.group_outlined),
                      title: const Text('Люди'),
                      subtitle: const Text('Блокировка, сброс пароля, удаление'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/settings/people'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.article_outlined),
                      title: const Text('Страницы и контакты'),
                      subtitle: const Text('Политика, справка, как связаться с вами'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/settings/pages'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.confirmation_number_outlined),
                      title: const Text('Приглашения'),
                      subtitle: const Text('Позвать людей на ваш сервер'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/settings/invites'),
                    ),
                    if (ref.watch(activeSupportsProvider(ServerFeatures.reports)))
                      ListTile(
                        leading: Badge(
                          isLabelVisible: (ref.watch(openReportsCountProvider).value ?? 0) > 0,
                          label: Text('${ref.watch(openReportsCountProvider).value ?? 0}'),
                          child: const Icon(Icons.flag_outlined),
                        ),
                        title: const Text('Жалобы'),
                        subtitle: const Text('Обращения на сообщения, чаты и аккаунты'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/settings/reports'),
                      ),
                  ],
                ),
              ),
            ],
            const SectionLabel('Помощь'),
            Panel(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.help_outline_rounded),
                    title: const Text('Как пользоваться'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/settings/help'),
                  ),
                  if (s != null && about != null)
                    // Контакты показаны ниже списком, а справка сервера дублирует «Как пользоваться».
                    PagesList(pages: about.pages, origin: originOf(s.apiBase), skip: const {'contacts', 'help'})
                  else if (s != null)
                    ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined),
                      title: const Text('Политика конфиденциальности'),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                      onTap: () => openLink(context, '${originOf(s.apiBase)}/privacy'),
                    ),
                ],
              ),
            ),
            if (about != null && about.contacts.isNotEmpty) ...[
              const SectionLabel('Связаться с администратором'),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ContactsList(contacts: about.contacts, canWrite: true),
              ),
            ],
            const SectionLabel('Аккаунты'),
            const AccountsPanel(),
            const SizedBox(height: 12),
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              onTap: () => confirmLogout(context, ref),
              child: Row(
                children: [
                  Icon(Icons.logout_rounded, color: t.colorScheme.error),
                  const SizedBox(width: 16),
                  Text(
                    (ref.watch(sessionsProvider).value?.all.length ?? 1) > 1 && s != null
                        ? 'Выйти из @${s.username}'
                        : 'Выйти',
                    style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.error),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 40),
            const Center(child: BurrowLogo(size: 36)),
            const SizedBox(height: 8),
            Center(
              child: Text(
                'Burrow $appVersion',
                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Текст в уведомлениях и проверка, что они вообще показываются.
class _NotifySettings extends StatefulWidget {
  const _NotifySettings();

  @override
  State<_NotifySettings> createState() => _NotifySettingsState();
}

class _NotifySettingsState extends State<_NotifySettings> {
  bool? _preview;
  bool? _chatSound;
  bool? _minimizeToTray;

  @override
  void initState() {
    super.initState();
    PushPrefs.chatSound().then((v) {
      if (mounted) setState(() => _chatSound = v);
    });
    PushPrefs.preview().then((v) {
      if (mounted) setState(() => _preview = v);
    });
    if (DesktopTray.isSupported) {
      PushPrefs.minimizeToTray().then((v) {
        if (mounted) setState(() => _minimizeToTray = v);
      });
    }
  }

  Future<void> _set(bool v) async {
    setState(() => _preview = v);
    await PushPrefs.setPreview(v);
    if (Platform.isAndroid) await Fcm.setPreview(v);
  }

  Future<void> _setMinimizeToTray(bool v) async {
    setState(() => _minimizeToTray = v);
    await PushPrefs.setMinimizeToTray(v);
    await DesktopTray.setMinimizeToTray(v);
  }

  Future<void> _test() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ok = await Notifications.test();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? (Platform.isAndroid
                      ? 'Уведомление отправлено'
                      : 'Уведомление отправлено. На компьютере они приходят, пока Burrow запущен — '
                            'в том числе свёрнутым в трей.')
                : 'Уведомления на этом устройстве недоступны',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Не удалось показать уведомление: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          SwitchListTile(
            value: _preview ?? true,
            onChanged: _preview == null ? null : _set,
            secondary: const Icon(Icons.short_text_rounded),
            title: const Text('Показывать текст'),
            subtitle: const Text('Иначе — только «Новое сообщение» и от кого'),
          ),
          SwitchListTile(
            value: _chatSound ?? true,
            onChanged: _chatSound == null
                ? null
                : (v) async {
                    setState(() => _chatSound = v);
                    await PushPrefs.setChatSound(v);
                  },
            secondary: const Icon(Icons.volume_up_outlined),
            title: const Text('Звук в открытом чате'),
            subtitle: const Text('Короткий сигнал при новом сообщении, если чат не заглушён'),
          ),
          if (DesktopTray.isSupported)
            SwitchListTile(
              value: _minimizeToTray ?? true,
              onChanged: _minimizeToTray == null ? null : _setMinimizeToTray,
              secondary: const Icon(Icons.minimize_rounded),
              title: const Text('Сворачивать в трей при закрытии'),
              subtitle: const Text('Приложение продолжит работать в фоне и показывать уведомления'),
            ),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Проверить уведомления'),
            onTap: _test,
          ),
        ],
      ),
    );
  }
}

/// Сколько места занимают скачанные файлы; очистить.
class _CacheTile extends ConsumerStatefulWidget {
  const _CacheTile();

  @override
  ConsumerState<_CacheTile> createState() => _CacheTileState();
}

class _CacheTileState extends ConsumerState<_CacheTile> {
  int? _bytes;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final s = ref.read(sessionProvider).value;
    if (s == null) return;
    var total = 0;
    try {
      final dir = await MediaCache.dirFor(s.id);
      if (await dir.exists()) {
        await for (final f in dir.list(recursive: true, followLinks: false)) {
          if (f is File && !MediaCache.isAvatar(f.path) && !MediaCache.isRecording(f.path)) total += await f.length();
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _bytes = total);
  }

  Future<void> _clear() async {
    final s = ref.read(sessionProvider).value;
    if (s == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Очистить кеш?'),
        content: const Text(
          'Скачанные фото, видео и файлы удалятся с устройства. В чатах они останутся — их можно скачать снова. '
          'Аватарки останутся, чтобы были видны и без сети.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Очистить')),
        ],
      ),
    );
    if (ok != true) return;
    await MediaCache.clearFiles(s.id);
    await _measure();
  }

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.sd_storage_outlined),
        title: const Text('Скачанные файлы'),
        subtitle: Text(_bytes == null ? 'Считаем…' : formatSize(_bytes!)),
        trailing: TextButton(onPressed: (_bytes ?? 0) > 0 ? _clear : null, child: const Text('Очистить')),
      ),
    );
  }
}
