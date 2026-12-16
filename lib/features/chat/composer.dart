import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/links/burrow_links.dart';
import '../../core/links/link_previewer.dart';
import '../../core/media/camera_bridge.dart';
import '../../core/media/clipboard_files.dart';
import '../../core/push/chat_sound.dart';
import '../../core/text/links.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import 'link_preview_card.dart';
import 'message_bubble.dart' show ReplyPreview;
import '../voice/player.dart';
import '../voice/recorder.dart';
import '../voice/voice_widgets.dart';
import 'uploads.dart';
import 'video_note_bubble.dart' show VideoNotePlayback;

/// Поле ввода — нижняя плашка, скруглена только сверху.
///
/// Подсказки над полем:
/// * «@» — участники чата; выбор вставляет короткий адрес (@bob).
/// * «@имя:» — серверы, с которыми есть федерация; сначала те, что уже звучали
///   в этом чате. Выбор дописывает домен (@bob:other.host).
/// * Ссылка в тексте — превью страницы (его собирает отправитель); × — отправить без него.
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
    this.onSendMediaWithMeta,
    this.loadDraft,
    this.saveDraft,
    this.onSendVoice,
    this.onRecording,
    this.onUploading,
    this.supportsVideoNotes = false,
    this.onSendVideoNote,
    this.onRecordingVideoNote,
  });

  final String chatId;
  final ApiClient? api;
  final String myUserId;
  final String myDomain;

  /// Отправить текст; [preview] — превью первой ссылки, если его не закрыли.
  final void Function(String text, LinkPreviewDraft? preview) onSend;
  final VoidCallback onTyping;
  final bool mentionsEnabled;
  final ReplyPreview? reply; // на что отвечаем; плашка над полем
  final VoidCallback? onCancelReply;

  /// Текст редактируемого сообщения: поле заполняется им, плашка — «Изменение».
  /// Отмена — тот же onCancelReply.
  final String? editing;

  /// Отправить загруженные файлы с подписью. null — прикреплять нельзя.
  final void Function(List<Attachment> files, String caption)? onSendMedia;

  /// Отправить загруженные файлы с подписью и извлечёнными метаданными.
  final void Function(List<Attachment> files, String caption, Map<String, MediaMeta> meta)? onSendMediaWithMeta;

  /// Черновик: недописанный текст восстанавливается при входе в чат
  /// и сохраняется, пока печатаешь, и при выходе.
  final Future<String?> Function()? loadDraft;
  final void Function(String text)? saveDraft;

  /// Загрузить и отправить голосовое; вернуть текст ошибки или null. null — записывать нельзя.
  final Future<String?> Function(VoiceRecording r)? onSendVoice;

  /// Идёт запись — собеседник видит «записывает голосовое».
  final VoidCallback? onRecording;

  /// Грузятся файлы — собеседник видит «отправляет файл».
  final VoidCallback? onUploading;

  /// Сервер поддерживает видеосообщения-кружки (`features: video_notes`).
  final bool supportsVideoNotes;

  /// Загрузить и отправить видеосообщение-кружок; вернуть текст ошибки или null.
  final Future<String?> Function(VideoNoteResult r)? onSendVideoNote;

  /// Идёт запись кружка — собеседник видит «записывает кружок».
  final VoidCallback? onRecordingVideoNote;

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

enum _AttachPick { camera, media, file }

class _ComposerState extends State<Composer> {
  final _text = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _onKey);
  late final _uploads = Uploads(widget.api)..addListener(_rebuild);
  late final _recorder = VoiceRecorder(onLimit: _sendVoice)..addListener(_onRecorder);
  bool _voiceSending = false;
  bool _vnSending = false;
  String? _voiceError;
  VoiceRecording? _voiceFailed; // не отправилось — можно повторить
  VideoNoteResult? _vnFailed;
  bool _videoNoteMode = false;
  bool _vnStarting = false;
  bool _vnCanceledDuringStart = false;
  VideoNoteSession? _vnSession;
  Timer? _vnTimer;
  DateTime? _vnStartedAt;
  int _vnElapsedMs = 0;
  OverlayEntry? _vnOverlay;
  static const _vnMaxMs = 60000;
  bool _recWasOn = false;
  Timer? _recTyping; // «записывает голосовое» собеседнику, пока идёт запись

  // Единая кнопка записи как в Telegram: тап переключает микрофон ↔ кружок, удержание пишет.
  Timer? _holdTimer;
  bool _holdPending = false;
  bool _holding = false;
  bool _vnHolding = false;
  bool _locked = false;
  bool _vnLocked = false;
  bool _tapLocked = false; // нажали на «отправить» в зафиксированной записи
  DateTime? _downAt;
  int? _heldMs; // сколько держали до отпускания
  final _drag = ValueNotifier<Offset>(Offset.zero);
  static const _cancelAt = 120.0;
  static const _lockAt = 90.0;
  Timer? _debounce;
  Object? _query; // MentionQuery или ServerQuery — то, что сейчас подсказываем
  List<_Suggestion> _suggestions = const [];
  List<String>? _servers; // список серверов чата: грузится один раз, фильтруется локально

  // Превью ссылки: для какой ссылки, готовое (null — грузится) и какие закрыли крестиком.
  String? _linkUrl;
  LinkPreviewDraft? _link;
  final _linkClosed = <String>{};
  Timer? _linkTimer;

  /// Сервер принимает превью (features: link_preview); старый ответил бы 400.
  bool _previewSupported = false;
  bool _pasting = false;

  static const maxLength = 4096;
  static const _round = UnderlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(Radii.bubble + 6)),
    borderSide: BorderSide.none,
  );

  static bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  bool get _canAttach =>
      (widget.onSendMedia != null || widget.onSendMediaWithMeta != null) &&
      widget.editing == null &&
      widget.api != null;

  static bool _isPasteKey(KeyEvent e) =>
      e.logicalKey == LogicalKeyboardKey.keyV || e.physicalKey == PhysicalKeyboardKey.keyV;

  static bool _primaryMod(HardwareKeyboard k) =>
      Platform.isMacOS ? (k.isMetaPressed && !k.isControlPressed) : (k.isControlPressed && !k.isMetaPressed);

  static bool _isPlainTextPasteShortcut(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final k = HardwareKeyboard.instance;
    return _primaryMod(k) && k.isShiftPressed && !k.isAltPressed && _isPasteKey(e);
  }

  static bool _isPasteShortcut(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final k = HardwareKeyboard.instance;
    if (_primaryMod(k) && !k.isShiftPressed && !k.isAltPressed && _isPasteKey(e)) return true;
    return !Platform.isMacOS &&
        k.isShiftPressed &&
        !k.isControlPressed &&
        !k.isAltPressed &&
        !k.isMetaPressed &&
        e.logicalKey == LogicalKeyboardKey.insert;
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(_onChanged);
    _text.addListener(_draftChanged);
    _restoreDraft();
    widget.api?.supports(ServerFeatures.linkPreview).then((ok) {
      if (!mounted || !ok) return;
      _previewSupported = true;
      _watchLink();
    });
    if (_desktop) {
      HardwareKeyboard.instance.addHandler(_typeAnywhere);
      // На ПК в открытом чате сразу можно печатать.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  /// На ПК: Enter — отправить, Shift+Enter или Ctrl+Enter — новая строка; Ctrl+V / Cmd+V — вставка.
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (_isPlainTextPasteShortcut(e)) {
      unawaited(_pastePlainText());
      return KeyEventResult.handled;
    }
    if (_isPasteShortcut(e)) {
      unawaited(_pasteFromClipboard());
      return KeyEventResult.handled;
    }
    if (!_desktop || e is KeyUpEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape && _suggestions.isNotEmpty) {
      setState(() => _suggestions = const []); // Esc сначала закрывает подсказки, потом — чат
      return KeyEventResult.handled;
    }
    if (e.logicalKey != LogicalKeyboardKey.enter && e.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final k = HardwareKeyboard.instance;
    if (k.isShiftPressed || k.isControlPressed) {
      _insert('\n');
    } else if (_suggestions.isNotEmpty) {
      _pick(_suggestions.first); // открыты подсказки @имени — Enter выбирает первую
    } else if (!k.isAltPressed && !k.isMetaPressed) {
      _send();
    }
    return KeyEventResult.handled;
  }

  void _insert(String s) {
    final v = _text.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final text = v.text.replaceRange(sel.start, sel.end, s);
    if (text.length > maxLength) return;
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: sel.start + s.length),
    );
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  Future<void> _pastePlainText() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text;
    if (!mounted || raw == null || raw.isEmpty) return;
    final v = _text.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final room = maxLength - (v.text.length - (sel.end - sel.start));
    if (room <= 0) return;
    final chunk = raw.length > room ? raw.substring(0, room) : raw;
    _text.value = TextEditingValue(
      text: v.text.replaceRange(sel.start, sel.end, chunk),
      selection: TextSelection.collapsed(offset: sel.start + chunk.length),
    );
  }

  void _cleanupTempFiles(Iterable<PastedFile> files) {
    for (final f in files) {
      if (f.temporary && f.path != null) {
        unawaited(File(f.path!).delete().then((_) {}, onError: (_) {}));
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    if (_pasting) return;
    _pasting = true;
    try {
      if (!_canAttach) {
        await _pastePlainText();
        return;
      }
      final res = await ClipboardFiles.read();
      if (!mounted) {
        if (res != null) _cleanupTempFiles(res.files);
        return;
      }
      if (res == null) {
        await _pastePlainText();
        return;
      }
      if (res.files.isEmpty && res.skippedDirs > 0) {
        _toast('Папки нельзя прикрепить — выберите файлы');
        return;
      }
      if (res.isEmpty) {
        await _pastePlainText();
        return;
      }
      final slots = Uploads.maxItems - _uploads.items.length;
      if (slots <= 0) {
        _cleanupTempFiles(res.files);
        _toast('Можно прикрепить не больше ${Uploads.maxItems} файлов');
        return;
      }
      final take = res.files.take(slots).toList();
      _cleanupTempFiles(res.files.skip(slots));
      if (res.files.length > slots) {
        _toast('Прикреплено ${take.length} из ${res.files.length} файлов (максимум ${Uploads.maxItems} в сообщении)');
      } else if (res.skippedDirs > 0) {
        _toast('Папки пропущены — прикреплены только файлы');
      }
      for (final f in take) {
        if (f.path != null) {
          unawaited(_uploads.addLocalFile(File(f.path!), name: f.name, mimeHint: f.mime, temporary: f.temporary));
        } else if (f.bytes != null) {
          unawaited(_uploads.addBytes(f.bytes!, name: f.name, mimeHint: f.mime));
        }
      }
    } finally {
      _pasting = false;
    }
  }

  Future<void> _onContentInserted(KeyboardInsertedContent content) async {
    if (!mounted || !_canAttach) return;
    if (_uploads.items.length >= Uploads.maxItems) {
      _toast('Можно прикрепить не больше ${Uploads.maxItems} файлов');
      return;
    }
    if (content.hasData) {
      final name = clipboardImageName(content.mimeType, uri: content.uri);
      unawaited(_uploads.addBytes(content.data!, name: name, mimeHint: content.mimeType));
      return;
    }
    if (content.uri.isNotEmpty) {
      final f = await ClipboardFiles.readUri(content.uri, mime: content.mimeType);
      if (!mounted) {
        if (f != null && f.temporary && f.path != null) {
          unawaited(File(f.path!).delete().then((_) {}, onError: (_) {}));
        }
        return;
      }
      if (f?.path == null) {
        _toast('Не удалось вставить изображение');
        return;
      }
      if (_uploads.items.length >= Uploads.maxItems) {
        if (f!.temporary) unawaited(File(f.path!).delete().then((_) {}, onError: (_) {}));
        _toast('Можно прикрепить не больше ${Uploads.maxItems} файлов');
        return;
      }
      unawaited(_uploads.addLocalFile(File(f!.path!), name: f.name, mimeHint: f.mime, temporary: f.temporary));
    }
  }

  /// Как в Telegram Desktop: печатаешь, где бы ни был фокус в чате, — текст идёт
  /// в поле ввода. Заодно Windows не пищит на нажатия, которые никто не принял.
  bool _typeAnywhere(KeyEvent e) {
    if (!mounted || _focus.hasFocus || e is! KeyDownEvent) return false;
    if (_recorder.recording || _holding || _vnSession != null || _vnHolding || _vnLocked || _vnSending) {
      return false;
    }
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false; // открыт диалог или другой экран
    final other = FocusManager.instance.primaryFocus?.context?.widget;
    if (other is EditableText) return false; // фокус в другом поле ввода
    if (_isPlainTextPasteShortcut(e)) {
      _focus.requestFocus();
      unawaited(_pastePlainText());
      return true;
    }
    if (_isPasteShortcut(e)) {
      _focus.requestFocus();
      unawaited(_pasteFromClipboard());
      return true;
    }
    final ch = e.character;
    if (ch == null || ch.isEmpty || ch.codeUnitAt(0) < 0x20 || ch.codeUnitAt(0) == 0x7f) return false;
    final k = HardwareKeyboard.instance;
    if (k.isControlPressed || k.isAltPressed || k.isMetaPressed) return false;
    _focus.requestFocus();
    _insert(ch);
    return true;
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    // Выбрали «Ответить» — сразу можно печатать.
    if (widget.reply != null && widget.reply != old.reply) _focus.requestFocus();
    if (widget.editing != old.editing) {
      // Правка сообщения временно занимает поле: черновик сохраняем и потом возвращаем.
      if (old.editing == null && _draftDirty) _flushDraft();
      final t = widget.editing ?? '';
      if (widget.editing == null) {
        _lastDraft = '';
        _restoreDraft();
      }
      _text.value = TextEditingValue(
        text: t,
        selection: TextSelection.collapsed(offset: t.length),
      );
      if (widget.editing != null) _focus.requestFocus();
    }
  }

  void _rebuild() {
    if (!mounted) return;
    setState(() {});
    _watchLink();
    if (_uploads.busy) widget.onUploading?.call();
  }

  void _onChanged() {
    setState(() {}); // кнопка «отправить» активна только с текстом
    _watchLink();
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

  /// Первая ссылка в тексте → через 600 мс после последнего изменения грузим превью.
  /// Не для правки и не для подписи к файлам: превью бывает только у текстовых сообщений.
  void _watchLink() {
    final allowed = widget.api != null && _previewSupported && widget.editing == null && _uploads.isEmpty;
    // Ссылку своего сервера получатели видят карточкой — превью строим для первой другой.
    final url = allowed ? firstLink(_text.text, skip: _ownServerLink) : null;
    final target = url != null && !_linkClosed.contains(url) ? url : null;
    if (target == _linkUrl) return;
    _linkTimer?.cancel();
    setState(() {
      _linkUrl = target;
      _link = null;
    });
    if (target == null) return;
    _linkTimer = Timer(const Duration(milliseconds: 600), () async {
      final p = await LinkPreviewer.instance.load(target);
      if (!mounted || _linkUrl != target) return;
      // Ничего не нашлось — плашку убираем и для этой ссылки больше не показываем.
      setState(() {
        if (p == null) {
          _linkClosed.add(target);
          _linkUrl = null;
        }
        _link = p;
      });
    });
  }

  /// Ссылку на профиль, чат или приглашение своего сервера получатели видят карточкой
  /// с кнопкой — превью страницы сайта к ней не нужно.
  bool _ownServerLink(String url) {
    final uri = Uri.tryParse(url);
    final link = uri == null ? null : parseBurrowLink(uri);
    if (link == null) return false;
    final apiHost = apiHostOf(widget.api?.origin ?? '');
    return sameServer(link.domain, widget.myDomain) || (apiHost != null && sameServer(link.domain, apiHost));
  }

  void _closeLink() {
    final u = _linkUrl;
    if (u == null) return;
    _linkTimer?.cancel();
    setState(() {
      _linkClosed.add(u);
      _linkUrl = null;
      _link = null;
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

  Timer? _draftTimer;
  bool _draftDirty = false;
  String _lastDraft = '';

  void _draftChanged() {
    if (widget.saveDraft == null || widget.editing != null || _text.text == _lastDraft) return;
    _draftDirty = true;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 600), _flushDraft);
  }

  void _restoreDraft() {
    widget.loadDraft?.call().then((d) {
      if (!mounted || d == null || d.isEmpty || _text.text.isNotEmpty || widget.editing != null) return;
      _lastDraft = d;
      _text.value = TextEditingValue(
        text: d,
        selection: TextSelection.collapsed(offset: d.length),
      );
    });
  }

  void _flushDraft() {
    _draftDirty = false;
    _lastDraft = _text.text;
    widget.saveDraft?.call(_text.text);
  }

  bool get _canSend => _uploads.isEmpty
      ? _text.text.trim().isNotEmpty
      : !_uploads.busy && !_uploads.hasErrors && _uploads.ready.isNotEmpty;

  void _send() {
    final t = _text.text.trim();
    if (!_canSend) return;
    if (!_uploads.isEmpty && (widget.onSendMediaWithMeta != null || widget.onSendMedia != null)) {
      final files = _uploads.ready;
      final meta = _uploads.readyMeta;
      _text.clear();
      _uploads.clear();
      if (widget.onSendMediaWithMeta != null) {
        widget.onSendMediaWithMeta!(files, t, meta);
      } else {
        widget.onSendMedia!(files, t);
      }
      if (_desktop) _focus.requestFocus();
      return;
    }
    final link = _link != null && _linkUrl == _link!.url && t.contains(_link!.url) ? _link : null;
    // Поле очищается в момент отправки — двойной тап не создаст второе сообщение.
    _text.clear();
    widget.onSend(t, link);
    if (_desktop) _focus.requestFocus();
  }

  void _syncRecording() {
    ChatSound.instance.setRecording(
      this,
      mounted && (_recorder.recording || _vnSession != null || _vnStarting || _voiceStarting),
    );
  }

  void _onRecorder() {
    _syncRecording();
    if (_recorder.recording != _recWasOn) {
      _recWasOn = _recorder.recording;
      _recTyping?.cancel();
      if (_recorder.recording) {
        widget.onRecording?.call();
        _recTyping = Timer.periodic(const Duration(seconds: 3), (_) => widget.onRecording?.call());
      } else {
        _locked = false;
        _holding = false;
        _drag.value = Offset.zero;
      }
      if (mounted) setState(() {});
    }
  }

  bool get _canToggleVideoNote => widget.supportsVideoNotes && widget.onSendVideoNote != null;

  void _micDown() {
    if (_recorder.recording && _locked) {
      _tapLocked = true;
      return;
    }
    if (_vnSession != null && _vnLocked) {
      _tapLocked = true;
      return;
    }
    if (_voiceFailed != null || _vnFailed != null || _voiceSending || _vnSending) return;
    _drag.value = Offset.zero;
    _downAt = DateTime.now();
    _heldMs = null;
    _holdPending = true;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 220), _onHoldCommitted);
  }

  void _onHoldCommitted() {
    if (!mounted || !_holdPending) return;
    _holdPending = false;
    _holdTimer = null;
    if (_videoNoteMode && _canToggleVideoNote) {
      if (_vnStarting || _vnSession != null) return;
      setState(() {
        _vnHolding = true;
        _vnLocked = false;
      });
      unawaited(HapticFeedback.lightImpact());
      unawaited(_startVideoNote());
      return;
    }
    setState(() {
      _holding = true;
      _locked = false;
    });
    unawaited(HapticFeedback.lightImpact());
    unawaited(
      _startVoice().then((_) {
        // Отпустили, пока включался микрофон (или спрашивали разрешение).
        if (mounted && _recorder.recording && !_holding && !_locked) _release();
      }),
    );
  }

  void _micMove(Offset d) {
    final clamped = Offset(d.dx.clamp(-double.infinity, 0.0), d.dy.clamp(-double.infinity, 0.0));
    if (_holdPending) {
      _drag.value = clamped;
      if (d.distance > 14) {
        _holdTimer?.cancel();
        _onHoldCommitted();
      }
      return;
    }
    if (_holding && !_locked) {
      _drag.value = clamped;
      if (!_recorder.recording) return;
      if (d.dx < -_cancelAt) {
        unawaited(HapticFeedback.mediumImpact());
        setState(() => _holding = false);
        _drag.value = Offset.zero;
        unawaited(_recorder.cancel());
      } else if (d.dy < -_lockAt) {
        unawaited(HapticFeedback.mediumImpact());
        setState(() {
          _holding = false;
          _locked = true;
        });
        _drag.value = Offset.zero;
      }
      return;
    }
    if (_vnHolding && !_vnLocked) {
      _drag.value = clamped;
      if (d.dx < -_cancelAt) {
        unawaited(HapticFeedback.mediumImpact());
        setState(() => _vnHolding = false);
        _drag.value = Offset.zero;
        unawaited(_cancelVideoNote());
      } else if (d.dy < -_lockAt) {
        unawaited(HapticFeedback.mediumImpact());
        setState(() {
          _vnHolding = false;
          _vnLocked = true;
        });
        _drag.value = Offset.zero;
        _vnOverlay?.markNeedsBuild();
      }
    }
  }

  void _micUp() {
    if (_tapLocked) {
      _tapLocked = false;
      if (_recorder.recording) {
        unawaited(_sendVoice());
      } else if (_vnSession != null) {
        unawaited(_stopAndSendVideoNote());
      }
      return;
    }
    if (_holdPending) {
      _holdTimer?.cancel();
      _holdTimer = null;
      _holdPending = false;
      _drag.value = Offset.zero;
      if (_canToggleVideoNote) {
        setState(() => _videoNoteMode = !_videoNoteMode);
        unawaited(HapticFeedback.selectionClick());
      } else {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Удерживайте микрофон, чтобы записать. Отпустите — отправится, вверх — без рук'),
              duration: Duration(seconds: 3),
            ),
          );
      }
      return;
    }
    if (_holding) {
      _heldMs = DateTime.now().difference(_downAt ?? DateTime.now()).inMilliseconds;
      setState(() => _holding = false);
      _drag.value = Offset.zero;
      _release();
      return;
    }
    if (_vnHolding) {
      final held = DateTime.now().difference(_downAt ?? DateTime.now()).inMilliseconds;
      final elapsedMs = _vnStartedAt == null ? _vnElapsedMs : DateTime.now().difference(_vnStartedAt!).inMilliseconds;
      setState(() => _vnHolding = false);
      _drag.value = Offset.zero;
      if (_vnSession != null && held >= 450 && elapsedMs >= 300) {
        unawaited(_stopAndSendVideoNote());
      } else {
        if (_vnStarting) _vnCanceledDuringStart = true;
        if (_vnSession != null) unawaited(_cancelVideoNote());
      }
    }
  }

  /// Палец отобрала система (звонок, жест): длинную запись не теряем — фиксируем.
  void _micPointerCancel() {
    _tapLocked = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_holdPending) {
      _holdPending = false;
      _drag.value = Offset.zero;
      return;
    }
    if (_holding) {
      _holding = false;
      _drag.value = Offset.zero;
      if (_recorder.recording && _recorder.elapsed.inMilliseconds > 1000) {
        setState(() => _locked = true);
      } else {
        setState(() {});
        unawaited(_recorder.cancel());
      }
      return;
    }
    if (_vnHolding) {
      final elapsedMs = _vnStartedAt == null ? _vnElapsedMs : DateTime.now().difference(_vnStartedAt!).inMilliseconds;
      _vnHolding = false;
      _drag.value = Offset.zero;
      if (_vnSession != null && elapsedMs > 1000) {
        setState(() => _vnLocked = true);
        _vnOverlay?.markNeedsBuild();
      } else {
        setState(() {});
        unawaited(_cancelVideoNote());
      }
    }
  }

  void _release() {
    if (!_recorder.recording) return; // ещё включается — решим, когда включится
    final held = _heldMs ?? 0;
    if (held < 350) {
      // Просто нажали: подсказываем, как записывать.
      unawaited(_recorder.cancel());
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Удерживайте микрофон, чтобы записать. Отпустите — отправится, вверх — без рук'),
            duration: Duration(seconds: 3),
          ),
        );
      return;
    }
    unawaited(_sendVoice());
  }

  bool _voiceStarting = false;

  Future<void> _startVoice() async {
    if (_voiceFailed != null || _voiceStarting) return;
    if (ChatSound.instance.recording) {
      _toast('Чтобы начать запись, завершите разговор или другую запись.');
      return;
    }
    _voiceStarting = true;
    _syncRecording();
    try {
      // Лимит длины — с сервера, но запись не ждёт ответа: без сети он придёт через
      // десяток секунд или не придёт вовсе (тогда 15 минут, как по умолчанию).
      if (!_limitAsked) {
        _limitAsked = true;
        unawaited(
          widget.api?.mediaLimits().then(
            (lim) {
              if (lim.voiceSeconds > 0) _recorder.maxSeconds = lim.voiceSeconds;
            },
            onError: (_) {
              _limitAsked = false;
            },
          ),
        );
      }
      if (VoicePlayer.instance.playing || VoicePlayer.instance.loading) {
        try {
          await VoicePlayer.instance.pause();
        } catch (_) {}
      }
      if (!mounted || (!_holding && !_locked)) return;
      final err = await _recorder.start();
      if (err != null && mounted) {
        setState(() => _holding = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      }
    } finally {
      _voiceStarting = false;
      _syncRecording();
    }
  }

  Future<void> _sendVoice() async {
    final send = widget.onSendVoice;
    final r = await _recorder.finish();
    if (r == null) return;
    await _deliverVoice(r, send);
  }

  bool _limitAsked = false;

  Future<void> _deliverVoice(VoiceRecording r, Future<String?> Function(VoiceRecording r)? send) async {
    if (send == null) {
      unawaited(r.file.delete().then((_) {}, onError: (_) {}));
      return;
    }
    if (mounted) {
      setState(() {
        _voiceSending = true;
        _voiceError = null;
        _voiceFailed = null;
      });
    }
    final err = await send(r);
    if (!mounted) {
      // Повторить уже некому — файл не храним.
      unawaited(r.file.delete().then((_) {}, onError: (_) {}));
      return;
    }
    setState(() {
      _voiceSending = false;
      _voiceError = err;
      _voiceFailed = err == null ? null : r;
    });
    if (err == null) unawaited(r.file.delete().then((_) {}, onError: (_) {}));
  }

  void _dropFailedVoice() {
    final f = _voiceFailed;
    final vf = _vnFailed;
    setState(() {
      _voiceFailed = null;
      _vnFailed = null;
      _voiceError = null;
    });
    if (f != null) unawaited(f.file.delete().then((_) {}, onError: (_) {}));
    if (vf != null) {
      unawaited(vf.videoFile.delete().then((_) {}, onError: (_) {}));
      unawaited(vf.thumbFile?.delete().then((_) {}, onError: (_) {}));
    }
  }

  void _onVnPreviewLayout(VideoNoteSession layout) {
    final cur = _vnSession;
    if (!mounted || cur == null || layout.textureId != cur.textureId) return;
    _vnSession = VideoNoteSession(
      textureId: layout.textureId,
      width: layout.width,
      height: layout.height,
      camera: layout.camera.isNotEmpty ? layout.camera : cur.camera,
      rotation: layout.rotation,
      mirrored: layout.mirrored,
    );
    _vnOverlay?.markNeedsBuild();
  }

  Future<void> _startVideoNote() async {
    if (_vnStarting || _vnSession != null || _recorder.recording || _vnFailed != null || _voiceFailed != null) {
      return;
    }
    if (ChatSound.instance.recording) {
      _toast('Чтобы начать запись, завершите разговор или другую запись.');
      return;
    }
    _vnStarting = true;
    _syncRecording();
    _vnCanceledDuringStart = false;
    CameraBridge.onPreviewLayout = _onVnPreviewLayout;
    try {
      VideoNotePlayback.instance.pauseActive();
      if (VoicePlayer.instance.playing || VoicePlayer.instance.loading) {
        try {
          await VoicePlayer.instance.pause();
        } catch (_) {}
      }
      final sess = await CameraBridge.startVideoNote(camera: 'front', maxDurationMs: _vnMaxMs);
      if (_vnCanceledDuringStart || !mounted || (!_vnHolding && !_vnLocked)) {
        if (identical(CameraBridge.onPreviewLayout, _onVnPreviewLayout)) {
          CameraBridge.onPreviewLayout = null;
        }
        unawaited(CameraBridge.cancelVideoNote());
        return;
      }
      setState(() {
        _vnSession = sess;
        _vnStartedAt = DateTime.now();
        _vnElapsedMs = 0;
      });
      widget.onRecordingVideoNote?.call();
      _showVnOverlay();
      var lastTypingMs = 0;
      _vnTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted || _vnSession == null || _vnStartedAt == null) return;
        final elapsed = DateTime.now().difference(_vnStartedAt!).inMilliseconds;
        _vnElapsedMs = elapsed;
        if (elapsed - lastTypingMs >= 3000) {
          lastTypingMs = elapsed;
          widget.onRecordingVideoNote?.call();
        }
        _vnOverlay?.markNeedsBuild();
        if (elapsed >= _vnMaxMs) {
          unawaited(_stopAndSendVideoNote());
        }
      });
    } on PlatformException catch (e) {
      if (identical(CameraBridge.onPreviewLayout, _onVnPreviewLayout)) {
        CameraBridge.onPreviewLayout = null;
      }
      if (mounted) {
        setState(() {
          _vnHolding = false;
          _vnLocked = false;
        });
        _toast(e.message ?? 'Не удалось запустить камеру');
      }
    } catch (_) {
      if (identical(CameraBridge.onPreviewLayout, _onVnPreviewLayout)) {
        CameraBridge.onPreviewLayout = null;
      }
      if (mounted) {
        setState(() {
          _vnHolding = false;
          _vnLocked = false;
        });
        _toast('Не удалось запустить камеру');
      }
    } finally {
      _vnStarting = false;
      _syncRecording();
    }
  }

  Future<void> _flipVideoNoteCamera() async {
    final cur = _vnSession;
    if (cur == null) return;
    try {
      final next = await CameraBridge.flipCamera(current: cur);
      if (next != null && mounted && _vnSession != null) {
        setState(() => _vnSession = next);
        _vnOverlay?.markNeedsBuild();
      }
    } on PlatformException catch (e) {
      if (mounted) _toast(e.message ?? 'Не удалось переключить камеру');
    } catch (_) {}
  }

  Future<void> _cancelVideoNote() async {
    final hadSession = _vnSession != null;
    if (_vnStarting) _vnCanceledDuringStart = true;
    if (identical(CameraBridge.onPreviewLayout, _onVnPreviewLayout)) {
      CameraBridge.onPreviewLayout = null;
    }
    _vnTimer?.cancel();
    _vnTimer = null;
    _removeVnOverlay();
    if (mounted) {
      setState(() {
        _vnSession = null;
        _vnStartedAt = null;
        _vnElapsedMs = 0;
        _vnHolding = false;
        _vnLocked = false;
      });
    } else {
      _vnSession = null;
      _vnStartedAt = null;
      _vnElapsedMs = 0;
      _vnHolding = false;
      _vnLocked = false;
    }
    _syncRecording();
    if (hadSession) {
      await CameraBridge.cancelVideoNote();
    }
  }

  Future<void> _stopAndSendVideoNote() async {
    if (_vnSession == null || _vnSending) return;
    if (identical(CameraBridge.onPreviewLayout, _onVnPreviewLayout)) {
      CameraBridge.onPreviewLayout = null;
    }
    _vnTimer?.cancel();
    _vnTimer = null;
    _removeVnOverlay();
    setState(() {
      _vnSending = true;
      _voiceError = null;
      _vnSession = null;
      _vnStartedAt = null;
      _vnElapsedMs = 0;
      _vnHolding = false;
      _vnLocked = false;
    });
    final send = widget.onSendVideoNote;
    try {
      final res = await CameraBridge.stopVideoNote().whenComplete(_syncRecording);
      if (res != null) {
        await _deliverVideoNote(res, send);
      } else if (mounted) {
        setState(() => _vnSending = false);
      }
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _vnSending = false);
        _toast(e.message ?? 'Не удалось записать кружок');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _vnSending = false);
        _toast('Не удалось записать кружок');
      }
    }
  }

  Future<void> _deliverVideoNote(VideoNoteResult r, Future<String?> Function(VideoNoteResult r)? send) async {
    if (send == null) {
      unawaited(r.videoFile.delete().then((_) {}, onError: (_) {}));
      unawaited(r.thumbFile?.delete().then((_) {}, onError: (_) {}));
      return;
    }
    if (mounted) {
      setState(() {
        _vnSending = true;
        _voiceError = null;
        _vnFailed = null;
      });
    }
    final err = await send(r);
    if (!mounted) {
      unawaited(r.videoFile.delete().then((_) {}, onError: (_) {}));
      unawaited(r.thumbFile?.delete().then((_) {}, onError: (_) {}));
      return;
    }
    setState(() {
      _vnSending = false;
      _voiceError = err;
      _vnFailed = err == null ? null : r;
    });
    if (err == null) {
      unawaited(r.videoFile.delete().then((_) {}, onError: (_) {}));
      unawaited(r.thumbFile?.delete().then((_) {}, onError: (_) {}));
    }
  }

  void _removeVnOverlay() {
    if (identical(CameraBridge.onPreviewLayout, _onVnPreviewLayout)) {
      CameraBridge.onPreviewLayout = null;
    }
    _vnOverlay?.remove();
    _vnOverlay = null;
  }

  void _showVnOverlay() {
    _removeVnOverlay();
    CameraBridge.onPreviewLayout = _onVnPreviewLayout;
    final entry = OverlayEntry(
      builder: (ctx) {
        final s = _vnSession;
        if (s == null) return const SizedBox.shrink();
        final progress = (_vnElapsedMs / _vnMaxMs).clamp(0.0, 1.0);
        return IgnorePointer(
          ignoring: !_vnLocked,
          child: Material(
            color: const Color(0x88000000),
            child: SafeArea(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 248,
                      height: 248,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned.fill(
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: ClipOval(
                                child: buildCameraPreviewTexture(
                                  textureId: s.textureId,
                                  width: s.width,
                                  height: s.height,
                                  rotation: s.rotation,
                                  mirrored: s.mirrored,
                                ),
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _VnRingPainter(progress: progress, color: Theme.of(ctx).colorScheme.primary),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xAA000000),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        '${formatDuration(_vnElapsedMs)} / 1:00',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_vnLocked)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            tooltip: 'Отмена',
                            iconSize: 26,
                            style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                            onPressed: () => unawaited(_cancelVideoNote()),
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                          const SizedBox(width: 16),
                          IconButton.filledTonal(
                            tooltip: 'Переключить камеру',
                            iconSize: 26,
                            style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                            onPressed: () => unawaited(_flipVideoNoteCamera()),
                            icon: const Icon(Icons.cameraswitch_rounded),
                          ),
                          const SizedBox(width: 16),
                          IconButton.filled(
                            tooltip: 'Отправить кружок',
                            iconSize: 26,
                            style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
                            onPressed: () => unawaited(_stopAndSendVideoNote()),
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                        ],
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'Влево — отмена · Вверх — закрепить',
                          style: TextStyle(color: Colors.white, fontSize: 13),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    _vnOverlay = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  @override
  void dispose() {
    ChatSound.instance.setRecording(this, false);
    _holdTimer?.cancel();
    _vnTimer?.cancel();
    if (_vnStarting) _vnCanceledDuringStart = true;
    _removeVnOverlay();
    if (_vnSession != null) {
      _vnSession = null;
      unawaited(CameraBridge.cancelVideoNote());
    }
    final vf = _voiceFailed;
    final vnf = _vnFailed;
    if (vf != null) unawaited(vf.file.delete().then((_) {}, onError: (_) {}));
    if (vnf != null) {
      unawaited(vnf.videoFile.delete().then((_) {}, onError: (_) {}));
      unawaited(vnf.thumbFile?.delete().then((_) {}, onError: (_) {}));
    }
    _recTyping?.cancel();
    _drag.dispose();
    _recorder
      ..removeListener(_onRecorder)
      ..dispose();
    if (_desktop) HardwareKeyboard.instance.removeHandler(_typeAnywhere);
    _debounce?.cancel();
    _linkTimer?.cancel();
    _draftTimer?.cancel();
    if (_draftDirty) _flushDraft();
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
    final canAttach = _canAttach;
    final canVideoNote = _canToggleVideoNote;
    // Пустое поле — вместо «отправить» единая кнопка (тап переключает голос ↔ кружок).
    final canVoice =
        widget.onSendVoice != null &&
        widget.editing == null &&
        widget.api != null &&
        _uploads.isEmpty &&
        _text.text.trim().isEmpty &&
        !_voiceSending &&
        !_vnSending &&
        _voiceFailed == null &&
        _vnFailed == null;
    if (!canVideoNote && _videoNoteMode && _vnSession == null && !_vnHolding) {
      _videoNoteMode = false;
    }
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
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: _linkUrl == null
                ? const SizedBox(width: double.infinity)
                : ComposerLinkPreview(url: _linkUrl!, preview: _link, onClose: _closeLink),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: _voiceSending || _vnSending || _voiceFailed != null || _vnFailed != null
                ? _VoiceStatus(
                    sending: _voiceSending || _vnSending,
                    videoNote: _vnSending || (_vnFailed != null && _voiceFailed == null),
                    error: _voiceError,
                    onRetry: _voiceFailed != null
                        ? () => _deliverVoice(_voiceFailed!, widget.onSendVoice)
                        : (_vnFailed != null ? () => _deliverVideoNote(_vnFailed!, widget.onSendVideoNote) : null),
                    onDrop: (_voiceFailed != null || _vnFailed != null) ? _dropFailedVoice : null,
                  )
                : const SizedBox(width: double.infinity),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(_recorder.recording || canAttach ? 4 : 12, 10, 10, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _recorder.recording
                      ? RecordingRow(
                          recorder: _recorder,
                          locked: _locked,
                          drag: _drag,
                          cancelAt: _cancelAt,
                          onCancel: _recorder.cancel,
                        )
                      : (_vnSession != null || _vnHolding || _vnLocked || _vnStarting)
                      ? SizedBox(
                          height: 52,
                          child: Row(
                            children: [
                              if (_vnLocked)
                                IconButton(
                                  tooltip: 'Удалить кружок',
                                  iconSize: 26,
                                  onPressed: () => unawaited(_cancelVideoNote()),
                                  icon: Icon(Icons.delete_outline_rounded, color: s.error),
                                ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _vnLocked ? 'Запись кружка…' : 'Запись кружка · ← отмена · ↑ закрепить',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (canAttach)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: IconButton(
                                  tooltip: 'Прикрепить',
                                  iconSize: 26,
                                  onPressed: _uploads.items.length >= Uploads.maxItems ? null : _attach,
                                  icon: const Icon(Icons.attach_file_rounded),
                                ),
                              ),
                            Expanded(
                              child: Actions(
                                actions: <Type, Action<Intent>>{
                                  PasteTextIntent: CallbackAction<PasteTextIntent>(
                                    onInvoke: (_) {
                                      unawaited(_pasteFromClipboard());
                                      return null;
                                    },
                                  ),
                                },
                                child: TextField(
                                  controller: _text,
                                  focusNode: _focus,
                                  minLines: 1,
                                  maxLines: 6,
                                  maxLength: maxLength,
                                  contentInsertionConfiguration: canAttach
                                      ? ContentInsertionConfiguration(
                                          allowedMimeTypes: kClipboardInsertMimeTypes,
                                          onContentInserted: _onContentInserted,
                                        )
                                      : null,
                                  contextMenuBuilder: (context, editableState) {
                                    if (SystemContextMenu.isSupportedByField(editableState)) {
                                      return SystemContextMenu.editableText(editableTextState: editableState);
                                    }
                                    return _ComposerContextMenu(
                                      editableTextState: editableState,
                                      canAttach: canAttach,
                                      onPaste: _pasteFromClipboard,
                                    );
                                  },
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
                            ),
                          ],
                        ),
                ),
                const SizedBox(width: 8),
                if (_vnSession != null && _vnLocked)
                  IconButton.filled(
                    tooltip: 'Отправить кружок',
                    iconSize: 24,
                    style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                    onPressed: () => unawaited(_stopAndSendVideoNote()),
                    icon: const Icon(Icons.arrow_upward_rounded),
                  )
                else if (canVoice ||
                    _recorder.recording ||
                    _holding ||
                    _vnHolding ||
                    _vnLocked ||
                    _vnStarting ||
                    _vnSession != null)
                  HoldMic(
                    recorder: _recorder,
                    holding: _holding || _vnHolding,
                    locked: (_recorder.recording && _locked) || (_vnLocked && (_vnSession != null || _vnStarting)),
                    drag: _drag,
                    lockAt: _lockAt,
                    icon: _videoNoteMode ? Icons.videocam_rounded : Icons.mic_rounded,
                    idleSemanticLabel: _videoNoteMode
                        ? 'Записать кружок: удерживайте, нажмите для переключения на голос'
                        : 'Записать голосовое: удерживайте${canVideoNote ? ', нажмите для переключения на кружок' : ''}',
                    lockedSemanticLabel: _videoNoteMode ? 'Отправить кружок' : 'Отправить голосовое',
                    showOverlay: !_videoNoteMode,
                    tooltip: canVideoNote
                        ? (_videoNoteMode
                              ? 'Нажмите для голосовых · удерживайте для кружка'
                              : 'Нажмите для кружка · удерживайте для голосового')
                        : null,
                    onDown: _micDown,
                    onMove: _micMove,
                    onUp: _micUp,
                    onCancelPointer: _micPointerCancel,
                  )
                else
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
    final pick = await showModalBottomSheet<_AttachPick>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Камера'),
              subtitle: const Text('Сделать фотографию'),
              onTap: () => Navigator.pop(context, _AttachPick.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Фото или видео'),
              subtitle: const Text('Фото уменьшаются, геометка и данные камеры удаляются'),
              onTap: () => Navigator.pop(context, _AttachPick.media),
            ),
            ListTile(
              leading: const Icon(Icons.insert_drive_file_rounded),
              title: const Text('Файл'),
              subtitle: const Text('Без изменений, как есть'),
              onTap: () => Navigator.pop(context, _AttachPick.file),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == _AttachPick.camera) {
      final photo = await CameraBridge.takePhoto(context);
      if (photo != null && mounted) {
        unawaited(
          _uploads.addLocalFile(
            photo,
            name: 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg',
            mimeHint: 'image/jpeg',
            temporary: true,
          ),
        );
      }
    } else {
      await _uploads.pick(media: pick == _AttachPick.media);
    }
    if (mounted) _focus.requestFocus();
  }

  Widget _tile(_Suggestion x) {
    final t = Theme.of(context);
    return switch (x) {
      _UserSuggestion(:final user) => ListTile(
        dense: true,
        leading: Avatar(title: user.title, seed: user.id, mediaId: user.avatarMedia, size: 36),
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

/// Голосовое или кружок отправляется / не отправилось: «Повторить» / «Удалить».
class _VoiceStatus extends StatelessWidget {
  const _VoiceStatus({required this.sending, this.videoNote = false, this.error, this.onRetry, this.onDrop});

  final bool sending;
  final bool videoNote;
  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback? onDrop;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final label = videoNote
        ? (sending ? 'Отправка кружка…' : 'Кружок не отправился: ${error ?? ''}')
        : (sending ? 'Отправка голосового…' : 'Голосовое не отправилось: ${error ?? ''}');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
      child: Row(
        children: [
          if (sending)
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          else
            Icon(Icons.error_outline_rounded, color: s.error, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: sending ? s.onSurfaceVariant : s.error, fontSize: 13),
            ),
          ),
          if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Повторить')),
          if (onDrop != null)
            IconButton(tooltip: 'Удалить', onPressed: onDrop, icon: const Icon(Icons.delete_outline_rounded)),
        ],
      ),
    );
  }
}

/// Контекстное меню поля ввода: «Вставить» появляется и тогда, когда в буфере
/// обмена только картинка или файл (без текста).
class _ComposerContextMenu extends StatefulWidget {
  const _ComposerContextMenu({required this.editableTextState, required this.canAttach, required this.onPaste});

  final EditableTextState editableTextState;
  final bool canAttach;
  final VoidCallback onPaste;

  @override
  State<_ComposerContextMenu> createState() => _ComposerContextMenuState();
}

class _ComposerContextMenuState extends State<_ComposerContextMenu> {
  bool _hasMedia = false;

  @override
  void initState() {
    super.initState();
    if (widget.canAttach) {
      unawaited(
        ClipboardFiles.hasMedia().then((v) {
          if (mounted && v && !_hasMedia) setState(() => _hasMedia = true);
        }),
      );
    }
  }

  void _paste() {
    ContextMenuController.removeAny();
    widget.onPaste();
  }

  @override
  Widget build(BuildContext context) {
    final items = List<ContextMenuButtonItem>.from(widget.editableTextState.contextMenuButtonItems);
    var hasPaste = false;
    for (var i = 0; i < items.length; i++) {
      if (items[i].type == ContextMenuButtonType.paste) {
        hasPaste = true;
        items[i] = ContextMenuButtonItem(type: ContextMenuButtonType.paste, label: items[i].label, onPressed: _paste);
      }
    }
    if (!hasPaste && widget.canAttach && _hasMedia) {
      items.add(ContextMenuButtonItem(type: ContextMenuButtonType.paste, onPressed: _paste));
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: widget.editableTextState.contextMenuAnchors,
      buttonItems: items,
    );
  }
}

class _VnRingPainter extends CustomPainter {
  const _VnRingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(2, 2, size.width - 4, size.height - 4);
    final track = Paint()
      ..color = Colors.white24
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5;
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);
    if (progress > 0) {
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * progress, false, paint);
    }
  }

  @override
  bool shouldRepaint(_VnRingPainter old) => old.progress != progress || old.color != color;
}
