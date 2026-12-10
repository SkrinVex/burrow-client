import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/burrow_logo.dart';
import '../../widgets/panel.dart';
import '../../widgets/pill_switch.dart';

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

  bool get _canRegister => widget.server.registration != 'closed';
  bool get _needsInvite => widget.server.registration == 'invite_only';

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final session = ref.read(sessionProvider.notifier);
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
      // Дальше роутер сам переведёт на список чатов.
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e, st) {
      debugPrint('login failed: $e\n$st');
      if (mounted) setState(() => _error = 'Нет связи с сервером. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
      appBar: AppBar(title: Text(widget.server.server)),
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
                if (_canRegister) ...[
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
                    child: Column(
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
                        TextField(
                          controller: _password,
                          obscureText: true,
                          maxLength: 256,
                          buildCounter: _noCounter,
                          decoration: InputDecoration(
                            labelText: 'Пароль',
                            helperText: _register ? 'Не короче 8 символов' : null,
                          ),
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
