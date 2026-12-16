import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:burrow/core/app_version.dart';
import 'package:burrow/features/update/release_installer.dart';
import 'package:burrow/features/update/update_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const digest = 'sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
  final release = <String, dynamic>{
    'tag_name': 'v0.1.114',
    'draft': false,
    'prerelease': false,
    'assets': [
      for (final suffix in ['-armv7.apk', '.apk', '-windows-x64.zip', '-windows-x64-setup.exe'])
        {
          'name': 'Burrow-0.1.114$suffix',
          'size': 3,
          'digest': digest,
          'browser_download_url': 'https://example.org/file',
        },
    ],
  };
  test('Архитектура определяет имя установщика, адрес строится только для официального релиза', () {
    for (final pair in {
      Abi.androidArm: 'Burrow-0.1.114-armv7.apk',
      Abi.androidArm64: 'Burrow-0.1.114.apk',
      Abi.windowsX64: 'Burrow-0.1.114-windows-x64-setup.exe',
    }.entries) {
      final file = ReleaseAsset.parse(release, ReleaseTarget.forAbi(pair.key)!);
      expect(file.url.toString(), 'https://github.com/SkrinVex/burrow-client/releases/download/v0.1.114/${pair.value}');
    }
    expect(ReleaseTarget.forAbi(Abi.linuxX64), isNull);
    expect(ReleaseTarget.forAbi(Abi.androidX64), isNull);
  });

  test('Отклоняет откат версии, неполный и предварительный релиз, файл без SHA-256', () {
    const target = ReleaseTarget.androidArm64;
    final fails = throwsA(isA<UpdateFailure>());
    expect(() => ReleaseAsset.parse(release, target, current: const AppVersion(0, 1, 114)), fails);
    expect(() => ReleaseAsset.parse(release, target, minimum: const AppVersion(0, 1, 115)), fails);
    for (final overrides in [
      {'draft': true},
      {'prerelease': true},
      {'tag_name': 'v../bad'},
      {'assets': []},
      {
        'assets': [
          {'name': 'Burrow-0.1.114.apk', 'size': 3},
        ],
      },
      {
        'assets': [
          {'name': 'Burrow-0.1.114.apk', 'size': 500000000, 'digest': digest},
        ],
      },
    ]) {
      expect(() => ReleaseAsset.parse({...release, ...overrides}, target), fails);
    }
  });

  test('Проверяет целостность файла, в том числе подмену без изменения размера', () async {
    final dir = await Directory.systemTemp.createTemp('burrow_update_');
    addTearDown(() => dir.delete(recursive: true));
    final asset = ReleaseAsset.parse(release, ReleaseTarget.windowsX64);
    final file = File('${dir.path}/${asset.name}');
    await file.writeAsString('abc');
    expect(await asset.matches(file), isTrue);
    await file.writeAsString('abd');
    expect(await asset.matches(file), isFalse);
    await file.writeAsString('ab');
    expect(await asset.matches(file), isFalse);
  });

  testWidgets('Для сторонней ссылки и при запрете прямого обновления оставляет только переход', (t) async {
    for (final url in [defaultDownloadUrl, 'https://example.org/get']) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateActions(url: url, version: '0.1.114', directUpdates: url != defaultDownloadUrl),
          ),
        ),
      );
      expect(find.byIcon(Icons.download), findsNothing);
      expect(find.byIcon(Icons.open_in_new), findsOneWidget);
    }
  });
}
