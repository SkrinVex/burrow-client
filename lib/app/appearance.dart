import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:synchronized/synchronized.dart';

import 'theme.dart';

typedef Options = Map<String, dynamic>;
String _hash(String text) => sha256.convert(utf8.encode(text)).toString();
String wallKey(String? chat) => chat == null ? 'wall' : 'wall-${_hash(chat)}';

class Preferences extends Notifier<Options> {
  Preferences(this.account);
  final String account;
  final _lock = Lock();
  bool _deleted = false;
  Future<Directory> directory() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/appearance/${account.isEmpty ? 'device' : _hash(account)}');
  }

  @override
  Options build() {
    unawaited(
      _lock.synchronized(() async {
        try {
          final dir = await directory();
          final file = File('${dir.path}/prefs.json');
          if (!await file.exists()) return;
          final data = jsonDecode(await file.readAsString()) as Options;
          if (ref.mounted && !_deleted) state = data;
        } catch (e) {
          debugPrint('appearance load: $e');
        }
      }),
    );
    return const {};
  }

  Future<void> get ready => _lock.synchronized(() {});
  Future<void> update(Options Function(Options) change) => updateWithFiles((opts, _) async => change(opts));
  Future<void> updateWithFiles(Future<Options> Function(Options, Directory) change) => _lock.synchronized(() async {
    if (!ref.mounted || _deleted) return;

    final dir = await directory();
    await dir.create(recursive: true);
    final data = await change(state, dir);
    final tmp = File('${dir.path}/prefs.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename('${dir.path}/prefs.json');
    if (ref.mounted) state = data;
  });

  Future<void> wipe() => _lock.synchronized(() async {
    _deleted = true;
    final dir = await directory();
    if (await dir.exists()) await dir.delete(recursive: true);
    if (ref.mounted) state = const {};
  });
}

final preferencesProvider = NotifierProvider.family<Preferences, Options, String>(Preferences.new);

extension Appearance on Options {
  Palette? get bubblePalette => Palette.values.where((p) => p.name == this['bubbles']).firstOrNull;
  Palette get palette => Palette.values.where((p) => p.name == this['palette']).firstOrNull ?? Palette.burrow;
  double get radius => this['radius'] is num ? (this['radius'] as num).clamp(6, 26).toDouble() : Radii.bubble;
  bool get tails => this['tails'] != false;
  List<String> get recent => (this['recent'] as List? ?? []).whereType<String>().take(7).toList();
  Options withReaction(String emoji) => {
    ...this,
    'recent': {emoji, ...recent}.take(7).toList(),
  };
  ThemeData buildTheme(bool dark) =>
      appearanceTheme(dark: dark, palette: palette, bubbles: bubblePalette, radius: radius, tails: tails);
}

final themesProvider = Provider((ref) {
  final prefs = ref.watch(preferencesProvider(''));
  return (light: prefs.buildTheme(false), dark: prefs.buildTheme(true));
});
