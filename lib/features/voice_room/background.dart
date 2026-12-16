import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/desktop/tray.dart';
import '../../core/push/notifications.dart';
import 'room.dart';

/// One notification per call. An old button cannot toggle a new microphone.
class RoomControls with WidgetsBindingObserver {
  RoomControls(this.room, this.title) {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.arguments == key) action(call.method);
      });
    } else {
      Notifications.roomAction = (value) {
        if (value.startsWith('room/$key/')) action(value.split('/').last);
      };
      DesktopTray.hiddenNotifier.addListener(update);
    }
    WidgetsBinding.instance.addObserver(this);
    room.addListener(update);
    update();
  }
  final VoiceRoom room;
  final String title;
  final String key = DateTime.now().microsecondsSinceEpoch.toString();
  static const _channel = MethodChannel('burrow/voice_room');
  bool _closed = false, _failed = false;
  String? _last;
  Future<void> _pending = Future.value();

  void action(String command) {
    if (_closed || room.ended) return;
    switch (command) {
      case 'mute':
        room.silence();
      case 'unmute':
        if (room.canToggle && !room.micEnabled) room.toggleMic();
      case 'leave':
        room.leave();
      case 'open':
        unawaited(DesktopTray.showWindow());
      case 'failed':
        _failed = true;
        room.leave('Не удалось запустить фоновую службу разговора. Проверьте разрешение микрофона.');
      case 'hidden':
        room.warn('Уведомления отключены. Разрешите уведомления голосовых комнат в настройках Android.');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) room.leave();
    update();
  }

  void update() {
    if (_closed) return;
    if (room.ended) {
      dispose();
      return;
    }
    if (room.phase == RoomPhase.microphone) return;
    final mic = room.micEnabled;
    final enabled = room.canToggle;
    final status = !room.live
        ? 'Подключение…'
        : room.me?.forced == true
        ? 'Микрофон заблокирован'
        : mic && room.me?.gain == 0
        ? 'Громкость голоса на нуле'
        : mic
        ? 'Микрофон включён'
        : 'Микрофон выключен';
    final visible =
        Platform.isAndroid ||
        DesktopTray.isHidden ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden;
    final next = visible ? '$status/$enabled/$mic' : '';
    if (next == _last) return;
    final first = _last == null;
    _last = next;
    _pending = _pending.then((_) async {
      if (_closed) return;
      try {
        if (Platform.isAndroid) {
          await _channel.invokeMethod<void>('show', {
            'key': key,
            'title': title,
            'status': status,
            'mic': mic,
            'enabled': enabled,
          });
        } else if (visible) {
          await Notifications.showRoom(key, title, status, mic, enabled);
        } else if (!first) {
          await Notifications.hideRoom();
        }
      } catch (_) {
        if (Platform.isAndroid && !_failed) action('failed');
      }
    });
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    room.removeListener(update);
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
    } else {
      DesktopTray.hiddenNotifier.removeListener(update);
      Notifications.roomAction = null;
    }
    unawaited(
      _pending.then((_) async {
        try {
          if (Platform.isAndroid) {
            await _channel.invokeMethod<void>('stop', {'key': key});
          } else if (Notifications.roomAction == null && _last?.isNotEmpty == true) {
            await Notifications.hideRoom();
          }
        } catch (_) {}
      }),
    );
  }
}
