import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../sync/sync_engine.dart';

/// Токен сессии — только в защищённом хранилище (Keystore / Credential Manager / libsecret).
/// Модель сразу на несколько аккаунтов: пока активен один.
class SessionStore {
  SessionStore([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _s;
  static const _key = 'burrow.active_account';

  Future<AccountInfo?> load() async {
    final raw = await _s.read(key: _key);
    if (raw == null) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    return AccountInfo(
      id: j['id'] as String,
      userId: j['user_id'] as String,
      username: j['username'] as String,
      domain: j['domain'] as String,
      apiBase: j['api'] as String,
      token: j['token'] as String,
      deviceId: j['device_id'] as String,
    );
  }

  Future<void> save(AccountInfo a) => _s.write(
    key: _key,
    value: jsonEncode({
      'id': a.id,
      'user_id': a.userId,
      'username': a.username,
      'domain': a.domain,
      'api': a.apiBase,
      'token': a.token,
      'device_id': a.deviceId,
    }),
  );

  Future<void> clear() => _s.delete(key: _key);
}
