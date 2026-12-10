import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';

/// Текст сообщения с разметкой: сущности (жирный, ссылка, упоминание) поверх текста.
/// Смещения — в UTF-16, это и есть индексы String в Dart, пересчёт не нужен.
///
/// Упоминание показывается так, как его набрали (как в Telegram): @alice остаётся
/// @alice, @bob@other.host — полным. По нажатию — профиль.
class MessageText extends StatelessWidget {
  const MessageText({super.key, required this.content, required this.style, required this.linkColor, this.onMention});

  final Content content;
  final TextStyle style;
  final Color linkColor;
  final void Function(String address)? onMention;

  @override
  Widget build(BuildContext context) {
    final text = content.text;
    final entities = [...content.entities]..sort((a, b) => a.offset.compareTo(b.offset));
    final spans = <InlineSpan>[];
    var pos = 0;
    for (final e in entities) {
      final start = e.offset.clamp(0, text.length);
      final end = (e.offset + e.length).clamp(0, text.length);
      if (start < pos || end <= start) continue; // перекрытия пока не рисуем
      if (start > pos) spans.add(TextSpan(text: text.substring(pos, start)));
      spans.add(_span(e, text.substring(start, end)));
      pos = end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return Text.rich(TextSpan(style: style, children: spans));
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
