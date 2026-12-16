import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/api/models.dart' show cleanName;
import '../../core/app_version.dart';
import '../../core/push/chat_sound.dart';
import '../../core/sync/sync_engine.dart' show AccountInfo, WsConnect;
import 'room_media.dart';

class RoomMember {
  RoomMember.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      username = cleanName(j['username'] as String),
      displayName = cleanName(j['display_name'] as String? ?? ''),
      role = j['role'] as String,
      muted = j['muted'] != false,
      slot = j['slot'] as int? ?? -1,
      gain = (j['gain'] as int? ?? 100).clamp(0, 100),
      forced = j['admin_muted'] == true;

  final String id, username, displayName, role;
  final int slot, gain;
  final bool muted, forced;
  String get title => displayName.isEmpty ? username : displayName;
  bool mayManage(RoomMember other) =>
      id != other.id &&
      (role == 'owner' && other.role == 'admin' || (role == 'owner' || role == 'admin') && other.role == 'member');

  static List<RoomMember> parse(Map<String, dynamic> data) => [
    for (final row in data['participants'] as List) RoomMember.fromJson(row as Map<String, dynamic>),
  ];
}

enum RoomPhase { microphone, connecting, live, ended }

class VoiceRoom extends ChangeNotifier {
  VoiceRoom(this.account, this.chatId, {RoomMedia? media, WsConnect? connect})
    : _media = media ?? RoomMedia(),
      _connect = connect ?? _dial;

  final AccountInfo account;
  final String chatId;
  final RoomMedia _media;
  final WsConnect _connect;
  WebSocketChannel? _ws;
  StreamSubscription<dynamic>? _subscription;
  Timer? _deadline;
  Timer? _muteDeadline;
  bool _started = false, _negotiating = false, _wantsMic = false, _disposed = false;
  bool speakerEnabled = false, switchingSpeaker = false;
  bool? _requestedMute;
  RoomPhase phase = RoomPhase.microphone;
  List<RoomMember> members = const [];
  String? error;

  final levels = ValueNotifier<Map<String, double>>(const {});
  final _local = <String, int>{};
  Timer? _meter;
  bool _sampling = false;
  int volume(RoomMember user) => user.id == account.userId ? user.gain : _local[user.id] ?? 100;
  String? source(RoomMember user) {
    if (user.id == account.userId) return 'self';
    final own = me?.slot;
    if (own == null || own < 0 || user.slot < 0 || user.slot == own) return null;
    return 'voice-${user.slot > own ? user.slot - 1 : user.slot}';
  }

  void setVolume(RoomMember user, int percent) {
    if (!live || user.slot < 0 || !members.any((m) => m.id == user.id)) return;
    if (user.id == account.userId) {
      _send({'type': 'gain', 'gain': percent.clamp(0, 100)});
    } else {
      _local[user.id] = percent.clamp(0, 150);
      _mix();
      notifyListeners();
    }
  }

  void _mix() {
    final mix = <String, double>{};
    for (final u in members) {
      final id = source(u);
      if (id != null && id != 'self') mix[id] = volume(u) * u.gain / 10000;
    }
    _media.mix(mix);
  }

  Future<void> _sample() async {
    if (_sampling || !live) return;
    _sampling = true;
    try {
      final values = await _media.levels();
      if (!live) return;
      final next = <String, double>{};
      for (final u in members) {
        if (u.muted || u.forced || u.gain == 0 || (u.id == account.userId && !micEnabled)) continue;
        final v = values[source(u)] ?? 0;
        final peak = v < .008 ? 0.0 : math.sqrt(v * 2.8).clamp(0.0, 1.0);
        final level = math.max(peak, (levels.value[u.id] ?? 0) * .48);
        if (level > .04) next[u.id] = level;
      }
      if (!mapEquals(next, levels.value)) levels.value = next;
    } catch (_) {
      if (live && levels.value.isNotEmpty) levels.value = const {};
    } finally {
      _sampling = false;
    }
  }

  bool get ended => phase == RoomPhase.ended;
  bool get live => phase == RoomPhase.live;
  RoomMember? get me => members.where((p) => p.id == account.userId).firstOrNull;
  bool get micEnabled => live && _wantsMic && me?.muted == false && me?.forced == false;
  bool get canToggle => live && me?.forced == false && _requestedMute == null;

  static WebSocketChannel _dial(Uri uri, Map<String, String> headers) => IOWebSocketChannel.connect(
    uri,
    headers: headers,
    pingInterval: const Duration(seconds: 12),
    connectTimeout: const Duration(seconds: 10),
  );

  Future<void> join() async {
    if (_started || ended) return;
    _started = true;
    final base = Uri.tryParse(account.apiBase);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      leave('Для голосовой комнаты нужен защищённый адрес сервера HTTPS.');
      return;
    }
    _media.onMixError = () {
      if (ended) return;
      error = 'Не удалось изменить громкость на этом устройстве.';
      notifyListeners();
    };
    ChatSound.instance.setRecording(this, true);
    try {
      await _media.prepare();
    } catch (_) {
      leave('Микрофон недоступен. Проверьте устройство и разрешение на запись звука.');
      return;
    }
    if (ended) return;
    phase = RoomPhase.connecting;
    notifyListeners();
    _deadline = Timer(const Duration(seconds: 45), () => leave('Нет связи с голосовым сервером. Проверьте сеть.'));
    try {
      final uri = base.replace(
        scheme: 'wss',
        pathSegments: [...base.pathSegments.where((p) => p.isNotEmpty), 'chats', chatId, 'voice'],
      );
      final ws = _ws = _connect(uri, {'Authorization': 'Bearer ${account.token}', clientHeaderName: clientHeader});
      _subscription = ws.stream.listen(
        _receive,
        onError: (_) => leave(_disconnected),
        onDone: () => leave(_disconnected),
      );
      await ws.ready;
    } catch (_) {
      leave(_disconnected);
    }
  }

  static const _disconnected = 'Подключение к голосовой комнате прервано.';

  void _receive(dynamic frame) {
    if (ended) return;
    try {
      if (frame is! String || frame.length > 128 * 1024) throw const FormatException();
      final data = jsonDecode(frame) as Map<String, dynamic>;
      switch (data['type']) {
        case 'offer':
          if (_negotiating) throw const FormatException();
          _negotiating = true;
          unawaited(_answer(data));
          return;
        case 'state':
          members = RoomMember.parse(data);
          final self = me;
          if (self == null || self.forced) {
            _wantsMic = false;
            _cancelMute();
          } else if (self.muted == _requestedMute) {
            _cancelMute();
          } else if (self.muted && _requestedMute == null) {
            _wantsMic = false;
          }
          _media.setSending(micEnabled && self?.gain != 0);
          _mix();
        case 'error':
          if (_requestedMute != null) {
            _cancelMute();
            _wantsMic = false;
            _media.setSending(false);
          }
          error = data['message'] as String? ?? 'Действие недоступно.';
        case 'closed':
          leave(data['message'] as String? ?? _disconnected);
          return;
        default:
          return;
      }
      notifyListeners();
    } catch (_) {
      leave('Некорректный ответ голосового сервера.');
    }
  }

  Future<void> _answer(Map<String, dynamic> offer) async {
    try {
      final sdp = await _media.answer(offer, onConnection: _connection, onFailure: () => leave(_disconnected));
      if (!ended) _send({'type': 'answer', 'sdp': sdp});
    } catch (_) {
      leave('Не удалось установить аудиосоединение. Проверьте сеть и настройки голосового сервера.');
    }
  }

  void _connection(bool connected) {
    if (ended) return;
    _deadline?.cancel();
    _meter?.cancel();
    levels.value = const {};
    if (connected) {
      _meter = Timer.periodic(const Duration(milliseconds: 160), (_) => unawaited(_sample()));
      phase = RoomPhase.live;
    } else {
      phase = RoomPhase.connecting;
      _wantsMic = false;
      _cancelMute();
      _media.setSending(false);
      _deadline = Timer(const Duration(seconds: 8), () => leave(_disconnected));
      _send({'type': 'mute', 'muted': true});
    }
    notifyListeners();
  }

  void _send(Map<String, dynamic> command) {
    if (ended) return;
    error = null;
    try {
      _ws!.sink.add(jsonEncode(command));
    } catch (_) {
      leave(_disconnected);
    }
  }

  void _cancelMute() {
    _muteDeadline?.cancel();
    _requestedMute = null;
  }

  // Выключаем локально сразу. Включаем только после явного действия
  // пользователя и подтверждения от сервера, в том числе после снятия запрета.
  void warn(String text) {
    if (ended) return;
    error = text;
    notifyListeners();
  }

  void silence() {
    if (!live || !_wantsMic) return;
    _wantsMic = false;
    _cancelMute();
    _media.setSending(false);
    _send({'type': 'mute', 'muted': true});
    notifyListeners();
  }

  void toggleMic() {
    if (!canToggle) return;
    final mute = micEnabled;
    _requestedMute = mute;
    _wantsMic = !mute;
    _media.setSending(false);
    _muteDeadline = Timer(const Duration(seconds: 6), () => leave(_disconnected));
    _send({'type': 'mute', 'muted': mute});
    notifyListeners();
  }

  void moderate(String userId, {required bool kick}) {
    final target = members.where((m) => m.id == userId).firstOrNull;
    if (!live || target == null || me?.mayManage(target) != true) return;
    _send({'type': kick ? 'kick' : 'admin_mute', 'user_id': target.id, if (!kick) 'muted': !target.forced});
  }

  Future<void> toggleSpeaker() async {
    if (!live || switchingSpeaker) return;
    switchingSpeaker = true;
    notifyListeners();
    try {
      await _media.speaker(!speakerEnabled);
      speakerEnabled = !speakerEnabled;
    } catch (_) {
      error = 'Не удалось переключить динамик.';
    } finally {
      switchingSpeaker = false;
      if (!ended) notifyListeners();
    }
  }

  void leave([String? reason]) {
    if (ended) return;
    phase = RoomPhase.ended;
    _meter?.cancel();
    error = reason;
    _deadline?.cancel();
    _cancelMute();
    _wantsMic = false;
    ChatSound.instance.setRecording(this, false);
    unawaited(_media.close());
    unawaited(_subscription?.cancel());
    unawaited(_ws?.sink.close());
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    leave();
    levels.dispose();
    super.dispose();
  }
}
