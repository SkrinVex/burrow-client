import 'dart:async';

import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/api/api_client.dart';
import '../../core/links/social_links.dart';
import '../chat/message_text.dart' show openLink;

/// Значок соцсети.
FaIconData socialIcon(String kind) => switch (kind) {
  'telegram' => FontAwesomeIcons.telegram,
  'discord' => FontAwesomeIcons.discord,
  'youtube' => FontAwesomeIcons.youtube,
  'github' => FontAwesomeIcons.github,
  'vk' => FontAwesomeIcons.vk,
  'instagram' => FontAwesomeIcons.instagram,
  'x' => FontAwesomeIcons.xTwitter,
  'tiktok' => FontAwesomeIcons.tiktok,
  'twitch' => FontAwesomeIcons.twitch,
  _ => FontAwesomeIcons.globe,
};

/// Фирменный цвет; у чёрных логотипов (GitHub, X, TikTok) и сайта — цвет темы.
Color socialColor(BuildContext context, String kind) => switch (kind) {
  'telegram' => const Color(0xFF2AABEE),
  'discord' => const Color(0xFF5865F2),
  'youtube' => const Color(0xFFFF3333),
  'vk' => const Color(0xFF0077FF),
  'instagram' => const Color(0xFFE1306C),
  'twitch' => const Color(0xFF9146FF),
  'site' => Theme.of(context).colorScheme.primary,
  _ => Theme.of(context).colorScheme.onSurface,
};

/// Соцсети в профиле: «таблетки» с фирменным значком и @именем или адресом.
/// Показываются только ссылки, прошедшие ту же проверку, что и ввод: профиль с чужого
/// сервера мог прийти с чем угодно. Открываются через обычное «Открыть ссылку?».
class SocialLinksRow extends StatelessWidget {
  const SocialLinksRow({super.key, required this.links});

  final List<ProfileLink> links;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final shown = links.where(isShownSocial).take(maxSocialLinks).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final l in shown)
          Tooltip(
            message: socialTitles[l.kind] ?? l.kind,
            child: Material(
              color: socialColor(context, l.kind).withValues(alpha: t.brightness == Brightness.dark ? 0.18 : 0.12),
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _open(context, l),
                onLongPress: () => _copy(context, l.value, 'Скопировано: ${l.value}'),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FaIcon(socialIcon(l.kind), size: 16, color: socialColor(context, l.kind)),
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Text(
                          socialLabel(l),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _open(BuildContext context, ProfileLink l) async {
    final url = socialUrl(l.kind, l.value);
    if (url == null) {
      // Имя в Discord: ссылки на профиль у него нет, его ищут по имени.
      return _copy(context, normalizeSocial(l.value), 'Имя в Discord скопировано: ${normalizeSocial(l.value)}');
    }
    await openLink(context, url.toString());
  }

  Future<void> _copy(BuildContext context, String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
  }
}

/// Правка соцсетей: до шести строк «вид + имя или ссылка».
class SocialLinksEditor extends StatefulWidget {
  const SocialLinksEditor({super.key, required this.initial, this.api, this.verifySupported = false});

  final ApiClient? api;
  final bool verifySupported;

  final List<ProfileLink> initial;

  @override
  State<SocialLinksEditor> createState() => SocialLinksEditorState();
}

class _Row {
  _Row(this.kind, String value) : text = TextEditingController(text: value);

  String kind;
  final TextEditingController text;
  String? error;
  Timer? verifyTimer;
  int verifySeq = 0;
  String? verifiedKey;
  String? verifyStatus; // null | checking | exists | not_found | unverifiable
  String verifyReason = '';

  void cancelVerify() {
    verifyTimer?.cancel();
    verifyTimer = null;
  }
}

class SocialLinksEditorState extends State<SocialLinksEditor> {
  late final List<_Row> _rows = [for (final l in widget.initial) _Row(l.kind, l.value)];
  bool _verifyingAll = false;

  int _verifyAllSeq = 0;

  @override
  void didUpdateWidget(SocialLinksEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.verifySupported != widget.verifySupported || oldWidget.api != widget.api) {
      for (final r in _rows) {
        r.cancelVerify();
        r.verifySeq++;
        if (!widget.verifySupported) {
          r.verifiedKey = null;
          r.verifyStatus = null;
          r.verifyReason = '';
        } else if (r.verifyStatus == 'checking') {
          r.verifyStatus = null;
          r.verifyReason = '';
        }
      }
      _verifyAllSeq++;
      _verifyingAll = false;
    }
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.cancelVerify();
      r.text.dispose();
    }
    super.dispose();
  }

  String? _listError;

  /// Ошибка всего списка (отказ сервера) под строками; null — убрать.
  void setError(String? text) => setState(() => _listError = text);

  /// Есть ли ссылки, про которые сервер точно ответил, что аккаунт/сайт не найден.
  bool get hasNotFound => _rows.any((r) => r.verifyStatus == 'not_found');

  String _rowKey(_Row r) => '${r.kind}\u0000${normalizeSocial(r.text.text)}';

  void _scheduleVerify(_Row r) {
    r.cancelVerify();
    r.verifySeq++;
    if (!widget.verifySupported || widget.api == null) return;
    final raw = r.text.text;
    if (raw.trim().isEmpty || validateSocial(r.kind, raw) != null) {
      setState(() {
        r.verifyStatus = null;
        r.verifyReason = '';
        r.verifiedKey = null;
      });
      return;
    }
    final normalized = normalizeSocial(raw);
    final key = '${r.kind}\u0000$normalized';
    if (key == r.verifiedKey && r.verifyStatus != null) return;
    r.verifyTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted && _rows.contains(r)) {
        unawaited(_verifyRow(r, key, ProfileLink(r.kind, normalized)));
      }
    });
  }

  Future<void> _verifyRow(_Row r, String key, ProfileLink link) async {
    final api = widget.api;
    if (api == null || !widget.verifySupported) return;
    final seq = ++r.verifySeq;
    setState(() {
      r.verifyStatus = 'checking';
      r.verifyReason = '';
      _listError = null;
    });
    try {
      final results = await api.verifyProfileLinks([link]);
      if (!mounted || !_rows.contains(r) || r.verifySeq != seq) return;
      final res = results.isNotEmpty ? results.first : null;
      setState(() {
        r.verifiedKey = key;
        r.verifyStatus = res?.status ?? 'unverifiable';
        r.verifyReason = res?.reason ?? '';
      });
    } on ApiException catch (e) {
      if (!mounted || !_rows.contains(r) || r.verifySeq != seq) return;
      final limited = e.code == 'rate_limited';
      final msg = limited
          ? (e.message.isNotEmpty ? e.message : 'Слишком много проверок — подождите немного')
          : 'Не удалось проверить';
      setState(() {
        r.verifyStatus = 'unverifiable';
        r.verifyReason = msg;
        if (limited) _listError = msg;
      });
    } catch (_) {
      if (!mounted || !_rows.contains(r) || r.verifySeq != seq) return;
      setState(() {
        r.verifyStatus = 'unverifiable';
        r.verifyReason = 'Не удалось проверить';
      });
    }
  }

  /// Проверяет все синтаксически корректные ссылки одним пакетным запросом.
  Future<void> verifyAll() async {
    final api = widget.api;
    if (api == null || !widget.verifySupported) return;
    final targets = <(_Row row, String key, ProfileLink link, int seq)>[];
    for (final r in _rows) {
      r.cancelVerify();
      final err = validateSocial(r.kind, r.text.text);
      if (err != null) {
        r.error = err;
        continue;
      }
      final link = ProfileLink(r.kind, normalizeSocial(r.text.text));
      final seq = ++r.verifySeq;
      r.verifyStatus = 'checking';
      r.verifyReason = '';
      targets.add((r, '${r.kind}\u0000${link.value}', link, seq));
    }
    if (targets.isEmpty) {
      setState(() => _listError = null);
      return;
    }
    final allSeq = ++_verifyAllSeq;
    setState(() {
      _verifyingAll = true;
      _listError = null;
    });
    try {
      final results = await api.verifyProfileLinks([for (final t in targets) t.$3]);
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < targets.length; i++) {
          final target = targets[i];
          if (!_rows.contains(target.$1) || target.$1.verifySeq != target.$4) continue;
          final res = i < results.length ? results[i] : null;
          target.$1.verifiedKey = target.$2;
          target.$1.verifyStatus = res?.status ?? 'unverifiable';
          target.$1.verifyReason = res?.reason ?? '';
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      final limited = e.code == 'rate_limited';
      final msg = limited
          ? (e.message.isNotEmpty ? e.message : 'Слишком много проверок — подождите немного')
          : 'Не удалось проверить';
      setState(() {
        if (limited) _listError = msg;
        for (final target in targets) {
          if (!_rows.contains(target.$1) || target.$1.verifySeq != target.$4) continue;
          target.$1.verifyStatus = 'unverifiable';
          target.$1.verifyReason = msg;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        for (final target in targets) {
          if (!_rows.contains(target.$1) || target.$1.verifySeq != target.$4) continue;
          target.$1.verifyStatus = 'unverifiable';
          target.$1.verifyReason = 'Не удалось проверить';
        }
      });
    } finally {
      if (mounted && _verifyAllSeq == allSeq) setState(() => _verifyingAll = false);
    }
  }

  /// Список для сервера или null, если в строках ошибки (они подсвечены).
  List<ProfileLink>? collect() {
    var ok = true;
    for (final r in _rows) {
      r.error = validateSocial(r.kind, r.text.text);
      if (r.error != null) ok = false;
    }
    setState(() => _listError = null);
    if (!ok) return null;
    return [for (final r in _rows) ProfileLink(r.kind, normalizeSocial(r.text.text))];
  }

  /// Изменилось ли что-то относительно сохранённого.
  bool get changed {
    if (_rows.length != widget.initial.length) return true;
    for (var i = 0; i < _rows.length; i++) {
      if (_rows[i].kind != widget.initial[i].kind || normalizeSocial(_rows[i].text.text) != widget.initial[i].value) {
        return true;
      }
    }
    return false;
  }

  Future<void> _add() async {
    final kind = await _pickKind(context);
    if (kind == null || !mounted) return;
    setState(() => _rows.add(_Row(kind, '')));
  }

  Future<void> _changeKind(_Row r) async {
    final kind = await _pickKind(context, current: r.kind);
    if (kind == null || !mounted) return;
    r.cancelVerify();
    r.verifySeq++;
    setState(() {
      r.kind = kind;
      r.verifiedKey = null;
      r.verifyStatus = null;
      r.verifyReason = '';
      _listError = null;
      r.error = r.text.text.trim().isEmpty ? null : validateSocial(kind, r.text.text);
    });
    if (r.text.text.trim().isNotEmpty && r.error == null) {
      _scheduleVerify(r);
    }
  }

  Widget? _verifySuffix(ThemeData t, _Row r) {
    if (!widget.verifySupported) return null;
    return switch (r.verifyStatus) {
      'checking' => const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      'exists' => const Tooltip(
        message: 'Аккаунт найден',
        child: Icon(Icons.check_circle_rounded, color: Colors.green, size: 20),
      ),
      'not_found' => Tooltip(
        message: r.verifyReason.isNotEmpty ? r.verifyReason : 'Аккаунт не найден',
        child: Icon(Icons.error_outline_rounded, color: t.colorScheme.error, size: 20),
      ),
      'unverifiable' => Tooltip(
        message: r.verifyReason.isNotEmpty ? r.verifyReason : 'Не удалось проверить автоматически',
        child: Icon(Icons.help_outline_rounded, color: t.colorScheme.onSurfaceVariant, size: 20),
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in _rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: IconButton(
                    tooltip: socialTitles[r.kind],
                    onPressed: () => _changeKind(r),
                    icon: FaIcon(socialIcon(r.kind), color: socialColor(context, r.kind)),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    controller: r.text,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    maxLength: 256,
                    buildCounter: (_, {required currentLength, required isFocused, required maxLength}) => null,
                    onChanged: (v) {
                      final curKey = _rowKey(r);
                      setState(() {
                        _listError = null;
                        if (r.error != null) r.error = validateSocial(r.kind, v);
                        if (r.verifiedKey != curKey) {
                          r.verifySeq++;
                          r.verifyStatus = null;
                          r.verifyReason = '';
                        }
                      });
                      _scheduleVerify(r);
                    },
                    decoration: InputDecoration(
                      labelText: socialTitles[r.kind],
                      hintText: socialHint(r.kind),
                      errorText:
                          r.error ??
                          (r.verifyStatus == 'not_found'
                              ? (r.verifyReason.isNotEmpty ? r.verifyReason : 'Аккаунт не найден')
                              : null),
                      errorMaxLines: 2,
                      suffixIcon: _verifySuffix(t, r),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: IconButton(
                    tooltip: 'Убрать',
                    onPressed: () {
                      r.cancelVerify();
                      r.verifySeq++;
                      setState(() {
                        _listError = null;
                        _rows.remove(r);
                      });
                      // Поле ещё на экране до конца кадра — контроллер освобождаем после.
                      WidgetsBinding.instance.addPostFrameCallback((_) => r.text.dispose());
                    },
                    icon: Icon(Icons.close_rounded, color: t.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        if (_rows.length < maxSocialLinks || (widget.verifySupported && _rows.isNotEmpty))
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (_rows.length < maxSocialLinks)
                TextButton.icon(
                  onPressed: _add,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(_rows.isEmpty ? 'Добавить соцсеть или сайт' : 'Добавить ещё'),
                ),
              if (widget.verifySupported && _rows.isNotEmpty)
                TextButton.icon(
                  onPressed: _verifyingAll ? null : verifyAll,
                  icon: const Icon(Icons.verified_outlined),
                  label: const Text('Проверить'),
                ),
            ],
          ),
        if (_listError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(_listError!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error)),
          ),
        Text(
          'Видны всем, кто откроет ваш профиль. Для соцсети — имя или прямая ссылка на неё, '
          'для сайта — ссылка https://…. До $maxSocialLinks штук.',
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

Future<String?> _pickKind(BuildContext context, {String? current}) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final k in socialKinds)
            ListTile(
              leading: SizedBox(
                width: 32,
                child: Center(child: FaIcon(socialIcon(k), color: socialColor(sheet, k))),
              ),
              title: Text(socialTitles[k]!),
              trailing: k == current ? Icon(Icons.check_rounded, color: Theme.of(sheet).colorScheme.primary) : null,
              onTap: () => Navigator.pop(sheet, k),
            ),
        ],
      ),
    ),
  ),
);
