import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/models.dart';

/// Текст сообщения с разметкой: сущности (жирный, ссылка, упоминание) поверх текста.
/// Смещения — в UTF-16, это и есть индексы String в Dart, пересчёт не нужен.
///
/// Упоминание показывается так, как его набрали (как в Telegram): @alice остаётся
/// @alice, @bob:other.host — полным. По нажатию — профиль.
class MessageText extends StatefulWidget {
  const MessageText({super.key, required this.content, required this.style, required this.linkColor, this.onMention});

  final Content content;
  final TextStyle style;
  final Color linkColor;
  final void Function(String address)? onMention;

  /// Больше сущностей не рисуем: длинная разметка не должна вешать ленту.
  static const maxEntities = 1000;

  @override
  State<MessageText> createState() => _MessageTextState();
}

class _MessageTextState extends State<MessageText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _dropRecognizers();
    super.dispose();
  }

  void _dropRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _tap(VoidCallback onTap) {
    final r = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(r);
    return r;
  }

  Content get content => widget.content;
  Color get linkColor => widget.linkColor;

  @override
  Widget build(BuildContext context) {
    _dropRecognizers();
    final text = content.text;
    final entities = [...content.entities.take(MessageText.maxEntities)]..sort((a, b) => a.offset.compareTo(b.offset));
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
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }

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
      recognizer: widget.onMention == null || e.address == null ? null : _tap(() => widget.onMention!(e.address!)),
    ),
    'link' => TextSpan(
      text: s,
      style: TextStyle(color: linkColor, decoration: TextDecoration.underline),
      recognizer: _tap(() => openLink(context, e.url ?? s, shown: s)),
    ),
    _ => TextSpan(text: s),
  };
}

/// Открывает ссылку в браузере. Только http(s) и mailto: прочие схемы
/// (file:, intent: и т. п.) из чужого сообщения открывать нельзя.
/// Если текст ссылки не совпадает с адресом — сначала спрашиваем.
Future<void> openLink(BuildContext context, String raw, {String? shown}) async {
  var url = raw.trim();
  if (!url.contains('://') && !url.startsWith('mailto:')) url = 'https://$url';
  final uri = Uri.tryParse(url);
  if (uri == null || !const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Такую ссылку открыть нельзя')));
    return;
  }
  String bare(String v) => v.replaceFirst(RegExp(r'^(https?://)?(www\.)?'), '').replaceFirst(RegExp(r'/$'), '');
  if (shown != null && bare(shown.trim()).toLowerCase() != bare(url).toLowerCase()) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Открыть ссылку?'),
        content: SelectableText(url),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Открыть')),
        ],
      ),
    );
    if (ok != true) return;
  }
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Не удалось открыть $url')));
  }
}
