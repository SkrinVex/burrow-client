import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';

/// Поле ввода. Набрали «@» — над полем подсказки из участников чата
/// (как в Telegram). Выбор вставляет @username — короткую форму, ведь участники
/// этого сервера; пользователи других серверов (этап 6) вставятся как @имя@домен.
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.chatId,
    required this.api,
    required this.myUserId,
    required this.myDomain,
    required this.onSend,
    required this.onTyping,
    this.mentionsEnabled = true,
  });

  final String chatId;
  final ApiClient? api;
  final String myUserId;
  final String myDomain;
  final ValueChanged<String> onSend;
  final VoidCallback onTyping;
  final bool mentionsEnabled;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  MentionQuery? _query;
  List<User> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    _text.addListener(_onChanged);
  }

  void _onChanged() {
    setState(() {}); // кнопка «отправить» активна только с текстом
    if (_text.text.isNotEmpty) widget.onTyping();
    if (!widget.mentionsEnabled || widget.api == null) return;
    final sel = _text.selection;
    final q = sel.isCollapsed ? mentionAtCursor(_text.text, sel.baseOffset) : null;
    _query = q;
    _debounce?.cancel();
    if (q == null) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 200), () async {
      try {
        final list = await widget.api!.members(widget.chatId, query: q.query);
        if (!mounted || _query != q) return;
        setState(() => _suggestions = list.where((u) => u.id != widget.myUserId).take(6).toList());
      } on ApiException {
        if (mounted) setState(() => _suggestions = const []);
      }
    });
  }

  void _pick(User u) {
    final q = _query;
    if (q == null) return;
    final insert = '${displayAddress(u.address, widget.myDomain)} ';
    final end = _text.selection.baseOffset;
    final text = _text.text.replaceRange(q.start, end, insert);
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: q.start + insert.length),
    );
    setState(() => _suggestions = const []);
    _focus.requestFocus();
  }

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    // Поле очищается в момент отправки — двойной тап не создаст второе сообщение.
    _text.clear();
    widget.onSend(t);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Material(
      color: s.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_suggestions.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final u in _suggestions)
                      ListTile(
                        dense: true,
                        leading: Avatar(title: u.title, size: 32),
                        title: Text(u.title),
                        subtitle: Text(displayAddress(u.address, widget.myDomain)),
                        onTap: () => _pick(u),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: 'Сообщение',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Отправить',
                    iconSize: 22,
                    style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: _text.text.trim().isEmpty ? null : _send,
                    icon: const Icon(Icons.arrow_upward),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
