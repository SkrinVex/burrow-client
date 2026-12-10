import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';

/// Текст сообщения с разметкой: сущности (жирный, ссылка, упоминание) поверх текста.
/// Смещения — в UTF-16, это и есть индексы String в Dart, пересчёт не нужен.
///
/// Упоминание показывается так, как его набрали (как в Telegram): @alice остаётся
/// @alice, @bob:other.host — полным. По нажатию — профиль.
class MessageText extends StatelessWidget {
  const MessageText({super.key, required this.content, required this.style, required this.linkColor, this.onMention});

  final Content content;
  final TextStyle style;
  final Color linkColor;
  final void Function(String address)? onMention;

  @override
  Widget build(BuildContext context) {
    final text = content.text;
    final entities = [...content.entities.take(maxEntities)]..sort((a, b) => a.offset.compareTo(b.offset));
    final spans = <InlineSpan>[];
    var pos = 0;
    for (final e in entities) {
      if (e.length <= 0) continue;
      final start = _snap(text, e.offset.clamp(0, text.length));
      final end = _snap(text, (e.offset + e.length).clamp(0, text.length));
      if (start < pos || end <= start) continue; // перекрытия пока не рисуем
      if (start > pos) spans.add(TextSpan(text: text.substring(pos, start)));
      spans.add(_span(e, text.substring(start, end)));
      pos = end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return Text.rich(TextSpan(style: style, children: spans));
  }

  /// Больше сущностей не рисуем: длинная разметка не должна вешать ленту.
  static const maxEntities = 1000;

  /// Граница посреди суррогатной пары (эмодзи) сдвигается к началу символа,
  /// иначе substring порежет эмодзи на два битых знака.
  static int _snap(String text, int i) {
    if (i > 0 && i < text.length) {
      final u = text.codeUnitAt(i);
      if (u >= 0xDC00 && u <= 0xDFFF) return i - 1;
    }
    return i;
  }

  InlineSpan _span(Entity e, String s) => switch (e.type) {
    'bold' => TextSpan(
      text: s,
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
    'italic' => TextSpan(
      text: s,
      style: const TextStyle(fontStyle: FontStyle.italic),
    ),
    'strike' => TextSpan(
      text: s,
      style: const TextStyle(decoration: TextDecoration.lineThrough),
    ),
    'code' || 'pre' => TextSpan(
      text: s,
      style: const TextStyle(fontFamily: 'monospace'),
    ),
    'mention' => TextSpan(
      text: s,
      style: TextStyle(color: linkColor, fontWeight: FontWeight.w600),
      recognizer: onMention == null || e.address == null
          ? null
          : (TapGestureRecognizer()..onTap = () => onMention!(e.address!)),
    ),
    'link' => TextSpan(
      text: s,
      style: TextStyle(color: linkColor, decoration: TextDecoration.underline),
    ),
    _ => TextSpan(text: s),
  };
}
