import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:unifiedpush_platform_interface/data/push_endpoint.dart';
import 'package:unifiedpush_platform_interface/data/push_message.dart';
import 'package:unifiedpush_platform_interface/unifiedpush_platform_interface.dart';

import '../api/api_client.dart';
import '../auth/session_store.dart';
import '../media/media_cache.dart';
import '../sync/sync_engine.dart' show AccountInfo;
import 'fcm.dart';
import 'notifications.dart';
import 'push_payload.dart';
import 'push_prefs.dart';

/// Фоновый обработчик может быть выгружен сразу после возврата. Не ждём
/// таймер: с третьего сообщения заменяем отдельные оповещения одной сводкой.
class PushBurst {
  final chats = <String, String>{};
  int _last = -1;
  int count = 0;
  bool get grouped => count >= 3;

  bool add(String chat, String title, int nowMs) {
    if (_last < 0 || nowMs - _last > 4000) {
      chats.clear();
      count = 0;
    }
    _last = nowMs;
    count++;
    final changed = !chats.containsKey(chat);
    chats[chat] = title;
    // Новая карточка нужна только при изменении видимого списка чатов.
    return count <= 3 || (changed && chats.length <= 4);
  }

  String get text => '${chats.values.take(3).join(', ')}${chats.length > 3 ? ' и другие' : ''}';
}

/// Через что сейчас приходят пуши.
enum PushVia { none, fcm, unifiedPush }

/// Пуши на Android, двумя способами.
///
/// **FCM (сервисы Google).** Сервер шлёт сигнал в пуш-шлюз, шлюз — в Google,
/// Google будит приложение. Работает на любом телефоне с Google, в том числе
/// на Xiaomi и других прошивках, которые закрывают фоновые приложения: системный
/// сервис Google они не трогают. Сигнал зашифрован ключом устройства — шлюз и
/// Google видят только шифротекст.
///
/// **UnifiedPush.** Отдельное приложение-посредник (ntfy и др.) держит соединение
/// и будит Burrow. Без Google; на Xiaomi и подобных посреднику нужно разрешить
/// работу в фоне.
///
/// Колбэки вызываются и когда приложение закрыто, поэтому сессию берём из хранилища.
class PushService {
  PushService._();

  // Только Android-реализация: общий пакет тянет за собой Linux-часть с лишними
  // зависимостями. На Linux и Windows уведомления показывает само приложение.
  static UnifiedPushPlatform get _up => UnifiedPushPlatform.instance;

  /// Так называлась единственная подписка UnifiedPush до мультиаккаунта.
  static const _legacyInstance = 'burrow';

  /// У каждого аккаунта своя подписка UnifiedPush: имя — id аккаунта.
  static String _instanceOf(AccountInfo a) => a.id;

  /// Адрес пуш-шлюза FCM. Пусто — FCM в этой сборке выключен.
  static const gateway = String.fromEnvironment('BURROW_PUSH_GATEWAY', defaultValue: 'https://push.nyxora.top/notify');
  static const appId = 'com.skrinvex.burrow';

  /// Для экрана настроек.
  static final via = ValueNotifier<PushVia>(PushVia.none);

  static bool _initialized = false;

  static Future<void> init() async {
    if (!Platform.isAndroid || _initialized) return;
    _initialized = true;
    Fcm.init();
    // Google сменил токен — сообщаем серверу новый (enable сам решит, нужен ли он).
    Fcm.onToken = (_) async {
      for (final a in (await SessionStore().loadAll()).all) {
        await enable(a);
      }
    };
    try {
      await _up.initializeCallback(
        onNewEndpoint: _onEndpoint,
        onUnregistered: (_) => debugPrint('push: unregistered by distributor'),
        onRegistrationFailed: (r, _) => debugPrint('push: registration failed $r'),
        onMessage: _onMessage,
      );
    } catch (e) {
      debugPrint('push init: $e');
    }
  }

  /// Есть ли в сборке FCM и отвечают ли сервисы Google.
  static Future<bool> fcmAvailable() async => gateway.isNotEmpty && await Fcm.token() != null;

  /// Установленные посредники UnifiedPush (имена пакетов).
  static Future<List<String>> distributors() async {
    if (!Platform.isAndroid) return const [];
    try {
      return await _up.getDistributors(const []);
    } catch (_) {
      return const [];
    }
  }

  /// Человеческое имя посредника по имени пакета.
  static String distributorName(String pkg) {
    if (pkg.contains('ntfy')) return 'ntfy';
    if (pkg.contains('nextpush')) return 'NextPush';
    if (pkg.contains('sunup')) return 'Sunup';
    return pkg.split('.').last;
  }

  /// Подписать аккаунт на пуши выбранным способом. Вызывается после входа, при каждом
  /// запуске (так советуют и Google, и UnifiedPush) и после смены способа.
  static Future<void> enable(AccountInfo acc) {
    if (!Platform.isAndroid) return Future.value();
    // Строго по очереди: запуск, смена токена и смена способа в настройках могут
    // совпасть, и тогда один вызов отписал бы то, что только что подписал другой.
    final next = _queue.then((_) => _enable(acc));
    _queue = next.catchError((Object _) {});
    return next;
  }

  static Future<void> _queue = Future.value();

  /// Все аккаунты заново — после смены способа в настройках.
  static Future<void> enableAll() async {
    for (final a in (await SessionStore().loadAll()).all) {
      await enable(a);
    }
  }

  static Future<void> _enable(AccountInfo acc) async {
    final api = ApiClient(apiBase: acc.apiBase, token: acc.token);
    await _stopUnifiedPush(_legacyInstance);
    final mode = await PushPrefs.mode();
    await Fcm.setPreview(await PushPrefs.preview());
    await Fcm.syncAccount(
      accountId: acc.id,
      server: acc.domain,
      userId: acc.userId,
      apiBase: acc.apiBase,
      token: acc.token,
    );
    try {
      if (mode == PushMode.off) {
        await _stopUnifiedPush(_instanceOf(acc));
        await Fcm.dropAccount(acc.domain, acc.userId);
        await api.deletePush(acc.deviceId);
        via.value = PushVia.none;
        return;
      }
      if (mode != PushMode.unifiedPush && gateway.isNotEmpty) {
        final token = await Fcm.token();
        if (token != null) {
          final key = await Fcm.key(acc.domain, acc.userId);
          if (key != null) {
            await _stopUnifiedPush(_instanceOf(acc));
            await api.setGateway(acc.deviceId, gateway: gateway, token: token, appId: appId, pushKey: key);
            via.value = PushVia.fcm;
            return;
          }
        }
        if (mode == PushMode.fcm) {
          via.value = PushVia.none; // выбран Google, а сервисов Google нет
          return;
        }
      }
      await Fcm.dropAccount(acc.domain, acc.userId);
      via.value = await _startUnifiedPush(api, _instanceOf(acc)) ? PushVia.unifiedPush : PushVia.none;
    } catch (e) {
      debugPrint('push enable: $e');
    }
  }

  static Future<bool> _startUnifiedPush(ApiClient api, String instance) async {
    final vapid = await api.vapidKey();
    if (vapid.isEmpty) return false; // на сервере пуши выключены
    if (!await _up.tryUseCurrentOrDefaultDistributor()) {
      final all = await _up.getDistributors(const []);
      if (all.isEmpty) return false;
      await _up.saveDistributor(all.first);
    }
    await _up.register(instance, const [], null, vapid);
    return true;
  }

  static Future<void> _stopUnifiedPush(String instance) async {
    try {
      await _up.unregister(instance);
    } catch (_) {}
  }

  /// Выход из аккаунта [acc]: отписать его (на сервере подписка исчезает вместе
  /// с сессией). [rest] — оставшиеся аккаунты: их пуши не трогаем.
  static Future<void> disable(AccountInfo acc, List<AccountInfo> rest) {
    _bursts.remove(acc.id);
    if (!Platform.isAndroid) return Future.value();
    final next = _queue.then((_) async {
      await _stopUnifiedPush(_instanceOf(acc));
      if (rest.isEmpty) {
        await Fcm.forget();
        via.value = PushVia.none;
      } else {
        // Пуши ушедшего аккаунта больше не показываем, даже если сервер о выходе
        // не узнал (выходили без сети).
        await Fcm.dropAccount(acc.domain, acc.userId);
      }
    });
    _queue = next.catchError((Object _) {});
    return next;
  }

  static Future<void> _onEndpoint(PushEndpoint e, String instance) async {
    final keys = e.pubKeySet;
    if (keys == null) return; // посредник без Web Push: шифровать нечем — не регистрируем
    // Посредник может прислать адрес позже, когда уже выбран Google, — не перебиваем.
    final mode = await PushPrefs.mode();
    if (mode == PushMode.off || mode == PushMode.fcm || via.value == PushVia.fcm) return;
    final acc = (await SessionStore().loadAll()).byId(instance);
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

  static final _bursts = <String, PushBurst>{};
  static final _clock = Stopwatch()..start();

  static Future<void> _onMessage(PushMessage m, String instance) async {
    if (!m.decrypted) return; // незашифрованное мог прислать кто угодно, знающий адрес
    final p = PushPayload.parse(m.content);
    if (p == null) return;
    final acc = (await SessionStore().loadAll()).byId(instance);
    if (acc == null || acc.domain != p.server || p.to.isNotEmpty && p.to != acc.userId) return;
    await Notifications.init();
    if (p.read) {
      final burst = _bursts[acc.id];
      burst?.chats.remove(p.chatId);
      if (burst != null && burst.chats.isEmpty) _bursts.remove(acc.id);
      await Notifications.cancelChat(p.chatId, server: acc.domain, userId: acc.userId);
      return;
    }
    if (p.security) {
      await Notifications.showSecurity(
        key: Notifications.securityKey(acc.domain, acc.userId),
        body: p.text.isNotEmpty ? p.text : 'Проверьте безопасность аккаунта',
      );
      return;
    }
    if (p.report) {
      final showPreview = await PushPrefs.preview();
      await Notifications.showReport(
        reportId: p.reportId,
        account: acc.id,
        key: Notifications.reportKey(p.reportId, acc.domain, acc.userId),
        title: showPreview && p.chatTitle.isNotEmpty ? p.chatTitle : 'Новая жалоба',
        body: showPreview && p.text.isNotEmpty ? p.text : 'Откройте раздел жалоб для проверки',
      );
      return;
    }
    if (p.joinRequest) {
      // Без превью сервер не присылает ни названия, ни имени.
      await Notifications.showJoin(
        chatId: p.chatId,
        account: acc.id,
        key: Notifications.requestsKey(p.chatId, acc.domain, acc.userId),
        title: p.chatTitle.isNotEmpty ? 'Новая заявка в «${p.chatTitle}»' : 'Новая заявка на вступление',
        body: p.sender.isNotEmpty ? '${p.sender} хочет вступить' : 'Откройте, чтобы одобрить или отклонить',
        requests: true,
      );
      return;
    }
    final title = p.group && p.chatTitle.isNotEmpty ? p.chatTitle : (p.sender.isNotEmpty ? p.sender : 'Burrow');
    final burst = _bursts[acc.id] ??= PushBurst();
    if (!burst.add(p.chatId, title, _clock.elapsedMilliseconds)) return;
    if (burst.grouped) {
      if (burst.count == 3) {
        for (final id in burst.chats.keys.toList()) {
          await Notifications.cancelChat(id, server: acc.domain, userId: acc.userId);
        }
      }
      if (burst.chats.isEmpty) return;
      return Notifications.show(
        chatId: p.chatId,
        account: acc.id,
        key: Notifications.summaryKey(acc.domain, acc.userId),
        title: 'Новые сообщения',
        body: burst.text,
        summaryChats: burst.chats.keys.toSet(),
        onlyAlertOnce: true,
      );
    }
    final preview = await PushPrefs.preview() && p.text.isNotEmpty;
    if (burst.grouped) return;
    final avatar = await notificationAvatar(
      MediaCache(ApiClient(apiBase: acc.apiBase, token: acc.token), acc.id),
      p.group && p.chatAvatar.isNotEmpty ? p.chatAvatar : p.avatar,
      fallback: p.group ? p.avatar : null,
    );
    if (burst.grouped || !burst.chats.containsKey(p.chatId)) return;
    final line = preview ? p.text : (p.mention ? 'Вас упомянули' : 'Новое сообщение');
    await Notifications.show(
      chatId: p.chatId,
      account: acc.id,
      key: Notifications.keyFor(p.chatId, acc.domain, acc.userId),
      title: title,
      groupSender: p.group && preview ? p.sender : null,
      body: p.group && p.sender.isNotEmpty && preview ? '${p.sender}: $line' : line,
      mention: p.mention,
      chatSeq: p.chatSeq,
      avatar: avatar,
      canReply: p.chatType != 'channel',
    );
  }
}
