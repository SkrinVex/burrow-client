import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/panel.dart';
import '../../widgets/password_field.dart';
import '../auth/two_factor_code.dart';

/// Секрет группами по 4 знака: так его легче перепечатать в приложение вручную.
String groupSecret(String secret) {
  final s = secret.replaceAll(' ', '');
  return [for (var i = 0; i < s.length; i += 4) s.substring(i, i + 4 > s.length ? s.length : i + 4)].join(' ');
}

/// Настройки → Двухфакторная защита: включение (QR, код, коды восстановления) и отключение.
class TwoFactorScreen extends ConsumerStatefulWidget {
  const TwoFactorScreen({super.key});

  @override
  ConsumerState<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

enum _Step { status, scan, codes }

class _TwoFactorScreenState extends ConsumerState<TwoFactorScreen> {
  _Step _step = _Step.status;
  TwoFactorSetup? _setup;
  List<String> _codes = const [];
  bool _saved = false;
  bool _busy = false;
  String? _error;
  int _shake = 0;
  final _code = TextEditingController();
  final _password = TextEditingController();
  String? _passwordError;
  bool _logoutOthers = true;

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _start() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() => _busy = true);
    try {
      final s = await api.setupTwoFactor();
      _code.clear();
      if (mounted) {
        setState(() {
          _setup = s;
          _error = null;
          _step = _Step.scan;
        });
      }
    } on ApiException catch (e) {
      // Включили с другого устройства — просто покажем актуальное состояние.
      if (e.code == 'two_factor_enabled') ref.invalidate(meProvider);
      _snack(twoFactorErrorText(e));
    } catch (_) {
      _snack('Нет связи с сервером');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Передумали на шаге с QR: секрет и пароль забываем сразу.
  void _cancelSetup() {
    _code.clear();
    _password.clear();
    setState(() {
      _setup = null;
      _error = null;
      _passwordError = null;
      _step = _Step.status;
    });
  }

  Future<void> _enable(String code) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    if (_password.text.isEmpty) return setState(() => _passwordError = 'Введите пароль');
    if (!isTotpCode(code.trim())) return setState(() => _error = 'Введите 6 цифр из приложения');
    setState(() {
      _busy = true;
      _error = null;
      _passwordError = null;
    });
    try {
      final codes = await api.enableTwoFactor(code.trim(), password: _password.text, logoutOthers: _logoutOthers);
      _password.clear();
      _code.clear();
      if (mounted) {
        setState(() {
          _codes = codes;
          _saved = false;
          _setup = null; // секрет больше не показываем
          _step = _Step.codes;
        });
      }
      ref.invalidate(meProvider);
    } on ApiException catch (e) {
      if (!mounted) return;
      final badPassword = e.code == 'wrong_password' || e.code == 'invalid_credentials';
      if (badPassword) {
        _password.clear();
      } else {
        _code.clear();
      }
      setState(() {
        if (badPassword) {
          _passwordError = 'Неверный пароль';
        } else {
          _error = e.code == 'invalid_code' ? 'Неверный код. Проверьте время на телефоне.' : twoFactorErrorText(e);
          _shake++;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Нет связи с сервером');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openInApp() async {
    final uri = Uri.tryParse(_setup?.uri ?? '');
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok) _snack('Не нашлось приложения-аутентификатора. Отсканируйте QR-код или введите ключ вручную.');
  }

  String get _codesText => '${_codes.join('\n')}\n';

  Future<void> _saveCodes() async {
    final s = ref.read(sessionProvider).value;
    final name = 'burrow-recovery-${s?.username ?? 'codes'}.txt';
    final text =
        'Коды восстановления Burrow для @${s?.username}:${s?.domain}\n'
        'Каждый код срабатывает один раз.\n\n$_codesText';
    try {
      final bytes = Uint8List.fromList(utf8.encode(text));
      final saved = await FilePicker.saveFile(fileName: name, mimeType: 'text/plain', bytes: bytes);
      if (saved != null) _snack('Коды сохранены');
    } catch (_) {
      _snack('Не удалось сохранить файл');
    }
  }

  Future<void> _disable() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => const _DisableDialog());
    if (ok == true) {
      ref.invalidate(meProvider);
      _snack('Двухфакторная защита отключена');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Коды восстановления не бросаем на полпути: выйти можно, только отметив, что сохранили.
    return PopScope(
      canPop: _step != _Step.codes || _saved,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _snack('Сначала сохраните коды восстановления и отметьте это');
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Двухфакторная защита'), automaticallyImplyLeading: _step != _Step.codes),
        body: ListView(
          padding: readablePadding(context),
          children: switch (_step) {
            _Step.status => _status(context),
            _Step.scan => _scan(context),
            _Step.codes => _recoveryCodes(context),
          },
        ),
      ),
    );
  }

  List<Widget> _status(BuildContext context) {
    final t = Theme.of(context);
    final me = ref.watch(meProvider);
    final on = me.value?.twoFactor;
    return [
      Panel(
        child: Row(
          children: [
            Icon(
              on == true ? Icons.verified_user_rounded : Icons.shield_outlined,
              size: 40,
              color: on == true ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    on == null ? 'Проверяем…' : (on ? 'Включена' : 'Выключена'),
                    style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    on == true
                        ? 'При входе на новом устройстве, кроме пароля, нужен код из приложения-аутентификатора.'
                        : 'Даже если пароль узнают, без кода из вашего телефона войти не получится.',
                    style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      if (on == false)
        FilledButton.icon(
          onPressed: _busy ? null : _start,
          icon: const Icon(Icons.lock_outline_rounded),
          label: const Text('Включить'),
        )
      else if (on == true)
        OutlinedButton.icon(
          onPressed: _disable,
          style: OutlinedButton.styleFrom(foregroundColor: t.colorScheme.error),
          icon: const Icon(Icons.lock_open_rounded),
          label: const Text('Отключить'),
        ),
      if (me.hasError && on == null)
        TextButton(onPressed: () => ref.invalidate(meProvider), child: const Text('Повторить')),
      const SizedBox(height: 16),
      Text(
        'Подойдёт любое приложение для одноразовых кодов: Aegis, 2FAS, Google Authenticator, Яндекс Ключ и другие.',
        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
    ];
  }

  List<Widget> _scan(BuildContext context) {
    final t = Theme.of(context);
    final s = _setup!;
    return [
      const SectionLabel('1. Добавьте аккаунт в приложение'),
      Panel(
        child: Column(
          children: [
            Text(
              'Отсканируйте QR-код приложением-аутентификатором.',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            // Белый фон и поля вокруг в любой теме: так код уверенно читают все сканеры.
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: QrImageView(
                data: s.uri,
                size: 200,
                padding: EdgeInsets.zero,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Colors.black,
                ),
              ),
            ),
            if (Platform.isAndroid) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _openInApp,
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Открыть в приложении-аутентификаторе'),
              ),
            ],
            const SizedBox(height: 16),
            Text('Или введите ключ вручную:', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: SelectableText(
                    groupSecret(s.secret),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 16, letterSpacing: 1),
                  ),
                ),
                IconButton(
                  tooltip: 'Скопировать ключ',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: s.secret));
                    _snack('Ключ скопирован');
                  },
                ),
              ],
            ),
          ],
        ),
      ),
      const SectionLabel('2. Подтвердите паролем и кодом из приложения'),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PasswordField(controller: _password, label: 'Пароль от аккаунта', errorText: _passwordError),
            const SizedBox(height: 12),
            TwoFactorCodeField(
              controller: _code,
              errorText: _error,
              shake: _shake,
              enabled: !_busy,
              autofocus: false,
              onSubmit: _enable,
            ),
            const SizedBox(height: 4),
            CheckboxListTile(
              value: _logoutOthers,
              onChanged: _busy ? null : (v) => setState(() => _logoutOthers = v ?? true),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: const Text('Выйти на остальных устройствах'),
              subtitle: Text(
                _logoutOthers
                    ? 'Войти на них снова можно будет только с кодом'
                    : 'Уже вошедшие устройства останутся в аккаунте',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          TextButton(onPressed: _busy ? null : _cancelSetup, child: const Text('Отмена')),
          const Spacer(),
          FilledButton(
            onPressed: _busy ? null : () => _enable(_code.text),
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                : const Text('Включить'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _recoveryCodes(BuildContext context) {
    final t = Theme.of(context);
    return [
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.verified_user_rounded, color: t.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Защита включена', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Сохраните коды восстановления. Если телефон потеряется, войти можно будет только с ними. '
              'Каждый код срабатывает один раз. Больше они показаны не будут.',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Panel(
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 24,
          runSpacing: 10,
          children: [
            for (final c in _codes)
              SelectableText(c, style: const TextStyle(fontFamily: 'monospace', fontSize: 17, letterSpacing: 1)),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _codesText));
                _snack('Коды скопированы');
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Копировать'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _saveCodes,
              icon: const Icon(Icons.download_rounded),
              label: const Text('В файл'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      CheckboxListTile(
        value: _saved,
        onChanged: (v) => setState(() => _saved = v ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: const Text('Я сохранил коды'),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: _saved
            ? () => setState(() {
                _codes = const [];
                _step = _Step.status;
              })
            : null,
        child: const Text('Готово'),
      ),
    ];
  }
}

/// Отключение: пароль и код (из приложения или код восстановления).
class _DisableDialog extends ConsumerStatefulWidget {
  const _DisableDialog();

  @override
  ConsumerState<_DisableDialog> createState() => _DisableDialogState();
}

class _DisableDialogState extends ConsumerState<_DisableDialog> {
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _recovery = false;
  bool _busy = false;
  String? _error;
  String? _passwordError;
  int _shake = 0;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit(String code) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    if (_password.text.isEmpty) return setState(() => _passwordError = 'Введите пароль');
    if (code.trim().isEmpty) return setState(() => _error = 'Введите код');
    setState(() {
      _busy = true;
      _error = null;
      _passwordError = null;
    });
    try {
      await api.disableTwoFactor(password: _password.text, code: code.trim());
      _password.clear();
      _code.clear();
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'wrong_password') {
        _password.clear();
        return setState(() => _passwordError = 'Неверный пароль');
      }
      // Защиту уже выключили (с другого устройства или администратор) — закрываем.
      if (e.code == 'two_factor_disabled') {
        _password.clear();
        return Navigator.pop(context, true);
      }
      _code.clear();
      setState(() {
        _error = twoFactorErrorText(e, recovery: _recovery);
        _shake++;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Нет связи с сервером');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // Фон темнее полей ввода: иначе в тёмной теме поля сливаются с диалогом.
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      title: const Text('Отключить защиту?'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Войти в аккаунт снова будет можно с одним паролем. Подтвердите паролем и кодом.',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              PasswordField(controller: _password, label: 'Пароль', autofocus: true, errorText: _passwordError),
              const SizedBox(height: 12),
              TwoFactorCodeField(
                controller: _code,
                recovery: _recovery,
                onRecoveryChanged: (v) => setState(() {
                  _recovery = v;
                  _error = null;
                }),
                errorText: _error,
                shake: _shake,
                enabled: !_busy,
                autofocus: false,
                onSubmit: _submit,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: _busy ? null : () => _submit(_code.text),
          child: const Text('Отключить'),
        ),
      ],
    );
  }
}
