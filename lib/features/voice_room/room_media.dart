import 'dart:async';
import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';

/// В комнату передаём один микрофон. Входящие дорожки объединяет
/// звуковой движок WebRTC. Никаких видеодорожек и записи на диск.
class RoomMedia {
  MediaStream? _stream;
  RTCPeerConnection? _peer;
  bool _closed = false;
  final _gathered = Completer<void>();

  final _incoming = <String, MediaStreamTrack>{};
  final _desired = <String, double>{};
  final _applied = <String, double>{};
  final _busy = <String>{};
  void mix(Map<String, double> values) {
    if (_closed) return;
    _desired
      ..clear()
      ..addAll(values);
    for (final id in _incoming.keys) {
      unawaited(_apply(id));
    }
  }

  Future<void> _apply(String id) async {
    if (!_busy.add(id)) return;
    try {
      while (!_closed) {
        final level = _desired[id] ?? 1.0;
        if ((_applied[id] ?? 1.0) == level) break;
        await Helper.setVolume(level, _incoming[id]!);
        _applied[id] = level;
      }
    } catch (_) {
      if (!_closed) onMixError?.call();
    } finally {
      _busy.remove(id);
    }
  }

  void Function()? onMixError;

  Future<Map<String, double>> levels() async {
    final pc = _peer;
    if (pc == null || _closed) return {};
    final reports = await pc.getStats();
    final values = <String, double>{};
    for (final r in reports) {
      final v = r.values;
      final level = double.tryParse('${v['audioLevel']}');
      if (level == null || !level.isFinite) continue;
      if (r.type == 'media-source') values['self'] = level;
      if (r.type == 'inbound-rtp') {
        final mid = int.tryParse('${v['mid']}');
        final id = v['trackIdentifier']?.toString();
        if (id != null && id.startsWith('voice-')) {
          values[id] = level;
        } else if (mid != null && mid > 0 && mid <= 7) {
          values['voice-${mid - 1}'] = level;
        }
      }
    }
    return values;
  }

  Future<void> prepare() async {
    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
      'video': false,
    });
    if (_closed) {
      await _release(stream);
      return;
    }
    _stream = stream;
    if (stream.getAudioTracks().isEmpty) throw StateError('no microphone');
    setSending(false);
  }

  void setSending(bool enabled) {
    for (final track in _stream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !_closed && enabled;
    }
  }

  Future<String> answer(
    Map<String, dynamic> offer, {
    required void Function(bool connected) onConnection,
    required void Function() onFailure,
  }) async {
    final sdp = offer['sdp'] as String;
    final media = sdp.split('\nm=').skip(1);
    if (media.isEmpty || media.length > 8 || media.any((line) => !line.startsWith('audio '))) {
      throw const FormatException('invalid room offer');
    }
    final stream = _stream!;
    final pc = await createPeerConnection({
      'sdpSemantics': 'unified-plan',
      'iceServers': offer['ice_servers'] ?? [],
      'bundlePolicy': 'max-bundle',
    });
    if (_closed) {
      await pc.dispose();
      throw StateError('closed');
    }
    _peer = pc;
    pc.onTrack = (event) {
      if (_closed || event.track.kind != 'audio') return;
      final name = [
        event.track.id,
        ...event.streams.map((s) => s.id),
      ].whereType<String>().where((s) => s.startsWith('voice-')).firstOrNull;
      if (name == null) return;
      _incoming[name] = event.track;
      _applied.remove(name);
      unawaited(_apply(name));
    };
    pc.onConnectionState = (state) {
      if (_closed) return;
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          onConnection(true);
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          onConnection(false);
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          onFailure();
        default:
          break;
      }
    };
    pc.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete && !_gathered.isCompleted) {
        _gathered.complete();
      }
    };
    // Первый m-раздел предложения сервера принимает микрофон.
    await pc.addTrack(stream.getAudioTracks().first, stream);
    await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    // Обе стороны присылают один SDP с кандидатами, без trickle ICE.
    await _gathered.future.timeout(const Duration(seconds: 25));
    if (_closed) throw StateError('closed');
    final local = (await pc.getLocalDescription())?.sdp;
    if (local == null || !local.contains('a=candidate:')) throw StateError('no ICE candidates');
    return local;
  }

  Future<void> speaker(bool enabled) => Helper.setSpeakerphoneOn(enabled);

  static Future<void> _release(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      try {
        await track.stop();
      } catch (_) {}
    }
    try {
      await stream.dispose();
    } catch (_) {}
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_gathered.isCompleted) _gathered.complete();
    final pc = _peer;
    final stream = _stream;
    setSending(false);
    _stream = null;
    _peer = null;
    if (stream != null) await _release(stream);
    try {
      await pc?.close();
    } catch (_) {}
    try {
      await pc?.dispose();
    } catch (_) {}
    if (Platform.isAndroid && stream != null) {
      try {
        await Helper.clearAndroidCommunicationDevice();
      } catch (_) {}
    }
  }
}
