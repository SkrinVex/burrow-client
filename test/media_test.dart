import 'dart:io';

import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/core/media/prepare.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('фото пережимается: EXIF с геометкой удаляется, размер уменьшается', () async {
    final dir = await Directory.systemTemp.createTemp('burrow-media');
    addTearDown(() => dir.delete(recursive: true));
    final src = img.Image(width: 3000, height: 1000)..clear(img.ColorRgb8(200, 100, 50));
    src.exif.imageIfd['Make'] = img.IfdValueAscii('SpyCam');
    src.exif.gpsIfd['GPSLatitudeRef'] = img.IfdValueAscii('N');
    final f = File('${dir.path}/IMG_0001.jpg')..writeAsBytesSync(img.encodeJpg(src));
    expect(img.decodeJpgExif(f.readAsBytesSync())!.isEmpty, isFalse);

    final p = await prepareForUpload(f, tmpDir: dir);
    expect(p.temporary, isTrue);
    expect(p.mime, 'image/jpeg');
    expect(p.name, 'IMG_0001.jpg');
    final bytes = p.file.readAsBytesSync();
    expect(String.fromCharCodes(bytes).contains('SpyCam'), isFalse);
    final out = img.decodeJpg(bytes)!;
    expect(out.width, 2560);
    expect(out.exif.gpsIfd.isEmpty, isTrue);
  });

  test('«как файл» — без изменений', () async {
    final dir = await Directory.systemTemp.createTemp('burrow-media');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/a.jpg')..writeAsBytesSync(img.encodeJpg(img.Image(width: 10, height: 10)));
    final p = await prepareForUpload(f, asFile: true, tmpDir: dir);
    expect(p.temporary, isFalse);
    expect(p.file.path, f.path);
  });

  test('подпись в списке чатов для вложений', () {
    Attachment a(String mime, [String name = 'x']) => Attachment(id: 'i', mime: mime, size: 1, name: name);
    final media = Content(type: 'media', media: ['i']);
    expect(SyncEngine.previewOf(media, [a('image/jpeg')]), 'Фото');
    expect(SyncEngine.previewOf(media, [a('image/jpeg'), a('image/png')]), 'Фото: 2');
    expect(SyncEngine.previewOf(media, [a('video/mp4')]), 'Видео');
    expect(SyncEngine.previewOf(media, [a('application/pdf', 'отчёт.pdf')]), 'отчёт.pdf');
    expect(SyncEngine.previewOf(Content(type: 'media', text: 'смотри'), [a('image/jpeg')]), 'Фото · смотри');
  });

  test('вложения из ответа сервера; мусор отбрасывается', () {
    final list = Attachment.listFromJson([
      {'id': 'a', 'mime': 'image/png', 'size': 10, 'name': 'p\u202Egnp.exe'},
      {'mime': 'image/png'},
      'x',
    ]);
    expect(list, hasLength(1));
    expect(list.first.isImage, isTrue);
    expect(list.first.name, 'pgnp.exe');
  });

  test('папка кеша не выходит наружу по «..»', () async {
    final root = Directory.systemTemp;
    for (final id in ['..', '.', '', '../x', 'a/../../b']) {
      final d = await MediaCache.dirFor(id, root: () async => root);
      expect(d.parent.path, '${root.path}/media', reason: id);
      expect(d.path.split('/').last.startsWith('.'), isFalse, reason: id);
    }
  });

  test('в пути кеша нет символов, запрещённых в Windows', () async {
    final d = await MediaCache.dirFor('alice:burrow.nyxora.top', root: () async => Directory.systemTemp);
    final name = d.path.split('/').last;
    expect(name, isNot(matches(RegExp(r'[<>:"|?*\\]'))));
    expect(name, 'alice_burrow.nyxora.top');
  });
}
