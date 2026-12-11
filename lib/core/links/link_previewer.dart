import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../media/prepare.dart';
import 'idn.dart';
import 'og_parser.dart';

/// Превью, собранное на устройстве отправителя, до отправки: картинка ещё не загружена.
class LinkPreviewDraft {
  const LinkPreviewDraft({
    required this.url,
    this.title = '',
    this.description = '',
    this.siteName = '',
    this.image,
    this.video = false,
  });

  /// Как ссылка написана в тексте.
  final String url;
  final String title;
  final String description;
  final String siteName;

  /// Уже уменьшенная JPEG-картинка (≤800 px).
  final Uint8List? image;

  /// Ролик (YouTube): в пузыре — большая картинка со значком «play».
  final bool video;

  LinkPreview toPreview({String? image}) =>
      LinkPreview(url: url, title: title, description: description, siteName: siteName, image: image);
}

/// Скачивает страницу по ссылке и собирает превью. Получатели сайт не открывают —
/// всё делает отправитель, а им приходит готовая карточка с картинкой с нашего сервера.
class LinkPreviewer {
  LinkPreviewer({Dio? dio, Future<List<InternetAddress>> Function(String host)? lookup})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: _timeout,
              receiveTimeout: _timeout,
              sendTimeout: _timeout,
              followRedirects: false,
              validateStatus: (_) => true,
              responseType: ResponseType.stream,
              headers: {
                'User-Agent': 'Mozilla/5.0 (compatible; BurrowLinkPreview/1.0)',
                'Accept-Language': 'ru,en;q=0.8',
              },
            ),
          ),
      _lookup = lookup ?? InternetAddress.lookup;

  static final instance = LinkPreviewer();

  static const _timeout = Duration(seconds: 6);
  static const maxPage = 512 << 10;
  static const maxImage = 2 << 20;
  static const maxRedirects = 3;

  final Dio _dio;
  final Future<List<InternetAddress>> Function(String host) _lookup;
  final _cache = <String, Future<LinkPreviewDraft?>>{};
  final _failedAt = <String, DateTime>{};

  /// Превью для ссылки или null (не страница, нет данных, нет сети). Результат запоминается;
  /// пустой — на минуту: вдруг просто не было сети.
  Future<LinkPreviewDraft?> load(String url) {
    final failed = _failedAt[url];
    if (failed != null && DateTime.now().difference(failed) > const Duration(minutes: 1)) {
      _failedAt.remove(url);
      _cache.remove(url);
    }
    final hit = _cache.remove(url);
    if (hit != null) return _cache[url] = hit; // в конец — недавно нужный
    if (_cache.length >= 64) {
      _failedAt.remove(_cache.keys.first);
      _cache.remove(_cache.keys.first);
    }
    final f = _build(url).timeout(const Duration(seconds: 20), onTimeout: () => null).catchError((Object _) => null);
    _cache[url] = f;
    unawaited(f.then((r) => r == null ? _failedAt[url] = DateTime.now() : null));
    return f;
  }

  Future<LinkPreviewDraft?> _build(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) return null;
    final yt = youtubeId(uri);
    if (yt != null) return _youtube(url, uri, yt);
    final page = await _fetch(uri, maxBytes: maxPage, accept: (t) => t == 'text/html' || t == 'application/xhtml+xml');
    if (page == null) return null;
    final meta = parsePageMeta(decodeHtml(page.bytes, contentType: page.contentType), page.uri);
    if (meta.isEmpty) return null;
    final image = meta.image == null ? null : await _image(meta.image!);
    if (meta.title.isEmpty && meta.description.isEmpty && image == null) return null;
    return LinkPreviewDraft(
      url: url,
      title: meta.title,
      description: meta.description,
      siteName: meta.siteName.isNotEmpty ? meta.siteName : _siteOf(page.uri),
      image: image,
    );
  }

  Future<LinkPreviewDraft?> _youtube(String url, Uri uri, String id) async {
    final api = Uri.https('www.youtube.com', '/oembed', {'url': uri.toString(), 'format': 'json'});
    String title = '', author = '';
    final r = await _fetch(api, maxBytes: 64 << 10, accept: (t) => t.contains('json'));
    if (r != null) {
      try {
        final j = jsonDecode(utf8.decode(r.bytes, allowMalformed: true)) as Map<String, dynamic>;
        title = tidy(j['title'] as String? ?? '', maxTitle);
        author = tidy(j['author_name'] as String? ?? '', maxDescription);
      } catch (_) {}
    }
    final image = await _image(Uri.https('i.ytimg.com', '/vi/$id/hqdefault.jpg'));
    if (title.isEmpty && image == null) return null;
    return LinkPreviewDraft(
      url: url,
      title: title,
      description: author,
      siteName: 'YouTube',
      image: image,
      video: true,
    );
  }

  Future<Uint8List?> _image(Uri u) async {
    try {
      final r = await _fetch(u, maxBytes: maxImage, accept: (t) => t.startsWith('image/'), truncate: false);
      if (r == null) return null;
      return await shrinkImage(r.bytes);
    } catch (_) {
      return null;
    }
  }

  static String _siteOf(Uri u) => displayHost(u.host).replaceFirst(RegExp(r'^www\.'), '');

  /// Адрес можно открывать: не локальный и не резолвится во внутреннюю сеть.
  Future<bool> _allowed(Uri u) async {
    if (!const {'http', 'https'}.contains(u.scheme) || isPrivateHost(u.host)) return false;
    if (InternetAddress.tryParse(u.host) != null) return true;
    try {
      final ips = await _lookup(u.host).timeout(_timeout);
      return ips.isNotEmpty && !ips.any(isPrivateAddress);
    } catch (_) {
      return false;
    }
  }

  /// GET с ручными редиректами (каждый адрес проверяется заново) и лимитом размера.
  /// [truncate] — больше [maxBytes] обрезать (страница: заголовки всё равно в начале),
  /// иначе считать ошибкой (картинка).
  Future<_Fetched?> _fetch(
    Uri start, {
    required int maxBytes,
    required bool Function(String mime) accept,
    bool truncate = true,
  }) async {
    var u = start;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (!await _allowed(u)) return null;
      final cancel = CancelToken();
      final Response<ResponseBody> r;
      try {
        r = await _dio.getUri<ResponseBody>(u, cancelToken: cancel);
      } catch (_) {
        return null;
      }
      final body = r.data;
      final status = r.statusCode ?? 0;
      if (status >= 300 && status < 400) {
        cancel.cancel();
        final loc = r.headers.value(HttpHeaders.locationHeader);
        if (loc == null) return null;
        final next = Uri.tryParse(loc.trim());
        if (next == null) return null;
        u = u.resolveUri(next);
        continue;
      }
      final type = r.headers.value(HttpHeaders.contentTypeHeader) ?? '';
      final mime = type.split(';').first.trim().toLowerCase();
      if (status != 200 || body == null || !accept(mime)) {
        cancel.cancel();
        return null;
      }
      final len = int.tryParse(r.headers.value(HttpHeaders.contentLengthHeader) ?? '');
      if (!truncate && len != null && len > maxBytes) {
        cancel.cancel();
        return null;
      }
      final buf = BytesBuilder(copy: false);
      var over = false;
      try {
        await for (final chunk in body.stream.timeout(_timeout)) {
          final room = maxBytes - buf.length;
          if (chunk.length > room) {
            buf.add(chunk.sublist(0, room));
            over = true;
            break; // выход из await for отменяет подписку — остаток не качаем
          }
          buf.add(chunk);
        }
      } catch (_) {
        cancel.cancel();
        return null;
      }
      cancel.cancel();
      if (over && !truncate) return null;
      return _Fetched(u, type, buf.takeBytes());
    }
    return null;
  }
}

class _Fetched {
  _Fetched(this.uri, this.contentType, this.bytes);

  final Uri uri;
  final String contentType;
  final Uint8List bytes;
}

/// Загрузить картинку превью на свой сервер и получить готовое превью для сообщения.
/// Картинка не загрузилась (нет сети, сервер отказал) — превью уходит без неё.
Future<LinkPreview> uploadPreview(LinkPreviewDraft d, ApiClient? api, {Directory? tmpDir}) async {
  final bytes = d.image;
  if (bytes == null || api == null) return d.toPreview();
  File? tmp;
  try {
    final dir = tmpDir ?? Directory.systemTemp;
    tmp = File('${dir.path}/burrow-preview-${DateTime.now().microsecondsSinceEpoch}.jpg');
    await tmp.writeAsBytes(bytes, flush: true);
    final a = await api.upload(tmp, name: 'preview.jpg', mime: 'image/jpeg').timeout(const Duration(seconds: 20));
    return d.toPreview(image: a.id);
  } catch (_) {
    return d.toPreview();
  } finally {
    if (tmp != null) unawaited(tmp.delete().then((_) {}, onError: (_) {}));
  }
}
