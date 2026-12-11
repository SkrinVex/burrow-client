import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/panel.dart';
import 'about.dart';
import 'people_screen.dart' show explainAdminError;

/// Страницы сервера и контакты администратора — правятся прямо отсюда,
/// без входа в контейнер.
class PagesAdminScreen extends ConsumerStatefulWidget {
  const PagesAdminScreen({super.key});

  @override
  ConsumerState<PagesAdminScreen> createState() => _PagesAdminScreenState();
}

class _PagesAdminScreenState extends ConsumerState<PagesAdminScreen> {
  List<ServerPage>? _pages;
  List<ServerContact>? _contacts;
  bool _contactsDirty = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    try {
      final (pages, about) = await (api.adminPages(), api.about()).wait;
      if (mounted) {
        setState(() {
          _pages = pages;
          if (!_contactsDirty) _contacts = [...about.contacts];
          _error = null;
        });
      }
    } on ParallelWaitError<(List<ServerPage>?, ServerAbout?), (AsyncError?, AsyncError?)> catch (e) {
      final err = e.errors.$1?.error ?? e.errors.$2?.error;
      if (mounted) setState(() => _error = err is ApiException ? explainAdminError(err) : 'Нет связи с сервером');
    }
  }

  void _refreshAbout() {
    final s = ref.read(sessionProvider).value;
    if (s != null) ref.invalidate(aboutProvider(s.apiBase));
  }

  Future<void> _saveContacts() async {
    final api = ref.read(apiProvider);
    if (api == null || _contacts == null) return;
    setState(() => _saving = true);
    try {
      final saved = await api.setContacts(_contacts!);
      if (!mounted) return;
      setState(() {
        _contacts = saved;
        _contactsDirty = false;
      });
      _refreshAbout();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Контакты сохранены')));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(explainAdminError(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editContact([int? index]) async {
    final c = await showDialog<ServerContact>(
      context: context,
      builder: (_) => _ContactDialog(initial: index == null ? null : _contacts![index]),
    );
    if (c == null) return;
    setState(() {
      if (index == null) {
        _contacts!.add(c);
      } else {
        _contacts![index] = c;
      }
      _contactsDirty = true;
    });
  }

  Future<void> _openPage(String? slug) async {
    final changed = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => PageEditorScreen(slug: slug)));
    if (changed == true) {
      _refreshAbout();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final contacts = _contacts;
    final pages = _pages;
    return Scaffold(
      appBar: AppBar(title: const Text('Страницы и контакты')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: readablePadding(context, top: 8),
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.colorScheme.error),
                ),
              )
            else if (contacts == null || pages == null)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              const SectionLabel('Контакты администратора'),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Text(
                  'Видны всем в настройках и на экране входа по кнопке «Помощь» — '
                  'туда смотрит тот, кто забыл пароль.',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    if (contacts.isEmpty)
                      ListTile(
                        title: Text('Контактов пока нет', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
                      ),
                    for (final (i, c) in contacts.indexed)
                      ListTile(
                        leading: Icon(contactIcon(c.kind)),
                        title: Text(c.value),
                        subtitle: Text(c.label.isNotEmpty ? c.label : contactKindTitle(c.kind)),
                        onTap: () => _editContact(i),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (i > 0)
                              IconButton(
                                tooltip: 'Выше',
                                icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                                onPressed: () => setState(() {
                                  contacts.insert(i - 1, contacts.removeAt(i));
                                  _contactsDirty = true;
                                }),
                              ),
                            IconButton(
                              tooltip: 'Убрать',
                              icon: const Icon(Icons.close_rounded, size: 20),
                              onPressed: () => setState(() {
                                contacts.removeAt(i);
                                _contactsDirty = true;
                              }),
                            ),
                          ],
                        ),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add_rounded),
                      title: const Text('Добавить контакт'),
                      enabled: contacts.length < 12,
                      onTap: () => _editContact(),
                    ),
                  ],
                ),
              ),
              if (_contactsDirty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FilledButton(
                    onPressed: _saving ? null : _saveContacts,
                    child: const Text('Сохранить контакты'),
                  ),
                ),
              const SectionLabel('Страницы'),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Text(
                  'Открываются в браузере и в приложении (Настройки → Помощь). Текст — Markdown.',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final p in pages)
                      ListTile(
                        leading: Icon(pageIcon(p.slug)),
                        title: Text(p.title),
                        subtitle: Text(
                          [
                            p.url,
                            if (p.builtin && !p.edited) 'шаблон',
                            if (p.edited) 'изменена',
                            if (!p.visible) 'скрыта',
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _openPage(p.slug),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add_rounded),
                      title: const Text('Новая страница'),
                      subtitle: const Text('Правила, вопросы и ответы…'),
                      onTap: () => _openPage(null),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ContactDialog extends StatefulWidget {
  const _ContactDialog({this.initial});

  final ServerContact? initial;

  @override
  State<_ContactDialog> createState() => _ContactDialogState();
}

class _ContactDialogState extends State<_ContactDialog> {
  late String _kind = widget.initial?.kind ?? 'telegram';
  late final _value = TextEditingController(text: widget.initial?.value);
  late final _label = TextEditingController(text: widget.initial?.label);

  static const _kinds = ['burrow', 'telegram', 'email', 'phone', 'link', 'text'];

  String get _hint => switch (_kind) {
    'burrow' => '@admin',
    'telegram' => '@username',
    'email' => 'admin@example.com',
    'phone' => '+7 900 000-00-00',
    'link' => 'https://…',
    _ => 'Например: пишите в общий чат',
  };

  @override
  void dispose() {
    _value.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? 'Новый контакт' : 'Контакт'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final k in _kinds)
                  ChoiceChip(
                    avatar: Icon(contactIcon(k), size: 18),
                    label: Text(contactKindTitle(k)),
                    selected: _kind == k,
                    onSelected: (_) => setState(() => _kind = k),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _value,
              autofocus: true,
              autocorrect: false,
              keyboardType: switch (_kind) {
                'email' => TextInputType.emailAddress,
                'phone' => TextInputType.phone,
                'link' => TextInputType.url,
                _ => TextInputType.text,
              },
              decoration: InputDecoration(labelText: contactKindTitle(_kind), hintText: _hint),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _label,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Подпись (необязательно)',
                hintText: 'Например: по вопросам аккаунта',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(
          onPressed: () {
            if (_value.text.trim().isEmpty) return;
            Navigator.pop(context, ServerContact(kind: _kind, value: _value.text.trim(), label: _label.text.trim()));
          },
          child: const Text('Готово'),
        ),
      ],
    );
  }
}

/// Редактор страницы: название, адрес (для новой), текст в Markdown, видимость.
class PageEditorScreen extends ConsumerStatefulWidget {
  const PageEditorScreen({super.key, this.slug});

  /// null — новая страница.
  final String? slug;

  @override
  ConsumerState<PageEditorScreen> createState() => _PageEditorScreenState();
}

class _PageEditorScreenState extends ConsumerState<PageEditorScreen> {
  final _title = TextEditingController();
  final _slug = TextEditingController();
  final _body = TextEditingController();
  ServerPage? _page;
  bool _visible = true;
  bool _busy = false;
  bool _changed = false;
  String? _error;

  bool get _isNew => widget.slug == null;

  @override
  void initState() {
    super.initState();
    if (!_isNew) _load();
  }

  @override
  void dispose() {
    for (final c in [_title, _slug, _body]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    try {
      final p = await api.adminPage(widget.slug!);
      if (!mounted) return;
      setState(() {
        _page = p;
        _visible = p.visible;
        _title.text = p.title;
        _body.text = p.body;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = explainAdminError(e));
    }
  }

  Future<void> _save({bool open = false}) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final slug = _isNew ? _slug.text.trim().toLowerCase() : widget.slug!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final p = await api.savePage(slug, title: _title.text.trim(), body: _body.text, visible: _visible);
      _changed = true;
      if (!mounted) return;
      if (open) await openLink(context, '${api.origin}${p.url}');
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = explainAdminError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final api = ref.read(apiProvider);
    final p = _page;
    if (api == null || p == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(p.builtin ? 'Вернуть шаблон?' : 'Удалить страницу?'),
        content: Text(
          p.builtin
              ? 'Ваш текст пропадёт, страница снова будет из встроенного шаблона с подставленными настройками сервера.'
              : 'Страница «${p.title}» исчезнет с сайта и из приложения.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(p.builtin ? 'Вернуть' : 'Удалить')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await api.deletePage(p.slug);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = explainAdminError(e));
    }
  }

  /// Обернуть выделение (или вставить заготовку) разметкой.
  void _wrap(String before, [String after = '', String placeholder = 'текст']) {
    final v = _body.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final inner = sel.textInside(v.text).isEmpty ? placeholder : sel.textInside(v.text);
    final text = v.text.replaceRange(sel.start, sel.end, '$before$inner$after');
    _body.value = TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: sel.start + before.length,
        extentOffset: sel.start + before.length + inner.length,
      ),
    );
  }

  /// Вставить в начало текущей строки (заголовок, пункт списка).
  void _line(String prefix) {
    final v = _body.value;
    final pos = v.selection.isValid ? v.selection.start : v.text.length;
    final start = pos == 0 ? 0 : v.text.lastIndexOf('\n', pos - 1) + 1;
    _body.value = TextEditingValue(
      text: v.text.replaceRange(start, start, prefix),
      selection: TextSelection.collapsed(offset: pos + prefix.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = _page;
    final loading = !_isNew && p == null && _error == null;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'Новая страница' : (p?.title ?? 'Страница')),
        actions: [
          if (p != null && (p.edited || !p.builtin))
            IconButton(
              tooltip: p.builtin ? 'Вернуть шаблон' : 'Удалить',
              icon: Icon(p.builtin ? Icons.restore_rounded : Icons.delete_outline_rounded),
              onPressed: _busy ? null : _delete,
            ),
          IconButton(
            tooltip: 'Сохранить и открыть',
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: _busy || loading ? null : () => _save(open: true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: readablePadding(context, top: 8),
              children: [
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _title,
                        maxLength: 100,
                        decoration: const InputDecoration(labelText: 'Название'),
                      ),
                      if (_isNew) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: _slug,
                          maxLength: 32,
                          autocorrect: false,
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9-]'))],
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Адрес',
                            prefixText: '/p/',
                            hintText: 'rules',
                            helperText: 'Латиница, цифры и дефис',
                          ),
                        ),
                      ],
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _visible,
                        onChanged: (v) => setState(() => _visible = v),
                        title: const Text('Показывать'),
                        subtitle: const Text('Скрытая страница не открывается и не видна в приложении'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Panel(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 2,
                        children: [
                          IconButton(
                            tooltip: 'Заголовок',
                            icon: const Icon(Icons.title_rounded),
                            onPressed: () => _line('## '),
                          ),
                          IconButton(
                            tooltip: 'Жирный',
                            icon: const Icon(Icons.format_bold_rounded),
                            onPressed: () => _wrap('**', '**'),
                          ),
                          IconButton(
                            tooltip: 'Курсив',
                            icon: const Icon(Icons.format_italic_rounded),
                            onPressed: () => _wrap('*', '*'),
                          ),
                          IconButton(
                            tooltip: 'Список',
                            icon: const Icon(Icons.format_list_bulleted_rounded),
                            onPressed: () => _line('- '),
                          ),
                          IconButton(
                            tooltip: 'Ссылка',
                            icon: const Icon(Icons.link_rounded),
                            onPressed: () => _wrap('[', '](https://)', 'текст ссылки'),
                          ),
                        ],
                      ),
                      TextField(
                        controller: _body,
                        minLines: 14,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 14, height: 1.5),
                        decoration: const InputDecoration(
                          hintText:
                              '## Заголовок\n\nТекст страницы. **Жирный**, *курсив*, [ссылка](https://…)\n\n- пункт',
                          border: InputBorder.none,
                          filled: false,
                        ),
                      ),
                    ],
                  ),
                ),
                if (p != null && p.builtin && !p.edited)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                    child: Text(
                      'Сейчас это встроенный шаблон: домен, сроки и лимиты в нём обновляются сами. '
                      'После сохранения текст станет вашим и обновляться перестанет — '
                      'вернуть шаблон можно кнопкой вверху.',
                      style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                    child: Text(_error!, style: TextStyle(color: t.colorScheme.error)),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy || (_isNew && _slug.text.trim().length < 2) ? null : _save,
                  child: Text(_changed ? 'Сохранено' : 'Сохранить'),
                ),
              ],
            ),
    );
  }
}
