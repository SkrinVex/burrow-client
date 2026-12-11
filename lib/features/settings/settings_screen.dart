import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../widgets/avatar.dart';
import '../../widgets/burrow_logo.dart';
import '../../widgets/panel.dart';
import '../../widgets/pill_switch.dart';
import 'push_settings.dart';

/// Версия сборки: CI передаёт её при сборке релиза.
const appVersion = String.fromEnvironment('BURROW_VERSION', defaultValue: '0.1-dev');

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider).value;
    final me = ref.watch(meProvider).value;
    final mode = ref.watch(themeModeProvider);
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 32),
        children: [
          if (s != null)
            Panel(
              child: Row(
                children: [
                  Avatar(title: me?.title ?? s.username, seed: s.userId, size: 64),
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
                        SelectableText(
                          '@${s.username}:${s.domain}',
                          style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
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
          const PushSettings(),
          const SectionLabel('Аккаунт'),
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            onTap: () => _confirmLogout(context, ref),
            child: Row(
              children: [
                Icon(Icons.logout_rounded, color: t.colorScheme.error),
                const SizedBox(width: 16),
                Text('Выйти', style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.error)),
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
    );
  }
}

Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Выйти из аккаунта?'),
      content: const Text(
        'Переписка и скачанные файлы будут удалены с этого устройства. На сервере всё останется — '
        'после входа история загрузится снова.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: const Text('Выйти'),
        ),
      ],
    ),
  );
  if (ok == true) await ref.read(sessionProvider.notifier).logout();
}
