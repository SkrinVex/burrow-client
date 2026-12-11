import 'package:material_ui/material_ui.dart';

/// Насколько пароль трудно подобрать: 0 — пусто, 1 — слабый … 4 — надёжный.
int passwordStrength(String p) {
  if (p.isEmpty) return 0;
  final lower = p.toLowerCase();
  if (p.length < 8 || _common.contains(lower)) return 1;
  var classes = 0;
  if (RegExp('[a-zа-яё]').hasMatch(p)) classes++;
  if (RegExp('[A-ZА-ЯЁ]').hasMatch(p)) classes++;
  if (RegExp('[0-9]').hasMatch(p)) classes++;
  if (RegExp(r'[^A-Za-zА-Яа-яЁё0-9]').hasMatch(p)) classes++;
  // «aaaaaaaa», «12345678», «qwertyui» — длинные, но предсказуемые.
  if (p.split('').toSet().length <= 3 || _sequences.any((s) => s.contains(lower))) return 1;
  var score = 1;
  if (p.length >= 10) score++;
  if (p.length >= 14) score++;
  if (classes >= 3) score++;
  return score.clamp(1, 4);
}

const _common = {
  'password',
  'password1',
  'password123',
  'qwerty123',
  'qwertyuiop',
  '12345678',
  '123456789',
  '1234567890',
  '11111111',
  '00000000',
  'iloveyou',
  'admin123',
  'superman',
  'football',
  'baseball',
  'sunshine',
  'princess',
  'zaq12wsx',
  '1q2w3e4r',
  '1q2w3e4r5t',
  'qazwsxedc',
  'йцукенгш',
  'пароль123',
};

const _sequences = [
  '0123456789012',
  'abcdefghijklmnopqrstuvwxyz',
  'qwertyuiopasdfghjklzxcvbnm',
  'йцукенгшщзхъфывапролджэячсмитьбю',
];

/// Поле пароля с глазком «показать». С [strength] — ещё и шкала надёжности
/// (для экранов, где пароль придумывают).
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    this.label = 'Пароль',
    this.strength = false,
    this.autofocus = false,
    this.errorText,
    this.helperText,
    this.onSubmitted,
    this.textInputAction,
  });

  final TextEditingController controller;
  final String label;
  final bool strength;
  final bool autofocus;
  final String? errorText;
  final String? helperText;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (widget.strength) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = widget.strength ? passwordStrength(widget.controller.text) : 0;
    final (label, color) = switch (s) {
      1 => ('Слабый — его легко подобрать', t.colorScheme.error),
      2 => ('Средний', const Color(0xFFF2B33D)),
      3 => ('Хороший', const Color(0xFF9DBA5A)),
      4 => ('Надёжный', const Color(0xFF5DBB63)),
      _ => ('', t.colorScheme.outline),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: widget.controller,
          obscureText: !_visible,
          autocorrect: false,
          enableSuggestions: false,
          autofocus: widget.autofocus,
          maxLength: 256,
          buildCounter: (_, {required currentLength, required isFocused, required maxLength}) => null,
          textInputAction: widget.textInputAction,
          keyboardType: _visible ? TextInputType.visiblePassword : null,
          onSubmitted: widget.onSubmitted,
          decoration: InputDecoration(
            labelText: widget.label,
            errorText: widget.errorText,
            errorMaxLines: 3,
            helperText: widget.strength && s > 0 ? null : widget.helperText,
            suffixIcon: IconButton(
              tooltip: _visible ? 'Скрыть пароль' : 'Показать пароль',
              icon: Icon(_visible ? Icons.visibility_off_outlined : Icons.visibility_outlined),
              onPressed: () => setState(() => _visible = !_visible),
            ),
          ),
        ),
        if (widget.strength && s > 0 && widget.errorText == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    for (var i = 1; i <= 4; i++) ...[
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          height: 4,
                          decoration: BoxDecoration(
                            color: i <= s ? color : t.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      if (i < 4) const SizedBox(width: 4),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(label, style: t.textTheme.bodySmall?.copyWith(color: color)),
              ],
            ),
          ),
      ],
    );
  }
}
