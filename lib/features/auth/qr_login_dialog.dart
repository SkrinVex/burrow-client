import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/auth/qr_login.dart';

class QrLoginDialog extends StatefulWidget {
  const QrLoginDialog({super.key, required this.server, this.api});
  final ServerInfo server;
  final ApiClient? api;
  @override
  State<QrLoginDialog> createState() => _QrLoginDialogState();
}

class _QrLoginDialogState extends State<QrLoginDialog> {
  late final _api = widget.api ?? ApiClient(apiBase: widget.server.api);
  LoginChallenge? _active;
  String? _error;
  String? _qr;
  Timer? _tick;
  int _remaining = 0;
  bool get _open => mounted && ModalRoute.of(context)?.isCurrent == true;
  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _cancel(LoginChallenge qr) async {
    try {
      await _api.cancelQR(qr);
    } catch (_) {
      /* Устаревший код истекает на сервере. */
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    final qr = _active;
    if (qr != null) unawaited(_cancel(qr));
    super.dispose();
  }

  void _fail(Object error) {
    if (!mounted) return;
    _tick?.cancel();
    final qr = _active;
    if (qr != null) unawaited(_cancel(qr));
    setState(() {
      _active = null;
      _qr = null;
      _error = error is ApiException ? error.message : 'Не удалось начать вход. Проверьте соединение с сервером.';
    });
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _qr = null;
    });
    final elapsed = Stopwatch()..start();
    try {
      final qr = await _api.startQR(Platform.operatingSystem);
      if (!mounted) {
        await _cancel(qr);
        return;
      }
      _active = qr;
      final data = qr.encode(widget.server.server, widget.server.api);
      setState(() {
        _qr = data;
        _remaining = qr.ttl - elapsed.elapsed.inSeconds;
      });
      var checking = false;
      _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
        final seconds = qr.ttl - elapsed.elapsed.inSeconds;
        if (seconds <= 0) {
          _fail(ApiException(410, 'qr_invalid', 'Время входа истекло. Покажите новый код.'));
          return;
        }
        setState(() => _remaining = seconds);
        if (timer.tick.isEven && !checking && _open) {
          checking = true;
          unawaited(_poll(qr).whenComplete(() => checking = false));
        }
      });
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _poll(LoginChallenge qr) async {
    Object? result;
    try {
      result = await _api.pollQR(qr);
    } on TwoFactorRequired catch (e) {
      result = e;
    } catch (e) {
      if (_active == qr) _fail(e);
      return;
    }
    if (result == null) return;
    if (!mounted || !_open || _active != qr) {
      if (result is LoginResult) {
        try {
          await ApiClient(apiBase: widget.server.api, token: result.token).logout();
        } catch (_) {}
      }
      return;
    }
    _active = null;
    _qr = null;
    _tick?.cancel();
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('Вход по QR-коду'),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null)
                Text(_error!)
              else if (_qr == null)
                const Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())
              else ...[
                Text(widget.server.server, style: text.titleMedium),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: QrImageView(
                    data: _qr!,
                    size: 238,
                    padding: const EdgeInsets.all(22),
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Colors.black,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _active!.check,
                  style: text.headlineMedium?.copyWith(letterSpacing: 4, fontWeight: FontWeight.bold),
                ),
                Text('Код действует ещё $_remaining сек.', style: text.bodySmall),
                const SizedBox(height: 12),
                const Text(
                  'На устройстве, где вы уже вошли, откройте «Настройки → Подключить устройство». Сканируйте код и сверьте цифры. Не пересылайте этот экран.',
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        if (_error != null) FilledButton(onPressed: _start, child: const Text('Новый код')),
      ],
    );
  }
}
