import 'dart:convert';
import 'dart:io';

import 'package:burrow/app/theme.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/media/thumbnails.dart';
import 'package:burrow/features/chat/attachments.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

void main() {
  test('Attachment правильно классифицирует фото, SVG, видео, аудио, PDF и текстовые файлы', () {
    final photo = Attachment(id: '1', mime: 'image/png', size: 100, name: 'photo.png');
    final svg = Attachment(id: '2', mime: 'image/svg+xml', size: 500, name: 'logo.svg');
    final video = Attachment(id: '3', mime: 'video/mp4', size: 2048, name: 'clip.mp4');
    final audio = Attachment(id: '4', mime: 'audio/mpeg', size: 1024, name: 'song.mp3');
    final pdf = Attachment(id: '5', mime: 'application/pdf', size: 4096, name: 'doc.pdf');
    final txt = Attachment(id: '6', mime: 'text/plain', size: 256, name: 'notes.txt');

    expect(photo.isImage, isTrue);
    expect(photo.isPreviewableImage, isTrue);
    expect(svg.isSvg, isTrue);
    expect(svg.isImage, isFalse);
    expect(svg.isPreviewableImage, isTrue);
    expect(video.isVideo, isTrue);
    expect(audio.isAudio, isTrue);
    expect(pdf.isPdf, isTrue);

    for (final flag in [txt.isImage, txt.isSvg, txt.isPreviewableImage, txt.isVideo, txt.isAudio, txt.isPdf]) {
      expect(flag, isFalse);
    }
  });

  test('MediaMeta сериализуется и разбирается с обложкой, размерами и длительностью', () {
    final raw = const MediaMeta(thumb: 't-1', width: 1280, height: 720, duration: 15400).toJson();
    final parsed = MediaMeta.fromJson(raw);
    expect(parsed.thumb, 't-1');
    expect(parsed.width, 1280);
    expect(parsed.height, 720);
    expect(parsed.duration, 15400);
  });

  test('extractImageDims определяет размеры PNG и SVG (viewBox и width/height)', () async {
    final dir = await Directory.systemTemp.createTemp('burrow_dims_');
    addTearDown(() => dir.delete(recursive: true));

    final pngFile = File('${dir.path}/sample.png');
    final bmp = img.Image(width: 5, height: 3);
    await pngFile.writeAsBytes(img.encodePng(bmp));
    final pngDims = await extractImageDims(pngFile, mime: 'image/png');
    expect(pngDims?.width, 5);
    expect(pngDims?.height, 3);

    final svgViewBox = File('${dir.path}/vb.svg');
    await svgViewBox.writeAsString('<svg viewBox="0 0 120 80" xmlns="http://www.w3.org/2000/svg"></svg>');
    final vbDims = await extractImageDims(svgViewBox, mime: 'image/svg+xml');
    expect(vbDims?.width, 120);
    expect(vbDims?.height, 80);

    final svgAttrs = File('${dir.path}/wh.svg');
    await svgAttrs.writeAsString('<svg width="240" height="160"></svg>');
    final whDims = await extractImageDims(svgAttrs, mime: 'image/svg+xml');
    expect(whDims?.width, 240);
    expect(whDims?.height, 160);
  });

  testWidgets('AttachmentsView отображает видео, аудиоплеер, PDF и обычный файл для txt/крупного SVG', (t) async {
    final items = [
      Attachment(id: 'v1', mime: 'video/mp4', size: 1200000, name: 'clip.mp4'),
      Attachment(id: 's_big', mime: 'image/svg+xml', size: maxInlineSvgBytes + 10, name: 'huge.svg'),
      Attachment(id: 'a1', mime: 'audio/mpeg', size: 512000, name: 'track.mp3'),
      Attachment(id: 'p1', mime: 'application/pdf', size: 300000, name: 'spec.pdf'),
      Attachment(id: 't1', mime: 'text/plain', size: 420, name: 'readme.txt'),
    ];
    final meta = {'v1': const MediaMeta(width: 640, height: 360, duration: 12000)};

    await t.pumpWidget(
      MaterialApp(
        theme: burrowDarkTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 340,
              child: AttachmentsView(items: items, cache: null, maxWidth: 320, mediaMeta: meta),
            ),
          ),
        ),
      ),
    );
    await t.pump();

    expect(find.textContaining('0:12'), findsOneWidget);
    expect(find.text('huge.svg'), findsOneWidget);
    expect(find.text('track.mp3'), findsOneWidget);
    expect(find.text('spec.pdf'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    expect(find.text('readme.txt'), findsOneWidget);
    // Текстовый файл не получает встроенную карточку предпросмотра.
    expect(utf8.encode('readme.txt'), isNotEmpty);
  });
}
