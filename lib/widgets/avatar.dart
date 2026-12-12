import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';

/// Круглая аватарка: картинка, если есть [mediaId], иначе первая буква.
/// Цвет буквы — из тёплой палитры, стабильный для [seed].
class Avatar extends ConsumerStatefulWidget {
  const Avatar({
    super.key,
    required this.title,
    this.size = 48,
    this.icon,
    this.seed,
    this.mediaId,
    this.online = false,
    this.account,
  });

  /// Чей сервер хранит картинку; по умолчанию — открытый аккаунт.
  final String? account;

  final String title;
  final double size;
  final IconData? icon;

  /// От чего зависит цвет (id пользователя или чата); по умолчанию — от имени.
  final String? seed;

  /// Картинка аватарки на сервере.
  final String? mediaId;

  /// Зелёная точка «в сети».
  final bool online;

  static const _palette = [
    (Color(0xFFFF8A3D), Color(0xFF1F1006)), // оранжевый «Норы»
    (Color(0xFFE0614A), Color(0xFF240A05)), // терракота
    (Color(0xFFF2B33D), Color(0xFF241804)), // янтарь
    (Color(0xFFD9708F), Color(0xFF250A12)), // брусника
    (Color(0xFF9DBA5A), Color(0xFF141C06)), // мох
    (Color(0xFF6FAFB8), Color(0xFF061A1D)), // речная вода
  ];

  @override
  ConsumerState<Avatar> createState() => _AvatarState();
}

/// Когда аватарку последний раз не удалось скачать.
final _failedAt = <String, DateTime>{};

class _AvatarState extends ConsumerState<Avatar> {
  File? _file;
  String? _loading;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(Avatar old) {
    super.didUpdateWidget(old);
    if (old.mediaId != widget.mediaId || old.account != widget.account) {
      // Загрузка прошлой картинки ещё может идти — её результат отбросит проверка ниже,
      // а метку сбрасываем, иначе возврат к той же картинке её больше не загрузит.
      _file = null;
      _loading = null;
      _load();
    }
  }

  Future<void> _load() async {
    final id = widget.mediaId;
    final acc = widget.account;
    final cache = acc == null ? ref.read(mediaCacheProvider) : ref.read(mediaCacheForProvider(acc));
    if (id == null || cache == null || _loading == id) return;
    _loading = id;
    bool current() => mounted && widget.mediaId == id && widget.account == acc;
    final f = await cache.cached(id, avatar: true);
    if (f != null) {
      if (current()) setState(() => _file = f);
      return;
    }
    // Без сети не стучимся за той же картинкой из каждого списка заново.
    final failed = _failedAt[id];
    if (failed != null && DateTime.now().difference(failed) < const Duration(seconds: 30)) {
      if (_loading == id) _loading = null;
      return;
    }
    try {
      final f = await cache.get(id, avatar: true);
      _failedAt.remove(id);
      if (current()) setState(() => _file = f);
    } catch (_) {
      // Нет сети — остаётся буква; попробуем снова позже.
      _failedAt[id] = DateTime.now();
      if (_loading == id) _loading = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final letter = w.title.trim().isEmpty ? '?' : w.title.trim().characters.first.toUpperCase();
    final key = w.seed ?? w.title;
    var h = 0;
    for (final c in key.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    final (bg, fg) = w.icon != null ? Avatar._palette.first : Avatar._palette[h % Avatar._palette.length];
    final px = (w.size * MediaQuery.devicePixelRatioOf(context)).round();
    Widget circle = Container(
      width: w.size,
      height: w.size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      clipBehavior: Clip.antiAlias,
      child: _file != null && w.icon == null
          ? Image.file(
              _file!,
              width: w.size,
              height: w.size,
              fit: BoxFit.cover,
              cacheWidth: px,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => _letter(letter, fg),
            )
          : w.icon != null
          ? Icon(w.icon, color: fg, size: w.size * 0.5)
          : _letter(letter, fg),
    );
    if (w.online) {
      final dot = w.size * 0.28;
      circle = Stack(
        clipBehavior: Clip.none,
        children: [
          circle,
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                color: const Color(0xFF4CC26A),
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).colorScheme.surface, width: dot * 0.18),
              ),
            ),
          ),
        ],
      );
    }
    return circle;
  }

  Widget _letter(String letter, Color fg) => Text(
    letter,
    style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: widget.size * 0.42),
  );
}
