import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../sync/sync_engine.dart';

/// Все аккаунты на устройстве и какой из них открыт.
class Sessions {
  const Sessions(this.all, this.activeId);

  static const empty = Sessions([], null);

  final List<AccountInfo> all;
  final String? activeId;

  AccountInfo? get active {
    for (final a in all) {
      if (a.id == activeId) return a;
    }
    return all.isEmpty ? null : all.first;
  }

  AccountInfo? byId(String id) {
    for (final a in all) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Аккаунт, которому адресован пуш: сервер и (если сервер его прислал) id получателя.
  AccountInfo? forPush(String server, String to) {
    AccountInfo? any;
    for (final a in all) {
      if (a.domain != server) continue;
      if (to.isNotEmpty && a.userId == to) return a;
      any ??= a;
    }
    return to.isEmpty ? any : null;
  }
}

/// Токены сессий — только в защищённом хранилище (Keystore / Credential Manager / libsecret).
class SessionStore {
  SessionStore([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _s;
  static const _accountsKey = 'burrow.accounts';
  static const _activeKey = 'burrow.active';
  // Так хранился единственный аккаунт до мультиаккаунта.
  static const _legacyKey = 'burrow.active_account';

  Future<Sessions> loadAll() async {
    final raw = await _s.read(key: _accountsKey);
    if (raw == null) {
      final legacy = await _s.read(key: _legacyKey);
      if (legacy == null) return Sessions.empty;
      final a = _decode(jsonDecode(legacy) as Map<String, dynamic>);
      final s = Sessions([a], a.id);
      await saveAll(s);
      await _s.delete(key: _legacyKey);
      return s;
    }
    final list = [for (final j in jsonDecode(raw) as List<dynamic>) _decode(j as Map<String, dynamic>)];
    return Sessions(list, await _s.read(key: _activeKey));
  }

  /// Открытый аккаунт.
  Future<AccountInfo?> load() async => (await loadAll()).active;

  Future<void> saveAll(Sessions s) async {
    await _s.write(key: _accountsKey, value: jsonEncode([for (final a in s.all) _encode(a)]));
    if (s.activeId == null) {
      await _s.delete(key: _activeKey);
    } else {
      await _s.write(key: _activeKey, value: s.activeId);
    }
  }

  static AccountInfo _decode(Map<String, dynamic> j) => AccountInfo(
    id: j['id'] as String,
    userId: j['user_id'] as String,
    username: j['username'] as String,
    domain: j['domain'] as String,
    apiBase: j['api'] as String,
    token: j['token'] as String,
    deviceId: j['device_id'] as String,
  );

  static Map<String, dynamic> _encode(AccountInfo a) => {
    'id': a.id,
    'user_id': a.userId,
    'username': a.username,
    'domain': a.domain,
    'api': a.apiBase,
    'token': a.token,
    'device_id': a.deviceId,
  };
}
