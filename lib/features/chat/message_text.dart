import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/links/burrow_links.dart';
import '../../core/links/idn.dart';
import '../../core/links/link_prefs.dart';
import '../../core/text/links.dart';

/// Текст сообщения с разметкой: сущности (жирный, ссылка, упоминание) поверх текста.
/// Смещения — в UTF-16, это и есть индексы String в Dart, пересчёт не нужен.
///
/// Упоминание показывается так, как его набрали (как в Telegram): @alice остаётся
/// @alice, @bob:other.host — полным. По нажатию — профиль.
///
/// Адреса http(s) в обычном тексте тоже становятся ссылками. Ссылку из чужого
/// сообщения перед открытием подтверждают (см. [openLink]), из своего — открываем сразу.
class MessageText extends StatefulWidget {
  const MessageText({
    super.key,
    required this.content,
    required this.style,
    required this.linkColor,
    this.onMention,
    this.mine = false,
  });

  final Content content;
  final TextStyle style;
  final Color linkColor;
  final void Function(String address)? onMention;

  /// Своё сообщение: ссылки открываются без вопроса.
  final bool mine;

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
      if (start > pos) _plain(spans, text.substring(pos, start));
      spans.add(_span(e, text.substring(start, end)));
      pos = end;
    }
    if (pos < text.length) _plain(spans, text.substring(pos));
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }

  /// Обычный текст: найденные в нём адреса — ссылки.
  void _plain(List<InlineSpan> spans, String s) {
    var pos = 0;
    for (final l in findLinks(s)) {
      if (l.start > pos) spans.add(TextSpan(text: s.substring(pos, l.start)));
      spans.add(_link(l.url, l.url));
      pos = l.end;
    }
    if (pos < s.length) spans.add(TextSpan(text: pos == 0 ? s : s.substring(pos)));
  }

  TextSpan _link(String url, String shown) => TextSpan(
    text: shown,
    style: TextStyle(color: linkColor, decoration: TextDecoration.underline),
    recognizer: _tap(() => openLink(context, url, shown: shown, trusted: widget.mine)),
  );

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
    'link' => _link(e.url ?? s, s),
    _ => TextSpan(text: s),
  };
}

/// Открывает ссылку в браузере. Только http(s) и mailto: прочие схемы
/// (file:, intent: и т. п.) из чужого сообщения открывать нельзя.
///
/// Ссылка из чужого сообщения ([trusted] = false) — сначала «Открыть ссылку?» с доменом
/// крупно; можно попросить больше не спрашивать для домена. Если текст ссылки не совпадает
/// с адресом или в домене смешаны алфавиты — спрашиваем всегда.
/// Ссылки на профили, чаты и приглашения своих серверов открываются в приложении.
Future<void> openLink(BuildContext context, String raw, {String? shown, bool trusted = false}) async {
  var url = raw.trim();
  if (!url.contains('://') && !url.startsWith('mailto:')) url = 'https://$url';
  final uri = Uri.tryParse(url);
  if (uri == null || !const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Такую ссылку открыть нельзя')));
    return;
  }
  if (uri.scheme != 'mailto' && isBurrowLink(uri, _accountDomains(context))) {
    if (await openBurrowLink(uri)) return;
    if (!context.mounted) return;
  }
  String bare(String v) => v.replaceFirst(RegExp(r'^(https?://)?(www\.)?'), '').replaceFirst(RegExp(r'/$'), '');
  final disguised = shown != null && bare(shown.trim()).toLowerCase() != bare(url).toLowerCase();
  final host = uri.scheme == 'mailto' ? '' : displayHost(uri.host);
  final mixed = host.isNotEmpty && hasMixedScripts(uri.host);
  if (!trusted || disguised) {
    final ask = mixed || disguised || host.isEmpty || !await LinkPrefs.isTrusted(host);
    if (!context.mounted) return;
    if (ask) {
      final r = await showModalBottomSheet<_LinkChoice>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => _ConfirmLink(url: url, uri: uri, host: host, mixed: mixed, canTrust: !mixed && !disguised),
      );
      if (r == null || r.action == _LinkAction.cancel || !context.mounted) return;
      if (r.action == _LinkAction.copy) {
        await Clipboard.setData(ClipboardData(text: url));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ссылка скопирована')));
        }
        return;
      }
      if (r.trust && host.isNotEmpty) await LinkPrefs.trust(host);
    }
  }
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Не удалось открыть $url')));
  }
}

/// Домены аккаунтов на устройстве (вне ProviderScope — пусто).
List<String> _accountDomains(BuildContext context) {
  try {
    return [
      for (final a
          in ProviderScope.containerOf(context, listen: false).read(sessionsProvider).value?.all ?? const []) ...[
        a.domain,
        ?_apiHost(a.apiBase),
      ],
    ];
  } catch (_) {
    return const [];
  }
}

/// Хост API (с портом, если он есть): сайт сервера бывает на поддомене домена адресов.
String? _apiHost(String apiBase) {
  final u = Uri.tryParse(apiBase);
  if (u == null || u.host.isEmpty) return null;
  return u.hasPort ? '${u.host}:${u.port}' : u.host;
}

enum _LinkAction { open, copy, cancel }

class _LinkChoice {
  const _LinkChoice(this.action, {this.trust = false});

  final _LinkAction action;
  final bool trust;
}

/// «Открыть ссылку?»: домен крупно, полный адрес мелко, предупреждение о подделке.
class _ConfirmLink extends StatefulWidget {
  const _ConfirmLink({
    required this.url,
    required this.uri,
    required this.host,
    required this.mixed,
    required this.canTrust,
  });

  final String url;
  final Uri uri;
  final String host;
  final bool mixed;
  final bool canTrust;

  @override
  State<_ConfirmLink> createState() => _ConfirmLinkState();
}

class _ConfirmLinkState extends State<_ConfirmLink> {
  bool _trust = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = t.colorScheme;
    final punycode = widget.host.isNotEmpty && widget.host != widget.uri.host.toLowerCase();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Открыть ссылку?', style: t.textTheme.titleLarge),
            const SizedBox(height: 14),
            if (widget.host.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: (widget.mixed ? s.error : s.primary).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.host,
                      style: t.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: widget.mixed ? s.error : s.primary,
                      ),
                    ),
                    if (punycode)
                      Text(widget.uri.host, style: t.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant)),
                  ],
                ),
              ),
            if (widget.mixed) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, color: s.error, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'В адресе смешаны буквы разных алфавитов — так часто маскируют поддельные сайты.',
                      style: TextStyle(color: s.error),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            SelectableText(widget.url, maxLines: 4, style: t.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant)),
            if (widget.canTrust && widget.host.isNotEmpty)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _trust,
                onChanged: (v) => setState(() => _trust = v ?? false),
                title: Text('Больше не спрашивать для ${widget.host}'),
              )
            else
              const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, const _LinkChoice(_LinkAction.cancel)),
                  child: const Text('Отмена'),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => Navigator.pop(context, const _LinkChoice(_LinkAction.copy)),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Скопировать'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _LinkChoice(_LinkAction.open, trust: _trust)),
                  child: const Text('Открыть'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
