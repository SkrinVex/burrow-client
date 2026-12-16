import 'dart:async';
import 'dart:convert';

import 'package:burrow/core/push/chat_sound.dart';
import 'package:burrow/features/voice_room/room_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:burrow/core/sync/sync_engine.dart';
import 'package:burrow/features/voice_room/room.dart';
import 'package:burrow/features/voice_room/room_media.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _account = AccountInfo(
  id: 'alice:local',
  userId: 'a',
  username: 'alice',
  domain: 'local',
  apiBase: 'https://local/prefix/api/v1',
  token: 'secret',
  deviceId: 'mobile',
);

class _Audio extends Fake implements RoomMedia {
  @override
  void Function()? onMixError;
  Map<String, double> mixValues = {};
  @override
  void mix(Map<String, double> values) {
    mixValues = values;
  }

  @override
  Future<Map<String, double>> levels() async => {'voice-0': .15};
  bool prepared = false;
  bool sending = false, closed = false, denied = false;
  late void Function(bool) connection;
  @override
  Future<void> prepare() async {
    prepared = true;
    if (denied) throw StateError('permission denied');
  }

  @override
  void setSending(bool enabled) {
    sending = enabled;
  }

  @override
  Future<String> answer(
    Map<String, dynamic> offer, {
    required void Function(bool) onConnection,
    required void Function() onFailure,
  }) async {
    connection = onConnection;
    return 'test-answer';
  }

  @override
  Future<void> close() async {
    closed = true;
    sending = false;
  }
}

class _Sink extends Fake implements WebSocketSink {
  final commands = <Map<String, dynamic>>[];
  bool closed = false;
  @override
  void add(dynamic data) => commands.add(jsonDecode(data as String) as Map<String, dynamic>);
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    closed = true;
  }
}

class _Socket extends Fake implements WebSocketChannel {
  final _events = StreamController<dynamic>.broadcast(sync: true);
  @override
  final _Sink sink = _Sink();
  @override
  Stream<dynamic> get stream => _events.stream;
  @override
  Future<void> get ready async {}
  void push(Map<String, dynamic> value) => _events.add(jsonEncode(value));
  void state({bool muted = true, bool forced = false, String role = 'member'}) => push({
    'type': 'state',
    'participants': [
      {'id': 'a', 'username': 'alice', 'role': role, 'muted': muted, 'admin_muted': forced},
      {'id': 'b', 'username': 'bob', 'role': 'member', 'muted': false},
      {'id': 'c', 'username': 'carol', 'role': 'admin', 'muted': true},
      {'id': 'd', 'username': 'denis', 'role': 'owner', 'muted': true},
    ],
  });
}

void main() {
  late _Socket socket;
  late _Audio audio;
  late VoiceRoom room;
  late Uri url;
  late Map<String, String> auth;
  setUp(() {
    socket = _Socket();
    audio = _Audio();
    room = VoiceRoom(
      _account,
      'chat',
      media: audio,
      connect: (uri, headers) {
        url = uri;
        auth = headers;
        return socket;
      },
    );
  });
  tearDown(() async {
    room.dispose();
    await socket._events.close();
    expect(ChatSound.instance.recording, isFalse);
  });
  Future<void> start() async {
    await room.join();
    socket.push({'type': 'offer', 'sdp': 'test-offer'});
    await Future<void>.delayed(Duration.zero);
    socket.state();
    audio.connection(true);
  }

  testWidgets('Микшер на узком экране и меню создателя', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    await room.join();
    socket.push({'type': 'offer', 'sdp': 'test-offer'});
    await t.pump();
    socket.push({
      'type': 'state',
      'participants': [
        {'id': 'a', 'role': 'owner', 'username': 'alice', 'slot': 0, 'muted': true},
        {'id': 'b', 'role': 'admin', 'username': 'bob', 'slot': 1, 'muted': false},
      ],
    });
    audio.connection(true);
    bool? kick;
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                for (final u in room.members)
                  VoiceTile(
                    user: u,
                    name: 'Длинное имя пользователя',
                    own: u.id == 'a',
                    room: room,
                    moderate: (v) => kick = v,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 200));
    await t.pump();
    expect(room.levels.value['b'], greaterThan(0));
    expect(find.bySemanticsLabel(RegExp('Говорит')), findsOneWidget);
    await t.tap(find.byIcon(Icons.volume_up_rounded));
    await t.pump();
    expect(find.text('Громкость для меня'), findsOneWidget);
    await t.tap(find.byType(Slider));
    await t.pump();
    expect(room.volume(room.members.last), 75);
    await t.tap(find.byIcon(Icons.tune_rounded));
    await t.pump();
    await t.tap(find.byType(Slider).first);
    await t.pump();
    expect(socket.sink.commands.last, {'type': 'gain', 'gain': 50});
    await t.tap(find.byTooltip('Управление участником'));
    await t.pumpAndSettle();
    expect(find.text('Исключить из комнаты'), findsOneWidget);
    await t.tap(find.text('Запретить говорить'));
    await t.pumpAndSettle();
    expect(kick, isFalse);
    room.leave();
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('Разреженные места, локальная громкость и собственный уровень', (t) async {
    await room.join();
    socket.push({'type': 'offer', 'sdp': 'test-offer'});
    await t.pump();
    audio.connection(true);
    void state(int other, {bool muted = false}) => socket.push({
      'type': 'state',
      'participants': [
        {'id': 'b', 'slot': 0, 'gain': 80, 'username': 'bob', 'role': 'member', 'muted': muted},
        {'id': 'a', 'slot': 2, 'gain': 100, 'username': 'alice', 'role': 'owner', 'muted': true},
        {'id': 'c', 'slot': other, 'gain': 100, 'username': 'carol', 'role': 'admin', 'muted': true},
      ],
    });
    state(6);
    expect(audio.mixValues, {'voice-0': .8, 'voice-5': 1.0});
    final sent = socket.sink.commands.length;
    room.setVolume(room.members.first, 50);
    expect(audio.mixValues['voice-0'], .4);
    expect(socket.sink.commands.length, sent);
    room.setVolume(room.me!, 65);
    expect(socket.sink.commands.last, {'type': 'gain', 'gain': 65});
    await t.pump(const Duration(milliseconds: 220));
    expect(room.levels.value['b'], greaterThan(0));
    state(3, muted: true);
    expect(audio.mixValues, {'voice-0': .4, 'voice-2': 1.0});
    await t.pump(const Duration(milliseconds: 220));
    expect(room.levels.value, isEmpty);
    room.leave();
  });

  test('Незащищённый сервер отклоняется до запроса микрофона и отправки токена', () async {
    const insecure = AccountInfo(
      id: 'alice:local',
      userId: 'a',
      username: 'alice',
      domain: 'local',
      apiBase: 'http://local/api/v1',
      token: 'secret',
      deviceId: 'mobile',
    );
    final other = VoiceRoom(insecure, 'chat', media: audio, connect: (_, _) => fail('Не должно быть подключения'));
    addTearDown(other.dispose);
    await other.join();
    expect(other.error, contains('HTTPS'));
    expect(audio.prepared, isFalse);
  });

  test('Токен передаётся в заголовке, микрофон выключен до подтверждения сервера', () async {
    await start();
    expect(url.toString(), 'wss://local/prefix/api/v1/chats/chat/voice');
    expect(auth['Authorization'], 'Bearer secret');
    expect(socket.sink.commands.single, {'type': 'answer', 'sdp': 'test-answer'});
    expect(ChatSound.instance.recording, isTrue);
    socket.state(muted: false);
    expect(audio.sending, isFalse);
    room.toggleMic();
    expect(audio.sending, isFalse);
    expect(socket.sink.commands.last, {'type': 'mute', 'muted': false});
    socket.state(muted: false);
    expect(audio.sending, isTrue);
    room.toggleMic();
    expect(audio.sending, isFalse);
  });
  test('Запрет и снятие запрета не могут сами включить микрофон', () async {
    await start();
    room.toggleMic();
    socket.state(muted: false);
    expect(audio.sending, isTrue);
    socket.state(forced: true);
    expect(audio.sending, isFalse);
    expect(room.canToggle, isFalse);
    socket.state(muted: false);
    expect(room.canToggle, isTrue);
    expect(audio.sending, isFalse);
  });
  test('Модерация ограничена ролью и текущим составом', () async {
    await start();
    room.moderate('b', kick: true);
    expect(socket.sink.commands, hasLength(1));
    socket.state(role: 'admin');
    for (final target in ['a', 'c', 'd', 'unknown']) {
      room.moderate(target, kick: true);
    }
    expect(socket.sink.commands, hasLength(1));
    room.moderate('b', kick: false);
    expect(socket.sink.commands.last, {'type': 'admin_mute', 'user_id': 'b', 'muted': true});
    socket.state(role: 'owner');
    room.moderate('c', kick: true);
    expect(socket.sink.commands.last, {'type': 'kick', 'user_id': 'c'});
  });
  test('При потере связи и исключении из комнаты микрофон выключается', () async {
    await start();
    room.toggleMic();
    socket.state(muted: false);
    audio.connection(false);
    expect(audio.sending, isFalse);
    expect(room.live, isFalse);
    audio.connection(true);
    socket.state(muted: false);
    expect(audio.sending, isFalse);
    socket.push({'type': 'closed', 'message': 'Вы исключены'});
    expect(room.error, 'Вы исключены');
    expect(audio.closed && socket.sink.closed, isTrue);
    expect(ChatSound.instance.recording, isFalse);
  });
  test('Отказ микрофона освобождает ресурсы до входа в комнату', () async {
    audio.denied = true;
    await room.join();
    expect(room.ended, isTrue);
    expect(audio.closed, isTrue);
    expect(room.error, contains('Микрофон'));
    expect(socket.sink.commands, isEmpty);
  });
  test('Разрыв сигнального канала завершает разговор', () async {
    await start();
    await socket._events.close();
    expect(room.ended, isTrue);
    expect(audio.closed, isTrue);
  });
}
