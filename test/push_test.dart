import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/core/push/fcm.dart';
import 'package:burrow/core/push/notifications.dart';
import 'package:burrow/core/push/push_payload.dart';
import 'package:burrow/core/push/push_service.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _b(Object o) => Uint8List.fromList(utf8.encode(o is String ? o : jsonEncode(o)));

class _AvatarApi extends ApiClient {
  _AvatarApi() : super(apiBase: 'https://example.test');

  int downloads = 0;

  @override
  Future<void> download(String mediaId, String path, {void Function(int, int)? onProgress, dynamic cancel}) async {
    downloads++;
    await File(path).writeAsString(mediaId);
  }
}

void main() {
  test('Заголовок беседы и автор разделены, имя не дублируется', () {
    final group = conversationStyle(title: 'Любители нор', body: 'Mangust: спасибо', sender: 'Mangust');
    expect(group.groupConversation, isTrue);
    expect(group.conversationTitle, 'Любители нор');
    expect(group.messages!.single.person!.name, 'Mangust');
    expect(group.messages!.single.text, 'спасибо');
    final direct = conversationStyle(title: 'Алиса', body: 'Новое сообщение');
    expect(direct.messages!.single.person!.name, 'Алиса');
    expect(direct.groupConversation, isFalse);
    expect(direct.messages!.single.text, 'Новое сообщение');
  });

  test('В серии из 200 пушей один и тот же чат обновляет карточку только до появления сводки', () {
    final burst = PushBurst();
    var updates = 0;
    for (var i = 0; i < 200; i++) {
      if (burst.add('one', 'Чат', 10 * i)) updates++;
    }
    expect(updates, 3);
    expect(burst.grouped, isTrue);
    expect(burst.text, 'Чат');
    expect(burst.add('two', 'Второй', 2000), isTrue);
    expect(burst.text, 'Чат, Второй');
    expect(burst.add('three', 'Третий', 7000), isTrue);
    expect(burst.grouped, isFalse);
    expect(burst.text, 'Третий');
  });

  test('Недостающий аватар группы загружается один раз, даже если уже есть фото автора', () async {
    final root = await Directory.systemTemp.createTemp('avatar-download');
    addTearDown(() => root.delete(recursive: true));
    final api = _AvatarApi();
    final cache = MediaCache(api, 'account', root: () async => root);
    await cache.get('sender-id', avatar: true);
    for (var i = 0; i < 2; i++) {
      final avatar = await notificationAvatar(cache, 'group-id', fallback: 'sender-id');
      expect(await avatar!.readAsString(), 'group-id');
    }
    expect(await notificationAvatar(cache, '../malicious'), isNull);
    expect(api.downloads, 2);
  });

  test('Аватар берётся из кеша получателя, включая прежнюю структуру папок', () async {
    final root = await Directory.systemTemp.createTemp('avatar-cache');
    addTearDown(() => root.delete(recursive: true));
    const account = 'me:test.local';
    const id = 'media-123';
    final dir = await MediaCache.dirFor(account, root: () async => root);
    final avatars = await Directory('${dir.path}/avatars').create(recursive: true);
    final legacy = await File('${dir.path}/$id').writeAsString('legacy');
    Future<File?> cached(String owner) =>
        MediaCache(_AvatarApi(), owner, root: () async => root).cached(id, avatar: true);
    expect((await cached(account))?.path, legacy.path);
    final current = await File('${avatars.path}/$id').writeAsString('current');
    expect((await cached(account))?.path, current.path);
    expect(await cached('other:test.local'), isNull);
  });

  test('Сводка ограничивает число названий и открывает список чатов нужного аккаунта', () {
    expect(missedMessagesText(21), '21 новое сообщение');
    expect(missedMessagesText(112), '112 новых сообщений');
    expect(missedMessagesText(24), '24 новых сообщения');
    expect(missedChatsText(['А', 'Б', 'В', 'Г', 'Д']), 'А, Б, В и ещё 2');
    final action = parseNotificationResponse(payload: '{"open":"summary","account":"me"}') as OpenChatAction;
    expect(action.target.summary, isTrue);
    expect(action.target.account, 'me');
    expect(parseNotificationResponse(payload: '{"open":"summary"}'), isNull);
  });

  test('пуш сервера разбирается', () {
    final p = PushPayload.parse(
      _b({
        'type': 'message',
        'server': 'nyxora.top',
        'chat_id': 'c1',
        'message_id': 'm1',
        'mention': true,
        'avatar': 'media-123',
        'chat_avatar': 'group-id',
      }),
    )!;
    expect(p.server, 'nyxora.top');
    expect(p.chatId, 'c1');
    expect(p.messageId, 'm1');
    expect(p.mention, isTrue);
    expect(p.avatar, 'media-123');
    expect(p.chatAvatar, 'group-id');
  });

  test('пуш о жалобе принимается с пустым chat_id и report_id', () {
    const repId = '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6aaa';
    final p = PushPayload.parse(
      _b({
        'type': 'report',
        'server': 'nyxora.top',
        'chat_id': '',
        'message_id': '',
        'to': 'u1',
        'chat_title': 'Новая жалоба: Спам',
        'text': 'От Кэрол',
        'report_id': repId,
      }),
    )!;
    expect(p.report, isTrue);
    expect(p.chatId, isEmpty);
    expect(p.reportId, repId);

    final target = PushTarget.from({'server': 'nyxora.top', 'to': 'u1', 'open': 'reports', 'report_id': repId})!;
    expect(target.open, 'reports');
    expect(target.reportId, repId);
    expect(target.chatId, isEmpty);
  });

  test('чужой формат и мусор отбрасываются', () {
    expect(PushPayload.parse(_b('not json')), isNull);
    expect(PushPayload.parse(_b({'type': 'other', 'chat_id': 'c'})), isNull);
    expect(PushPayload.parse(_b({'type': 'message', 'server': 's', 'chat_id': 1, 'message_id': 'm'})), isNull);
    expect(PushPayload.parse(_b({'type': 'message', 'server': 's', 'chat_id': '', 'message_id': 'm'})), isNull);
    expect(PushPayload.parse(Uint8List.fromList([0xff, 0xfe])), isNull);
  });

  test('номер уведомления — FNV-1a, как в Android-части', () {
    // Эталонные значения FNV-1a (32 бит); PushBridge.notificationId считает так же.
    expect(Notifications.idFor(''), 0x811c9dc5 & 0x7fffffff);
    expect(Notifications.idFor('a'), 0xe40c292c & 0x7fffffff);
    expect(Notifications.idFor('foobar'), 0xbf9cf968 & 0x7fffffff);
    // Не зависит от запуска и не отрицательный.
    const chat = '0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6a8b';
    expect(Notifications.idFor(chat), Notifications.idFor(chat));
    expect(Notifications.idFor('чат'), greaterThanOrEqualTo(0));
  });

  test('из уведомления открывается только id чата', () {
    expect(Notifications.isChatId('0192f0a1-7c3e-7d12-9b1a-3f5e2c4d6a8b'), isTrue);
    for (final bad in ['../settings', 'x?y=1', '', 'abc', '0192f0a1/../new', 'чат-12345678']) {
      expect(Notifications.isChatId(bad), isFalse, reason: bad);
    }
  });
}
