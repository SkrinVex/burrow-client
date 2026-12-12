import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart' show lookupMimeType;
import 'package:path_provider/path_provider.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/media/media_picker.dart';
import '../../core/media/prepare.dart';
import 'attachments.dart' show formatSize, iconFor;

/// Один файл, который сейчас грузится (или уже загружен) перед отправкой.
class PendingUpload {
  PendingUpload(this.name, this.mime, {this.preview});

  String name;
  String mime;
  final File? preview; // локальная картинка для миниатюры
  double progress = 0;
  int size = 0;
  Attachment? done;
  String? error;
  final cancel = CancelToken();
}

/// Уведомление «Отправка файла» на Android, пока что-то грузится: со службой
/// система не останавливает свёрнутое приложение посреди загрузки.
abstract final class Transfers {
  static const _ch = MethodChannel('burrow/fcm');
  static final _active = <PendingUpload>{};
  static var _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  static var _lastPct = -2;
  static var _lastCount = 0;

  static void track(PendingUpload u) {
    final active = u.done == null && u.error == null && !u.cancel.isCancelled;
    if (active) {
      _active.add(u);
    } else {
      _active.remove(u);
    }
    _push();
  }

  static void _push() {
    if (!Platform.isAndroid) return;
    if (_active.isEmpty) {
      if (_lastCount > 0) _ch.invokeMethod<void>('transferDone').catchError((_) {});
      _lastCount = 0;
      _lastPct = -2;
      return;
    }
    var total = 0, sent = 0.0;
    for (final u in _active) {
      final s = u.size > 0 ? u.size : 1;
      total += s;
      sent += s * u.progress;
    }
    final pct = total > 0 ? (sent * 100 / total).round() : -1;
    final now = DateTime.now();
    // Не чаще раза в секунду: уведомление с каждым килобайтом только грузит систему.
    if (_active.length == _lastCount && (pct - _lastPct).abs() < 5 && now.difference(_lastAt).inMilliseconds < 1000) {
      return;
    }
    _lastAt = now;
    _lastPct = pct;
    _lastCount = _active.length;
    final text = _active.length == 1 ? 'Отправка «${_active.first.name}»' : 'Отправка файлов: ${_active.length}';
    _ch.invokeMethod<void>('transfer', {'text': text, 'progress': pct}).catchError((_) {});
  }
}

/// Загрузки, привязанные к полю ввода: выбор файлов, подготовка (фото без EXIF),
/// отправка на сервер с прогрессом, отмена.
class Uploads extends ChangeNotifier {
  Uploads(this.api, {this.maxFileMb = 0});

  final ApiClient? api;
  final int maxFileMb;
  final items = <PendingUpload>[];

  bool get isEmpty => items.isEmpty;
  bool get busy => items.any((u) => u.done == null && u.error == null);

  /// Есть файл, который не загрузился: молча отправлять без него нельзя.
  bool get hasErrors => items.any((u) => u.error != null);
  List<Attachment> get ready => [
    for (final u in items)
      if (u.done != null) u.done!,
  ];

  /// Выбрать и начать грузить. [media] — фото/видео (фото пережимаются), иначе любые файлы как есть.
  Future<void> pick({required bool media}) async {
    if (items.length >= 10) return;
    final List<PlatformFile> files;
    try {
      files = media
          ? await pickPhotosAndVideos(limit: 10 - items.length)
          : await FilePicker.pickFiles(type: FileType.any);
    } catch (e) {
      debugPrint('picker: $e');
      return;
    }
    for (final f in files.take(10 - items.length)) {
      unawaited(addFile(f, asFile: !media));
    }
  }

  ({int maxFile, int quota, int used, int voiceSeconds})? _limits;
  DateTime? _limitsAt;

  /// Лимиты сервера (на минуту запоминаем). Нет сети — null, проверит сам сервер.
  Future<({int maxFile, int quota, int used, int voiceSeconds})?> _serverLimits() async {
    if (_limits != null && DateTime.now().difference(_limitsAt!) < const Duration(minutes: 1)) return _limits;
    try {
      _limits = await api?.mediaLimits();
      _limitsAt = DateTime.now();
    } catch (_) {}
    return _limits;
  }

  /// Почему файл размера [size] не загрузить; null — можно.
  Future<String?> _tooBig(int size, {PendingUpload? self}) async {
    final lim = await _serverLimits();
    final maxFile = lim?.maxFile ?? (maxFileMb << 20);
    if (maxFile > 0 && size > maxFile) {
      return 'Файл ${formatSize(size)} — больше лимита сервера (${formatSize(maxFile)} на файл)';
    }
    if (lim != null && lim.quota > 0) {
      // Учитываем и то, что уже грузится в этом сообщении.
      var pending = 0;
      for (final u in items) {
        // Загруженные уже входят в used — второй раз не считаем.
        if (u.error == null && u.done == null && u != self) pending += u.size;
      }
      final left = lim.quota - lim.used - pending;
      if (size > left) {
        return left <= 0
            ? 'Место на сервере закончилось: занято ${formatSize(lim.used)} из ${formatSize(lim.quota)}. '
                  'Попросите администратора увеличить квоту'
            : 'Не хватает места: файл ${formatSize(size)}, а вам доступно ещё ${formatSize(left)} '
                  'из ${formatSize(lim.quota)}. Попросите администратора увеличить квоту';
      }
    }
    return null;
  }

  Future<void> addFile(PlatformFile pf, {required bool asFile}) async {
    // Размер проверяем до копирования и загрузки: гигабайты не гоняем зря,
    // а причину отказа показываем сразу.
    final declared = await pf.length().catchError((_) => null) ?? 0;
    // Фото из галереи пережимается перед отправкой (30 МБ → пара МБ) — его проверим после.
    final compressed = !asFile && (lookupMimeType(pf.name) ?? '').startsWith('image/');
    if (declared > 0 && !compressed) {
      final why = await _tooBig(declared);
      if (_disposed) return;
      if (why != null) {
        items.add(
          PendingUpload(pf.name, 'application/octet-stream')
            ..size = declared
            ..error = why,
        );
        notifyListeners();
        return;
      }
    }
    var path = pf.path;
    File? copy;
    if (path == null) {
      // Android может отдать content:// — копируем во временную папку приложения.
      final tmp = await getTemporaryDirectory();
      copy = File('${tmp.path}/pick-${DateTime.now().microsecondsSinceEpoch}-${pf.name.hashCode}');
      await pf.xFile.saveTo(copy.path);
      path = copy.path;
    }
    final mimeGuess = await detectMime(File(path));
    final u = PendingUpload(pf.name, mimeGuess, preview: !asFile && mimeGuess.startsWith('image/') ? File(path) : null);
    if (_disposed) {
      if (copy != null) unawaited(copy.delete().then((_) {}, onError: (_) {}));
      return;
    }
    items.add(u);
    // Уведомление «Отправка» сразу: подготовка видео тоже долгая, свернуть можно и в ней.
    Transfers.track(u);
    notifyListeners();
    try {
      final prepared = await prepareForUpload(File(path), asFile: asFile, tmpDir: await getTemporaryDirectory());
      final name = prepared.temporary ? _jpgName(pf.name) : pf.name;
      u
        ..name = name
        ..mime = prepared.mime;
      final size = await prepared.file.length();
      u.size = size;
      if (maxFileMb > 0 && size > maxFileMb << 20) {
        throw ApiException(413, 'file_too_large', 'Файл больше $maxFileMb МБ — лимит этого сервера');
      }
      if (compressed) {
        final why = await _tooBig(size, self: u);
        if (why != null) throw ApiException(413, 'file_too_large', why);
      }
      try {
        u.done = await _limited(() => _send(u, prepared.file, name, prepared.mime));
      } finally {
        if (prepared.temporary) unawaited(prepared.file.delete().then((_) {}, onError: (_) {}));
      }
    } on ApiException catch (e) {
      if (!u.cancel.isCancelled) {
        u.error = e.status == 0
            ? 'Связь оборвалась во время отправки. Проверьте интернет и попробуйте ещё раз'
            : e.message;
      }
    } catch (e) {
      if (!u.cancel.isCancelled) u.error = 'Не удалось подготовить файл';
      debugPrint('upload: $e');
    } finally {
      if (copy != null) unawaited(copy.delete().then((_) {}, onError: (_) {}));
      Transfers.track(u);
    }
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Одновременно грузится не больше [parallel] файлов: десять больших
  /// видео разом только делят канал и дольше ждут каждое.
  static const parallel = 3;
  int _active = 0;
  final _waiting = <Completer<void>>[];

  Future<T> _limited<T>(Future<T> Function() run) async {
    while (_active >= parallel) {
      final c = Completer<void>();
      _waiting.add(c);
      await c.future;
    }
    _active++;
    try {
      return await run();
    } finally {
      _active--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }

  /// Загрузка с повторами: обрыв связи, перегрузка или 5xx — ещё две попытки
  /// с паузой; ответ «файл слишком большой» и прочие отказы — сразу ошибка.
  Future<Attachment> _send(PendingUpload u, File file, String name, String mime) async {
    for (var attempt = 1; ; attempt++) {
      if (u.cancel.isCancelled) throw ApiException(0, 'cancelled', 'Отменено');
      try {
        return await api!.upload(
          file,
          name: name,
          mime: mime,
          cancel: u.cancel,
          onProgress: (sent, total) {
            u.progress = total > 0 ? sent / total : 0;
            Transfers.track(u);
            notifyListeners();
          },
        );
      } on ApiException catch (e) {
        final transient = e.status == 0 || e.status == 429 || e.status >= 500;
        if (!transient || attempt >= 3 || u.cancel.isCancelled) rethrow;
        u.progress = 0;
        notifyListeners();
        await Future<void>.delayed(e.retryAfter ?? Duration(seconds: 2 * attempt));
      }
    }
  }

  static String _jpgName(String n) => '${n.contains('.') ? n.substring(0, n.lastIndexOf('.')) : n}.jpg';

  void remove(PendingUpload u) {
    u.cancel.cancel();
    items.remove(u);
    Transfers.track(u);
    notifyListeners();
  }

  void clear() {
    for (final u in items) {
      if (u.done == null) u.cancel.cancel();
      Transfers.track(u);
    }
    items.clear();
    notifyListeners();
  }
}

/// Полоса загружаемых файлов над полем ввода.
class UploadStrip extends StatelessWidget {
  const UploadStrip({super.key, required this.uploads});

  final Uploads uploads;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        itemCount: uploads.items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final u = uploads.items[i];
          final tile = ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: 82,
              color: t.colorScheme.surfaceContainerHigh,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (u.preview != null)
                    Image.file(
                      u.preview!,
                      fit: BoxFit.cover,
                      cacheWidth: 200,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(iconFor(u.mime), color: t.colorScheme.primary),
                          const SizedBox(height: 4),
                          Text(
                            u.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: t.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  if (u.error != null)
                    Container(
                      color: t.colorScheme.errorContainer.withValues(alpha: 0.92),
                      padding: const EdgeInsets.all(4),
                      alignment: Alignment.center,
                      child: Text(
                        u.error!,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onErrorContainer),
                      ),
                    )
                  else if (u.done == null)
                    Container(
                      color: Colors.black38,
                      alignment: Alignment.center,
                      child: SizedBox.square(
                        dimension: 32,
                        child: CircularProgressIndicator(
                          value: u.progress > 0 ? u.progress : null,
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Tooltip(message: '${u.name}${u.done != null ? ' · ${formatSize(u.done!.size)}' : ''}', child: tile),
              Positioned(
                right: -6,
                top: -6,
                child: IconButton.filledTonal(
                  tooltip: 'Убрать',
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  style: IconButton.styleFrom(minimumSize: const Size(26, 26), padding: EdgeInsets.zero),
                  onPressed: () => uploads.remove(u),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
