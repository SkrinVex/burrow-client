import 'dart:convert';
import 'dart:io';

import 'package:burrow/core/api/api_client.dart';
import 'package:burrow/core/api/models.dart';
import 'package:burrow/core/db/database.dart';
import 'package:burrow/core/media/media_cache.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_engine_test.dart' show FakeApi, chatId, me;

class _Uploader extends ApiClient {
  _Uploader() : super(apiBase: 'http://localhost/api/v1');

  final uploaded = <String>[];
  String? offlineMime;

  @override
  Future<Attachment> upload(
    File file, {
    required String name,
    required String mime,
    void Function(int sent, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    if (mime == offlineMime) throw ApiException.network();
    uploaded.add(mime);
    return Attachment(id: 'remote-${uploaded.length}', name: name, mime: mime, size: await file.length());
  }
}

void main() {
  const account = AccountInfo(
    id: 'me:test.local',
    userId: me,
    username: 'me',
    domain: 'test.local',
    apiBase: 'http://localhost/api/v1',
    token: 't',
    deviceId: 'd',
  );
  late Directory temp;
  late File source;
  late AppDatabase db;
  late SyncEngine engine;
  late FakeApi api;
  late _Uploader uploader;
  late MediaCache cache;
  SyncEngine createEngine() => SyncEngine(api: api, db: db, account: account, recordingCache: cache);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('recordings-');
    source = await File('${temp.path}/source').writeAsBytes([1, 2, 3]);
    db = AppDatabase(NativeDatabase.memory());
    api = FakeApi();
    uploader = _Uploader();
    cache = MediaCache(uploader, account.id, root: () async => temp);
    engine = createEngine();
    await db.into(db.chats).insert(ChatsCompanion.insert(accountId: account.id, id: chatId, type: 'direct'));
  });

  tearDown(() async {
    await engine.dispose();
    await db.close();
    await temp.delete(recursive: true);
  });

  Future<void> reconnect() async {
    await engine.dispose();
    engine = createEngine();
    await db.update(db.outbox).write(const OutboxCompanion(nextAttemptAt: Value(0)));
    uploader.offlineMime = null;
    await engine.pumpOutbox();
  }

  Future<String> voice() => engine.queueRecording(
    chatId,
    source,
    name: 'voice.ogg',
    mime: 'audio/ogg',
    durationMs: 900,
    waveform: [10, 20],
    replyTo: 'original',
  );

  test(
    'голосовое доступно без сети, переживает очистку кеша и перезапуск, POST повторяется без новой загрузки',
    () async {
      uploader.offlineMime = 'audio/ogg';
      final key = await voice();
      await source.delete();
      await engine.pumpOutbox();
      final pending = await db.select(db.messages).getSingle();
      final id = Attachment.listFromJson(jsonDecode(pending.attachments)).single.id;
      expect(pending.status, MsgStatus.sending);
      expect(api.sendCalls, 0);
      await MediaCache.clearFiles(account.id, root: () async => temp);
      expect(await (await cache.get(id)).readAsBytes(), [1, 2, 3]);

      api.sendError = ApiException.network();
      await reconnect();
      expect(await cache.cached(id), isNull);
      expect(await (await cache.get('remote-1')).readAsBytes(), [1, 2, 3]);
      api.sendError = null;
      await reconnect();
      expect(api.lastContent!.waveform, base64Encode([10, 20]));
      expect(api.lastReplyTo, 'original');
      expect(api.lastContent!.media, ['remote-1']);
      expect(api.sendCalls, 2);
      expect(uploader.uploaded, ['audio/ogg']);
      expect((await db.select(db.messages).getSingle()).clientMsgId, key);
      expect(await db.select(db.outbox).get(), isEmpty);
    },
  );

  test('обрыв на обложке кружка не приводит к повторной загрузке видео', () async {
    uploader.offlineMime = 'image/jpeg';
    await engine.queueRecording(
      chatId,
      source,
      name: 'circle.mp4',
      mime: 'video/mp4',
      durationMs: 1234,
      thumbnail: source,
    );
    await source.delete();
    await engine.pumpOutbox();
    expect(api.sendCalls, 0);
    await reconnect();
    expect(api.sendCalls, 1);
    expect(uploader.uploaded, ['video/mp4', 'image/jpeg']);
    expect(api.lastContent!.type, 'video_note');
    expect(api.lastContent!.duration, 1234);
    expect(api.lastContent!.thumbnail, 'remote-2');
    expect(await cache.cached('remote-1'), isNotNull);
    expect(await cache.cached('remote-2'), isNotNull);
  });

  test('ручной повтор использует исходный ключ и загруженный файл', () async {
    api.sendError = ApiException(403, 'forbidden', 'Нет прав');
    final key = await voice();
    await engine.pumpOutbox();
    expect((await db.select(db.messages).getSingle()).status, MsgStatus.failed);
    expect(await db.select(db.outbox).get(), isEmpty);
    api.sendError = null;
    await Future.wait([engine.retry(key), engine.retry(key)]);
    await engine.pumpOutbox();
    final sent = await db.select(db.messages).getSingle();
    expect(sent.clientMsgId, key);
    expect(sent.status, MsgStatus.sent);
    expect(uploader.uploaded, ['audio/ogg']);
    expect(api.log, hasLength(1));
  });

  test('отмена до подключения удаляет локальную запись и задание', () async {
    uploader.offlineMime = 'audio/ogg';
    final key = await voice();
    await engine.pumpOutbox();
    await engine.cancel(key);
    await reconnect();
    expect(api.sendCalls, 0);
    expect(await cache.cached('recording-$key'), isNull);
    expect(await db.select(db.messages).get(), isEmpty);
    expect(await db.select(db.outbox).get(), isEmpty);
  });
}
