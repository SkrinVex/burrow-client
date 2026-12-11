import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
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
  const SocialLinksEditor({super.key, required this.initial});

  final List<ProfileLink> initial;

  @override
  State<SocialLinksEditor> createState() => SocialLinksEditorState();
}

class _Row {
  _Row(this.kind, String value) : text = TextEditingController(text: value);

  String kind;
  final TextEditingController text;
  String? error;
}

class SocialLinksEditorState extends State<SocialLinksEditor> {
  late final List<_Row> _rows = [for (final l in widget.initial) _Row(l.kind, l.value)];

  @override
  void dispose() {
    for (final r in _rows) {
      r.text.dispose();
    }
    super.dispose();
  }

  String? _listError;

  /// Ошибка всего списка (отказ сервера) под строками; null — убрать.
  void setError(String? text) => setState(() => _listError = text);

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
    setState(() {
      r.kind = kind;
      r.error = r.text.text.trim().isEmpty ? null : validateSocial(kind, r.text.text);
    });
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
                    // После первой ошибки проверяем на лету: видно, когда строка исправлена.
                    onChanged: (v) {
                      if (r.error != null) setState(() => r.error = validateSocial(r.kind, v));
                    },
                    decoration: InputDecoration(
                      labelText: socialTitles[r.kind],
                      hintText: socialHint(r.kind),
                      errorText: r.error,
                      errorMaxLines: 2,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: IconButton(
                    tooltip: 'Убрать',
                    onPressed: () {
                      setState(() => _rows.remove(r));
                      // Поле ещё на экране до конца кадра — контроллер освобождаем после.
                      WidgetsBinding.instance.addPostFrameCallback((_) => r.text.dispose());
                    },
                    icon: Icon(Icons.close_rounded, color: t.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        if (_rows.length < maxSocialLinks)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add_rounded),
              label: Text(_rows.isEmpty ? 'Добавить соцсеть или сайт' : 'Добавить ещё'),
            ),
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
