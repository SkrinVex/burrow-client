import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Домены, для которых человек попросил больше не спрашивать «Открыть ссылку?».
/// Файл в папке данных приложения, как тема и настройки пушей.
class LinkPrefs {
  LinkPrefs._();

  static Set<String>? _trusted;

  static Future<File> _file() async => File('${(await getApplicationSupportDirectory()).path}/trusted_link_domains');

  static Future<Set<String>> _load() async {
    if (_trusted != null) return _trusted!;
    try {
      final f = await _file();
      _trusted = await f.exists() ? {for (final d in jsonDecode(await f.readAsString()) as List) d as String} : {};
    } catch (_) {
      _trusted = {};
    }
    return _trusted!;
  }

  static Future<bool> isTrusted(String domain) async => (await _load()).contains(domain.toLowerCase());

  static Future<void> trust(String domain) async {
    final s = await _load();
    if (!s.add(domain.toLowerCase())) return;
    try {
      await (await _file()).writeAsString(jsonEncode(s.toList()));
    } catch (_) {}
  }
}
