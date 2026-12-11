import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';

/// Код из приложения-аутентификатора: ровно 6 цифр (пробелы и дефисы при вставке отбрасываются).
bool isTotpCode(String s) => RegExp(r'^\d{6}$').hasMatch(s);

/// «45 с», «2 мин», «1 ч 5 мин» — сколько ещё ждать.
String waitLabel(Duration d) {
  final s = math.max(1, (d.inMilliseconds / 1000).ceil());
  if (s < 60) return '$s с';
  final m = (s / 60).ceil();
  if (m < 60) return '$m мин';
  final h = m ~/ 60, rest = m % 60;
  return rest == 0 ? '$h ч' : '$h ч $rest мин';
}

/// Что сказать человеку об ошибке кода подтверждения (вход, включение и отключение защиты).
String twoFactorErrorText(ApiException e, {bool recovery = false}) => switch (e.code) {
  'invalid_code' => recovery ? 'Неверный или уже использованный код' : 'Неверный код',
  'wrong_password' => 'Неверный пароль',
  _ when e.code == 'rate_limited' || e.status == 429 =>
    e.retryAfter == null
        ? 'Слишком много попыток. Подождите немного.'
        : 'Слишком много попыток. Попробуйте через ${waitLabel(e.retryAfter!)}.',
  _ => e.message.isEmpty ? 'Не получилось, попробуйте ещё раз' : e.message,
};

/// Второй шаг входа: пароль верный, сервер выдал билет и ждёт код
/// из приложения-аутентификатора или код восстановления.
///
/// [onSubmit] завершает вход (бросает [ApiException]). Неверный код — остаёмся здесь;
/// сгоревший билет (`ticket_invalid`) — [onExpired], назад к паролю. Это не разлогин.
class TwoFactorLoginStep extends StatefulWidget {
  const TwoFactorLoginStep({
    super.key,
    required this.username,
    required this.onSubmit,
    required this.onBack,
    required this.onExpired,
    this.afterReset = false,
  });

  final String username;
  final Future<void> Function(String code) onSubmit;
  final VoidCallback onBack;
  final void Function(String message) onExpired;

  /// Шаг после сброса пароля: новый пароль заработает только после кода.
  final bool afterReset;

  @override
  State<TwoFactorLoginStep> createState() => _TwoFactorLoginStepState();
}

class _TwoFactorLoginStepState extends State<TwoFactorLoginStep> {
  final _code = TextEditingController();
  bool _recovery = false;
  bool _busy = false;
  String? _error;
  int _shake = 0;

  // 429: сколько секунд ещё ждать; тикер раз в секунду ведёт обратный отсчёт.
  int _waitLeft = 0;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    _code.dispose();
    super.dispose();
  }

  Duration? get _wait => _waitLeft > 0 ? Duration(seconds: _waitLeft) : null;

  void _startWait(Duration d) {
    _waitLeft = math.max(1, (d.inMilliseconds / 1000).ceil());
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() {
        _waitLeft--;
        if (_waitLeft <= 0) {
          t.cancel();
          _error = null;
        }
      });
    });
  }

  Future<void> _submit(String code) async {
    code = code.trim();
    if (code.isEmpty || _busy || _wait != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(code);
      _code.clear();
    } on ApiException catch (e) {
      if (!mounted) return;
      _code.clear();
      if (e.code == 'ticket_invalid') {
        // Билет живёт 5 минут и 5 попыток. Сеанса ещё нет — это не разлогин, а вход заново.
        widget.onExpired(
          widget.afterReset
              ? 'Время на ввод кода вышло, пароль не изменён. Сбросьте его ещё раз.'
              : 'Время на ввод кода вышло. Введите пароль ещё раз.',
        );
        return;
      }
      if (e.status == 429) _startWait(e.retryAfter ?? const Duration(seconds: 30));
      setState(() {
        _error = twoFactorErrorText(e, recovery: _recovery);
        _shake++;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Нет связи с сервером. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final wait = _wait;
    final blocked = _busy || wait != null;
    final name = widget.username.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.verified_user_outlined, color: t.colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Код подтверждения', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _recovery
              ? 'Введите один из кодов восстановления, которые вы сохранили при включении защиты.'
              : '${name.isEmpty ? 'На аккаунте' : 'На аккаунте @$name'} включена двухфакторная защита. '
                    'Введите 6 цифр из приложения-аутентификатора.',
          style: TextStyle(color: t.colorScheme.onSurfaceVariant),
        ),
        if (widget.afterReset) ...[
          const SizedBox(height: 8),
          Text(
            'Новый пароль начнёт действовать после ввода кода.',
            style: TextStyle(color: t.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 20),
        TwoFactorCodeField(
          controller: _code,
          recovery: _recovery,
          onRecoveryChanged: (v) => setState(() {
            _recovery = v;
            if (wait == null) _error = null;
          }),
          errorText: wait != null ? 'Слишком много попыток. Попробуйте через ${waitLabel(wait)}.' : _error,
          shake: _shake,
          enabled: !blocked,
          onSubmit: _submit,
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: blocked ? null : () => _submit(_code.text),
          child: _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : const Text('Войти'),
        ),
        const SizedBox(height: 4),
        TextButton(onPressed: _busy ? null : widget.onBack, child: const Text('Назад')),
      ],
    );
  }
}

/// Поле кода подтверждения. Шесть цифр отправляются сами, как только введены;
/// код восстановления — кнопкой или Enter. Неверный код — поле вздрагивает.
class TwoFactorCodeField extends StatefulWidget {
  const TwoFactorCodeField({
    super.key,
    required this.controller,
    required this.onSubmit,
    this.recovery = false,
    this.onRecoveryChanged,
    this.errorText,
    this.shake = 0,
    this.enabled = true,
    this.autofocus = true,
  });

  final TextEditingController controller;
  final void Function(String code) onSubmit;

  /// Вместо шести цифр — код восстановления.
  final bool recovery;

  /// null — переключателя «Использовать код восстановления» нет.
  final ValueChanged<bool>? onRecoveryChanged;
  final String? errorText;

  /// Меняется — поле вздрагивает (неверный код).
  final int shake;
  final bool enabled;
  final bool autofocus;

  @override
  State<TwoFactorCodeField> createState() => _TwoFactorCodeFieldState();
}

class _TwoFactorCodeFieldState extends State<TwoFactorCodeField> {
  final _focus = FocusNode();

  @override
  void didUpdateWidget(TwoFactorCodeField old) {
    super.didUpdateWidget(old);
    if (old.shake != widget.shake || old.recovery != widget.recovery) _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _changed(String v) {
    if (!widget.recovery && isTotpCode(v) && widget.enabled) widget.onSubmit(v);
  }

  void _submit() {
    final v = widget.controller.text.trim();
    if (v.isNotEmpty && widget.enabled) widget.onSubmit(v);
  }

  @override
  Widget build(BuildContext context) {
    final recovery = widget.recovery;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Shake(
          trigger: widget.shake,
          child: TextField(
            key: ValueKey(recovery),
            controller: widget.controller,
            focusNode: _focus,
            enabled: widget.enabled,
            autofocus: widget.autofocus,
            autocorrect: false,
            enableSuggestions: false,
            textAlign: TextAlign.center,
            keyboardType: recovery ? TextInputType.visiblePassword : TextInputType.number,
            autofillHints: recovery ? null : const [AutofillHints.oneTimeCode],
            textCapitalization: recovery ? TextCapitalization.characters : TextCapitalization.none,
            maxLength: recovery ? 11 : 6,
            buildCounter: (_, {required currentLength, required isFocused, required maxLength}) => null,
            inputFormatters: recovery
                ? [
                    FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')),
                    TextInputFormatter.withFunction((_, v) => v.copyWith(text: v.text.toUpperCase())),
                  ]
                : [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(fontSize: 24, letterSpacing: 6, fontFeatures: [FontFeature.tabularFigures()]),
            decoration: InputDecoration(
              hintText: recovery ? 'XXXXX-XXXXX' : '000000',
              helperText: recovery
                  ? 'Каждый код восстановления срабатывает один раз'
                  : 'Код из приложения-аутентификатора',
              errorText: widget.errorText,
              errorMaxLines: 3,
              helperMaxLines: 2,
            ),
            onChanged: _changed,
            onSubmitted: (_) => _submit(),
          ),
        ),
        if (widget.onRecoveryChanged != null)
          Align(
            child: TextButton(
              onPressed: widget.enabled
                  ? () {
                      widget.controller.clear();
                      widget.onRecoveryChanged!(!recovery);
                    }
                  : null,
              child: Text(recovery ? 'Ввести код из приложения' : 'Использовать код восстановления'),
            ),
          ),
      ],
    );
  }
}

/// Короткое горизонтальное «нет-нет» при смене [trigger].
class Shake extends StatefulWidget {
  const Shake({super.key, required this.trigger, required this.child});

  final int trigger;
  final Widget child;

  @override
  State<Shake> createState() => _ShakeState();
}

class _ShakeState extends State<Shake> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void didUpdateWidget(Shake old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) {
      // Затухающая синусоида: три колебания, к концу — на месте.
      final dx = math.sin(_c.value * math.pi * 6) * 10 * (1 - _c.value);
      return Transform.translate(offset: Offset(dx, 0), child: child);
    },
    child: widget.child,
  );
}
