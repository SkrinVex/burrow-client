import 'dart:io';

import 'package:material_ui/material_ui.dart' show debugPrint;
import 'package:unifiedpush_platform_interface/data/push_endpoint.dart';
import 'package:unifiedpush_platform_interface/data/push_message.dart';
import 'package:unifiedpush_platform_interface/unifiedpush_platform_interface.dart';

import '../api/api_client.dart';
import '../auth/session_store.dart';
import 'notifications.dart';
import 'push_payload.dart';

/// Пуши на Android через UnifiedPush: приложение-дистрибьютор (ntfy и т. п.)
/// выдаёт адрес, сервер Burrow шлёт туда зашифрованный Web Push, дистрибьютор
/// будит приложение. Расшифровывает библиотека — ключи остаются на устройстве.
///
/// Колбэки вызываются и когда приложение закрыто (Android поднимает его в фоне),
/// поэтому всё нужное — сессию, адрес сервера — берём из хранилища, а не из UI.
class PushService {
  PushService._();

  // Только Android-реализация: общий пакет тянет за собой Linux-часть с лишними
  // зависимостями. На Linux и Windows уведомления показывает само приложение.
  static UnifiedPushPlatform get _up => UnifiedPushPlatform.instance;

  static const instance = 'burrow';
  static bool _initialized = false;

  /// Есть ли дистрибьютор (иначе пуши не придут, пока приложение закрыто).
  static Future<bool> available() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _up.getDistributors(const [])).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<void> init() async {
    if (!Platform.isAndroid || _initialized) return;
    _initialized = true;
    try {
      await _up.initializeCallback(
        onNewEndpoint: (e, _) => _onEndpoint(e),
        onUnregistered: (_) => debugPrint('push: unregistered by distributor'),
        onRegistrationFailed: (r, _) => debugPrint('push: registration failed $r'),
        onMessage: (m, _) => _onMessage(m),
      );
    } catch (e) {
      debugPrint('push init: $e');
    }
  }

  /// После входа: подписаться у дистрибьютора (по умолчанию — первый найденный).
  static Future<void> enable(ApiClient api) async {
    if (!Platform.isAndroid) return;
    try {
      final vapid = await api.vapidKey();
      if (vapid.isEmpty) return; // на сервере пуши выключены
      if (!await _up.tryUseCurrentOrDefaultDistributor()) {
        final all = await _up.getDistributors(const []);
        if (all.isEmpty) return;
        await _up.saveDistributor(all.first);
      }
      await _up.register(instance, const [], null, vapid);
    } catch (e) {
      debugPrint('push enable: $e');
    }
  }

  /// При выходе: отписаться (на сервере подписка исчезает вместе с сессией).
  static Future<void> disable() async {
    if (!Platform.isAndroid) return;
    try {
      await _up.unregister(instance);
    } catch (_) {}
  }

  static Future<void> _onEndpoint(PushEndpoint e) async {
    final keys = e.pubKeySet;
    if (keys == null) return; // дистрибьютор без Web Push: шифровать нечем — не регистрируем
    final acc = await SessionStore().load();
    if (acc == null) return;
    try {
      await ApiClient(
        apiBase: acc.apiBase,
        token: acc.token,
      ).setWebPush(acc.deviceId, endpoint: e.url, p256dh: keys.pubKey, auth: keys.auth);
    } catch (err) {
      debugPrint('push register: $err');
    }
  }

  static Future<void> _onMessage(PushMessage m) async {
    if (!m.decrypted) return; // незашифрованное мог прислать кто угодно, знающий адрес
    final p = PushPayload.parse(m.content);
    if (p == null) return;
    final acc = await SessionStore().load();
    if (acc == null || acc.domain != p.server) return;
    await Notifications.init();
    await Notifications.show(
      chatId: p.chatId,
      title: 'Burrow',
      body: p.mention ? 'Вас упомянули' : 'Новое сообщение',
      mention: p.mention,
    );
  }
}
