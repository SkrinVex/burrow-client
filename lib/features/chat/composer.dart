import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import 'message_bubble.dart' show ReplyPreview;
import 'uploads.dart';

/// Поле ввода — нижняя плашка, скруглена только сверху.
///
/// Подсказки над полем:
/// * «@» — участники чата; выбор вставляет короткий адрес (@bob).
/// * «@имя:» — серверы, с которыми есть федерация; сначала те, что уже звучали
///   в этом чате. Выбор дописывает домен (@bob:other.host).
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
    this.reply,
    this.onCancelReply,
    this.editing,
    this.onSendMedia,
  });

  final String chatId;
  final ApiClient? api;
  final String myUserId;
  final String myDomain;
  final ValueChanged<String> onSend;
  final VoidCallback onTyping;
  final bool mentionsEnabled;
  final ReplyPreview? reply; // на что отвечаем; плашка над полем
  final VoidCallback? onCancelReply;

  /// Текст редактируемого сообщения: поле заполняется им, плашка — «Изменение».
  /// Отмена — тот же onCancelReply.
  final String? editing;

  /// Отправить загруженные файлы с подписью. null — прикреплять нельзя.
  final void Function(List<Attachment> files, String caption)? onSendMedia;

  @override
  State<Composer> createState() => _ComposerState();
}

sealed class _Suggestion {}

class _UserSuggestion extends _Suggestion {
  _UserSuggestion(this.user);
  final User user;
}

class _ServerSuggestion extends _Suggestion {
  _ServerSuggestion(this.domain);
  final String domain;
}

class _ComposerState extends State<Composer> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  late final _uploads = Uploads(widget.api)..addListener(_rebuild);
  Timer? _debounce;
  Object? _query; // MentionQuery или ServerQuery — то, что сейчас подсказываем
  List<_Suggestion> _suggestions = const [];
  List<String>? _servers; // список серверов чата: грузится один раз, фильтруется локально

  static const maxLength = 4096;
  static const _round = UnderlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(Radii.bubble + 6)),
    borderSide: BorderSide.none,
  );

  @override
  void initState() {
    super.initState();
    _text.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    // Выбрали «Ответить» — сразу можно печатать.
    if (widget.reply != null && widget.reply != old.reply) _focus.requestFocus();
    if (widget.editing != old.editing) {
      final t = widget.editing ?? '';
      _text.value = TextEditingValue(
        text: t,
        selection: TextSelection.collapsed(offset: t.length),
      );
      if (widget.editing != null) _focus.requestFocus();
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _onChanged() {
    setState(() {}); // кнопка «отправить» активна только с текстом
    if (_text.text.isNotEmpty) widget.onTyping();
    if (!widget.mentionsEnabled || widget.api == null) return;
    final sel = _text.selection;
    final server = sel.isCollapsed ? serverAtCursor(_text.text, sel.baseOffset) : null;
    final user = server == null && sel.isCollapsed ? mentionAtCursor(_text.text, sel.baseOffset) : null;
    _query = server ?? user;
    _debounce?.cancel();
    if (_query == null) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = const []);
      return;
    }
    final q = _query;
    _debounce = Timer(const Duration(milliseconds: 180), () async {
      final list = server != null ? await _serverSuggestions(server) : await _userSuggestions(user!);
      if (!mounted || _query != q) return;
      setState(() => _suggestions = list);
    });
  }

  Future<List<_Suggestion>> _userSuggestions(MentionQuery q) async {
    try {
      final list = await widget.api!.members(widget.chatId, query: q.query);
      return [for (final u in list.where((u) => u.id != widget.myUserId).take(6)) _UserSuggestion(u)];
    } catch (_) {
      return const [];
    }
  }

  Future<List<_Suggestion>> _serverSuggestions(ServerQuery q) async {
    try {
      _servers ??= await widget.api!.servers(widget.chatId);
    } catch (_) {
      return const [];
    }
    return [
      for (final d in _servers!.where((d) => d.startsWith(q.query) && d != q.query).take(6)) _ServerSuggestion(d),
    ];
  }

  void _pick(_Suggestion s) {
    final q = _query;
    final end = _text.selection.baseOffset;
    final (int start, String insert) = switch ((s, q)) {
      (_UserSuggestion(:final user), MentionQuery(:final start)) => (
        start,
        '${displayAddress(user.address, widget.myDomain)} ',
      ),
      (_ServerSuggestion(:final domain), ServerQuery(:final start)) => (start, '$domain '),
      _ => (-1, ''),
    };
    if (start < 0) return;
    final text = _text.text.replaceRange(start, end, insert);
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    setState(() => _suggestions = const []);
    _focus.requestFocus();
  }

  bool get _canSend => _uploads.isEmpty ? _text.text.trim().isNotEmpty : !_uploads.busy && _uploads.ready.isNotEmpty;

  void _send() {
    final t = _text.text.trim();
    if (!_canSend) return;
    if (!_uploads.isEmpty && widget.onSendMedia != null) {
      final files = _uploads.ready;
      _text.clear();
      _uploads.clear();
      widget.onSendMedia!(files, t);
      return;
    }
    // Поле очищается в момент отправки — двойной тап не создаст второе сообщение.
    _text.clear();
    widget.onSend(t);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _uploads
      ..removeListener(_rebuild)
      ..clear()
      ..dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final canSend = _canSend;
    final canAttach = widget.onSendMedia != null && widget.editing == null && widget.api != null;
    return BottomBar(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: _suggestions.isEmpty
                ? const SizedBox(width: double.infinity)
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
                      children: [for (final x in _suggestions) _tile(x)],
                    ),
                  ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: widget.editing != null
                ? _ReplyBar(
                    icon: Icons.edit_rounded,
                    reply: ReplyPreview(author: 'Изменение', text: widget.editing!),
                    onCancel: widget.onCancelReply,
                  )
                : widget.reply == null
                ? const SizedBox(width: double.infinity)
                : _ReplyBar(reply: widget.reply!, onCancel: widget.onCancelReply),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: _uploads.isEmpty ? const SizedBox(width: double.infinity) : UploadStrip(uploads: _uploads),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(canAttach ? 4 : 12, 10, 10, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (canAttach)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: IconButton(
                      tooltip: 'Прикрепить',
                      iconSize: 26,
                      onPressed: _uploads.items.length >= 10 ? null : _attach,
                      icon: const Icon(Icons.attach_file_rounded),
                    ),
                  ),
                Expanded(
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 6,
                    maxLength: maxLength,
                    buildCounter: (_, {required currentLength, required isFocused, required maxLength}) =>
                        currentLength > maxLength! - 200 ? Text('${maxLength - currentLength}') : null,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText: _uploads.isEmpty ? 'Сообщение' : 'Подпись',
                      border: _round,
                      enabledBorder: _round,
                      focusedBorder: _round,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedScale(
                  scale: canSend ? 1 : 0.88,
                  duration: const Duration(milliseconds: 160),
                  child: IconButton.filled(
                    tooltip: 'Отправить',
                    iconSize: 24,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(52, 52),
                      disabledBackgroundColor: s.surfaceContainerHigh,
                    ),
                    onPressed: canSend ? _send : null,
                    icon: Icon(widget.editing != null ? Icons.check_rounded : Icons.arrow_upward_rounded),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _attach() async {
    final media = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Фото или видео'),
              subtitle: const Text('Фото уменьшаются, геометка и данные камеры удаляются'),
              onTap: () => Navigator.pop(context, true),
            ),
            ListTile(
              leading: const Icon(Icons.insert_drive_file_rounded),
              title: const Text('Файл'),
              subtitle: const Text('Без изменений, как есть'),
              onTap: () => Navigator.pop(context, false),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (media == null) return;
    await _uploads.pick(media: media);
    _focus.requestFocus();
  }

  Widget _tile(_Suggestion x) {
    final t = Theme.of(context);
    return switch (x) {
      _UserSuggestion(:final user) => ListTile(
        dense: true,
        leading: Avatar(title: user.title, seed: user.id, size: 36),
        title: Text(user.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(displayAddress(user.address, widget.myDomain)),
        onTap: () => _pick(x),
      ),
      _ServerSuggestion(:final domain) => ListTile(
        dense: true,
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: t.colorScheme.surfaceContainerHigh,
          child: Icon(Icons.dns_rounded, size: 18, color: t.colorScheme.primary),
        ),
        title: Text(domain),
        subtitle: const Text('связанный сервер'),
        onTap: () => _pick(x),
      ),
    };
  }
}

/// Плашка «Ответ …» над полем ввода.
class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.reply, this.onCancel, this.icon = Icons.reply_rounded});

  final ReplyPreview reply;
  final IconData icon;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final accent = context.burrow.link;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 6, 0),
      child: Row(
        children: [
          Icon(icon, color: accent),
          const SizedBox(width: 12),
          Container(
            width: 3,
            height: 36,
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  reply.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: accent, fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
                Text(
                  reply.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(tooltip: 'Отменить', onPressed: onCancel, icon: const Icon(Icons.close_rounded)),
        ],
      ),
    );
  }
}
