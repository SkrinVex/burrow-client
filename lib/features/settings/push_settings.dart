import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/push/fcm.dart';
import '../../core/push/push_prefs.dart';
import '../../core/push/push_service.dart';
import '../../widgets/panel.dart';

/// Прошивки, которые закрывают фоновые приложения: там посреднику UnifiedPush
/// нужно отдельно разрешить работу в фоне.
const _strictVendors = ['xiaomi', 'redmi', 'poco', 'huawei', 'honor', 'oppo', 'vivo', 'realme', 'oneplus', 'meizu'];

/// Раздел «Уведомления» в настройках (только Android).
class PushSettings extends StatefulWidget {
  const PushSettings({super.key});

  @override
  State<PushSettings> createState() => _PushSettingsState();
}

class _PushSettingsState extends State<PushSettings> {
  PushMode? _mode;
  bool _fcm = false;
  List<String> _dist = const [];
  bool _strict = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final mode = await PushPrefs.mode();
    final fcm = await PushService.fcmAvailable();
    final dist = await PushService.distributors();
    final vendor = await Fcm.manufacturer();
    if (!mounted) return;
    setState(() {
      _mode = mode;
      _fcm = fcm;
      _dist = dist;
      _strict = _strictVendors.any(vendor.contains);
    });
  }

  Future<void> _set(PushMode m) async {
    setState(() {
      _mode = m;
      _busy = true;
    });
    await PushPrefs.setMode(m);
    await PushPrefs.setAsked();
    await PushService.enableAll();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid) return const SizedBox.shrink();
    final t = Theme.of(context);
    final muted = TextStyle(color: t.colorScheme.onSurfaceVariant);
    final mode = _mode;
    final dist = _dist.isEmpty ? null : PushService.distributorName(_dist.first);

    Widget option(PushMode m, String title, String subtitle, {bool enabled = true}) {
      final selected = mode == m;
      return InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: enabled && !_busy && !selected ? () => _set(m) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                color: selected ? t.colorScheme.primary : t.colorScheme.outline,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Opacity(
                  opacity: enabled ? 1 : 0.5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: t.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(subtitle, style: t.textTheme.bodySmall?.merge(muted)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Уведомления'),
        Panel(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: mode == null
              ? const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    option(
                      PushMode.auto,
                      'Автоматически',
                      'Через Google, если на телефоне есть сервисы Google, иначе — через UnifiedPush.',
                    ),
                    option(
                      PushMode.fcm,
                      'Через Google',
                      _fcm
                          ? 'Самый надёжный способ: работает на любом телефоне с Google, '
                                'ничего настраивать не нужно. В уведомлении нет текста, '
                                'Google видит только зашифрованный сигнал.'
                          : 'Недоступно: на телефоне нет сервисов Google.',
                      enabled: _fcm,
                    ),
                    option(
                      PushMode.unifiedPush,
                      dist == null ? 'Через UnifiedPush' : 'Через $dist (UnifiedPush)',
                      dist == null
                          ? 'Без Google. Нужно приложение-посредник, например ntfy из F-Droid или Google Play.'
                          : 'Без Google: уведомления доставляет $dist.',
                      enabled: _dist.isNotEmpty,
                    ),
                    option(
                      PushMode.off,
                      'Только когда приложение открыто',
                      'Сервер ничего не шлёт, пока Burrow закрыт.',
                    ),
                    _Status(fcmReady: _fcm, distributor: dist),
                    if (_strict && PushService.via.value == PushVia.unifiedPush) ...[
                      const SizedBox(height: 10),
                      Text(
                        'На этом телефоне система закрывает фоновые приложения. Чтобы уведомления '
                        'приходили, у $dist включите автозапуск, а в «Контроле активности» '
                        '(«Батарея») выберите «Нет ограничений». Или выберите «Через Google».',
                        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.fcmReady, required this.distributor});

  final bool fcmReady;
  final String? distributor;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ValueListenableBuilder(
      valueListenable: PushService.via,
      builder: (context, via, _) {
        final text = switch (via) {
          PushVia.fcm => 'Сейчас уведомления приходят через Google.',
          PushVia.unifiedPush => 'Сейчас уведомления приходят через ${distributor ?? 'UnifiedPush'}.',
          PushVia.none =>
            !fcmReady && distributor == null
                ? 'Сейчас уведомления приходят, только пока приложение открыто. Чтобы получать их '
                      'всегда, установите ntfy (F-Droid или Google Play) и вернитесь сюда.'
                : 'Сейчас уведомления приходят, только пока приложение открыто.',
        };
        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Text(text, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.primary)),
        );
      },
    );
  }
}

/// Один раз спросить, через что получать уведомления, — если на телефоне есть
/// и сервисы Google, и посредник UnifiedPush. Иначе выбирать не из чего.
Future<void> askPushChoiceOnce(BuildContext context) async {
  if (!Platform.isAndroid) return;
  if (await PushPrefs.asked() || await PushPrefs.mode() != PushMode.auto) return;
  final dist = await PushService.distributors();
  if (dist.isEmpty || !await PushService.fcmAvailable()) return;
  if (!context.mounted) return;
  final name = PushService.distributorName(dist.first);
  final choice = await showDialog<PushMode>(
    context: context,
    builder: (context) {
      final t = Theme.of(context);
      Widget tile(PushMode m, String title, String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Panel(
          color: t.colorScheme.surfaceContainerHigh,
          padding: const EdgeInsets.all(16),
          onTap: () => Navigator.pop(context, m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(text, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      );
      return AlertDialog(
        title: const Text('Как получать уведомления?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'На телефоне есть и сервисы Google, и $name. Выберите, через что будут приходить уведомления, '
              'когда Burrow закрыт. Поменять можно в настройках.',
            ),
            tile(PushMode.fcm, 'Через Google — рекомендуем', 'Надёжно на любом телефоне, ничего настраивать не нужно.'),
            tile(
              PushMode.unifiedPush,
              'Через $name',
              'Без Google. На Xiaomi, Huawei и некоторых других телефонах у $name нужно разрешить '
                  'автозапуск и работу в фоне.',
            ),
          ],
        ),
      );
    },
  );
  await PushPrefs.setAsked();
  if (choice == null) return;
  await PushPrefs.setMode(choice);
  await PushService.enableAll();
}
