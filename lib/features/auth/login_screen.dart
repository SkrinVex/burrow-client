import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/burrow_logo.dart';
import '../settings/about.dart';
import '../../widgets/panel.dart';
import '../../widgets/password_field.dart';
import '../../widgets/pill_switch.dart';
import 'two_factor_code.dart';
import 'qr_login_dialog.dart';

/// Шаг 2: вход или регистрация на найденном сервере.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, required this.server});

  final ServerInfo server;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _invite = TextEditingController();
  bool _register = false;
  bool _busy = false;
  String? _error;

  // Второй шаг входа (2FA): билет от сервера (5 минут, 5 попыток). Живёт только в памяти
  // этого экрана и стирается при успехе, отказе и возврате к паролю; в логи не попадает.
  String? _ticket;

  /// Билет выдан после сброса пароля: новый пароль вступит в силу после кода.
  bool _ticketAfterReset = false;

  /// Имя, для которого выдан билет (в сбросе его вводят в диалоге).
  String _ticketUser = '';

  bool get _canRegister => widget.server.registration != 'closed';
  bool get _needsInvite => widget.server.registration == 'invite_only';

  Future<void> _qr() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await showDialog<Object>(
        context: context,
        builder: (_) => QrLoginDialog(server: widget.server),
      );
      if (!mounted) return;
      if (res is TwoFactorRequired) {
        _askCode(res.ticket, username: '');
        return;
      }
      if (res is LoginResult) {
        await ref.read(sessionsProvider.notifier).completeQRLogin(widget.server, res);
        if (mounted) context.go('/');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Не удалось сохранить вход. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final session = ref.read(sessionsProvider.notifier);
    try {
      if (_register) {
        await session.register(
          widget.server,
          username: _username.text.trim(),
          password: _password.text,
          displayName: _name.text.trim(),
          invite: _invite.text.trim(),
        );
      } else {
        await session.login(widget.server, _username.text.trim(), _password.text);
      }
      // Первый вход роутер сам переведёт на список чатов; добавленный аккаунт — сюда.
      if (mounted) context.go('/');
    } on TwoFactorRequired catch (e) {
      _askCode(e.ticket);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e, st) {
      debugPrint('login failed: $e\n$st');
      if (mounted) setState(() => _error = 'Нет связи с сервером. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Пароль верный, нужна 2FA: показываем шаг с кодом. Пароль больше не нужен —
  /// не держим его в памяти, пока человек ищет телефон.
  void _askCode(String ticket, {String? username, bool afterReset = false}) {
    if (!mounted) return;
    _password.clear();
    setState(() {
      _ticket = ticket;
      _ticketAfterReset = afterReset;
      _ticketUser = username ?? _username.text.trim();
      _error = null;
    });
  }

  /// Назад к паролю (сами или билет истёк).
  void _backToPassword([String? error]) {
    setState(() {
      _ticket = null;
      _ticketAfterReset = false;
      _error = error;
    });
  }

  Future<void> _submitCode(String code) async {
    final ticket = _ticket;
    if (ticket == null) return;
    await ref.read(sessionsProvider.notifier).loginTwoFactor(widget.server, ticket, code);
    _ticket = null;
    // Первый вход роутер сам переведёт на список чатов; добавленный аккаунт — сюда.
    if (mounted) context.go('/');
  }

  Future<void> _forgot() async {
    final done = await showDialog<Object>(
      context: context,
      builder: (_) => _ResetDialog(server: widget.server, username: _username.text.trim()),
    );
    if (!mounted) return;
    // Сервер мог попросить код 2FA и после сброса пароля — тот же второй шаг.
    if (done is _ResetNeedsCode) return _askCode(done.ticket, username: done.username, afterReset: true);
    // После успешного сброса устройство уже вошло — роутер уведёт на список чатов.
    if (done == true) context.go('/');
  }

  Widget _codeStep() => TwoFactorLoginStep(
    key: ValueKey(_ticket),
    username: _ticketUser,
    afterReset: _ticketAfterReset,
    onSubmit: _submitCode,
    onBack: _backToPassword,
    onExpired: _backToPassword,
  );

  @override
  void dispose() {
    for (final c in [_username, _password, _name, _invite]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.server.server),
        actions: [
          TextButton.icon(
            onPressed: () => showServerHelp(context, widget.server),
            icon: const Icon(Icons.support_agent_rounded),
            label: const Text('Помощь'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [
                const Center(child: BurrowLogo(size: 64)),
                const SizedBox(height: 24),
                if (_canRegister && _ticket == null) ...[
                  PillSwitch<bool>(
                    options: const [(false, 'Вход'), (true, 'Регистрация')],
                    value: _register,
                    onChanged: (v) => setState(() {
                      _register = v;
                      _error = null;
                    }),
                  ),
                  const SizedBox(height: 16),
                ],
                Panel(
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _ticket != null
                        ? _codeStep()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: _username,
                                autocorrect: false,
                                maxLength: 32,
                                buildCounter: _noCounter,
                                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_]'))],
                                onChanged: _register ? (_) => setState(() {}) : null,
                                decoration: InputDecoration(
                                  labelText: 'Имя пользователя',
                                  prefixText: '@',
                                  helperText: _register
                                      ? 'Ваш адрес: @${_username.text.trim().isEmpty ? 'имя' : _username.text.trim()}:${widget.server.server}'
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (_register) ...[
                                TextField(
                                  controller: _name,
                                  maxLength: 64,
                                  buildCounter: _noCounter,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(labelText: 'Как вас зовут'),
                                ),
                                const SizedBox(height: 12),
                              ],
                              PasswordField(
                                controller: _password,
                                strength: _register,
                                helperText: _register ? 'Не короче 8 символов' : null,
                                onSubmitted: (_) => _submit(),
                              ),
                              if (_register && _needsInvite) ...[
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _invite,
                                  autocorrect: false,
                                  maxLength: 64,
                                  buildCounter: _noCounter,
                                  decoration: const InputDecoration(
                                    labelText: 'Код приглашения',
                                    helperText: 'Регистрация только по приглашению',
                                  ),
                                ),
                              ],
                              if (_error != null) ...[
                                const SizedBox(height: 16),
                                Text(_error!, style: TextStyle(color: t.colorScheme.error)),
                              ],
                              const SizedBox(height: 20),
                              FilledButton(
                                onPressed: _busy ? null : _submit,
                                child: _busy
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(strokeWidth: 2.5),
                                      )
                                    : Text(_register ? 'Создать аккаунт' : 'Войти'),
                              ),
                              if (!_register) ...[
                                if (widget.server.qrLogin && widget.server.api.startsWith('https://')) ...[
                                  const SizedBox(height: 10),
                                  OutlinedButton.icon(
                                    onPressed: _busy ? null : _qr,
                                    icon: const Icon(Icons.qr_code_rounded),
                                    label: const Text('Войти по QR-коду'),
                                  ),
                                ],
                                const SizedBox(height: 4),
                                TextButton(onPressed: _busy ? null : _forgot, child: const Text('Забыли пароль?')),
                              ],
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget? _noCounter(BuildContext _, {required int currentLength, required bool isFocused, required int? maxLength}) =>
    null;

/// Сброс принят, но на аккаунте 2FA: новый пароль ждёт кода из приложения.
class _ResetNeedsCode {
  const _ResetNeedsCode(this.ticket, this.username);

  final String ticket;
  final String username;
}

/// «Забыли пароль?»: пароль восстанавливает администратор сервера — он выдаёт
/// одноразовый код, с ним здесь задаётся новый пароль.
class _ResetDialog extends ConsumerStatefulWidget {
  const _ResetDialog({required this.server, required this.username});

  final ServerInfo server;
  final String username;

  @override
  ConsumerState<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends ConsumerState<_ResetDialog> {
  late final _username = TextEditingController(text: widget.username);
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_username, _code, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_username.text.trim().isEmpty || _code.text.trim().isEmpty) {
      return setState(() => _error = 'Введите имя пользователя и код');
    }
    if (_password.text.length < 8) return setState(() => _error = 'Пароль — не короче 8 символов');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(sessionsProvider.notifier)
          .resetPassword(
            widget.server,
            username: _username.text.trim(),
            code: _code.text.trim(),
            password: _password.text,
          );
      if (mounted) Navigator.pop(context, true);
    } on TwoFactorRequired catch (e) {
      _password.clear();
      if (mounted) Navigator.pop(context, _ResetNeedsCode(e.ticket, _username.text.trim()));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Нет связи с сервером. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return AlertDialog(
      title: const Text('Новый пароль'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Пароль восстанавливает администратор сервера ${widget.server.server}. '
              'Попросите у него код сброса и введите его здесь.',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => showServerHelp(context, widget.server),
                icon: const Icon(Icons.support_agent_rounded),
                label: const Text('Как связаться с администратором'),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _username,
              autocorrect: false,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_]'))],
              decoration: const InputDecoration(labelText: 'Имя пользователя', prefixText: '@'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              autocorrect: false,
              autofocus: widget.username.isNotEmpty,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [TextInputFormatter.withFunction((_, v) => v.copyWith(text: v.text.toUpperCase()))],
              decoration: const InputDecoration(labelText: 'Код сброса', hintText: 'XXXX-XXXX-XXXX'),
            ),
            const SizedBox(height: 12),
            PasswordField(
              controller: _password,
              label: 'Новый пароль',
              strength: true,
              helperText: 'Не короче 8 символов',
              errorText: _error,
              onSubmitted: (_) => _busy ? null : _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: _busy ? null : _submit, child: const Text('Сохранить и войти')),
      ],
    );
  }
}
