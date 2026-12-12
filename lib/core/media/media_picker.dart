import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// Выбор фото и видео — системной галереей, как при выборе аватарки, а не проводником файлов.
/// На Android — Photo Picker (без разрешений на всю память), на iOS — PHPicker.
/// На компьютере галереи нет — обычный диалог выбора файлов с фильтром по фото и видео.
/// Отмена — пустой список.
Future<List<PlatformFile>> pickPhotosAndVideos({int limit = 10}) async {
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    final platform = ImagePickerPlatform.instance;
    if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
    // Без maxWidth/imageQuality: оригинал, пережимаем сами (и убираем геометку) при отправке.
    final picked = await ImagePicker().pickMultipleMedia(limit: limit > 1 ? limit : null);
    return [for (final x in picked) _PickedMedia(x)];
  }
  return FilePicker.pickFiles(type: FileType.media);
}

/// Одна картинка из галереи (аватарка). Отмена — null.
Future<PlatformFile?> pickOneImage() async {
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    final platform = ImagePickerPlatform.instance;
    if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    return x == null ? null : _PickedMedia(x);
  }
  final files = await FilePicker.pickFiles(type: FileType.image);
  return files.isEmpty ? null : files.first;
}

/// Файл из галереи в виде, который понимает остальная загрузка (как от file_picker).
final class _PickedMedia extends PlatformFile {
  _PickedMedia(this._x);

  final XFile _x;

  @override
  String get name => _x.name;

  @override
  Uri get uri => Uri.file(_x.path);

  @override
  XFile get xFile => _x;

  @override
  int? lengthSync() => null;

  @override
  Future<int?> length() => _x.length().then<int?>(
    (v) => v,
    onError: (Object e) {
      debugPrint('picked media length: $e');
      return null;
    },
  );

  @override
  Future<Uint8List> readAsBytes() => _x.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() => _x.openRead().map(Uint8List.fromList);
}
