import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app/providers.dart';
import '../../core/auth/session_store.dart';
import '../../core/links/burrow_links.dart';
import '../chat/message_text.dart' show openLink;
import 'link_opener.dart' show accountForLink;

/// Сканер QR есть только на Android: на ПК камеры обычно нет, а ссылку проще вставить.
bool get qrScannerAvailable => Platform.isAndroid;

/// Ссылка из QR-кода, которую открывает приложение: burrow://… любого сервера
/// (дальше предложат войти на него) или https://… сервера, где есть аккаунт.
/// null — это не ссылка Burrow: показываем текст как есть.
Uri? scannedBurrowLink(String raw, Sessions sessions) {
  final uri = burrowUriOf(raw);
  if (uri == null) return null;
  if (uri.scheme == 'burrow') return uri;
  return accountForLink(parseBurrowLink(uri)!, sessions) == null ? null : uri;
}

/// Сканер QR-кодов со ссылками Burrow: профиль, публичный чат, приглашение.
class QrScannerScreen extends ConsumerStatefulWidget {
  const QrScannerScreen({super.key});

  @override
  ConsumerState<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends ConsumerState<QrScannerScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;
  String? _lastWrong;

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    final sessions = ref.read(sessionsProvider).value;
    if (sessions == null) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null || raw.isEmpty) continue;
      final uri = scannedBurrowLink(raw, sessions);
      if (uri == null) {
        // Чужой код: показываем текст один раз, пока его держат в кадре.
        if (_lastWrong != raw) {
          _lastWrong = raw;
          unawaited(_showText(raw));
        }
        continue;
      }
      _done = true;
      Navigator.of(context).pop();
      unawaited(openBurrowLink(uri));
      return;
    }
  }

  Future<void> _showText(String raw) async {
    await _controller.stop();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ScannedTextSheet(text: raw),
    );
    _lastWrong = null;
    if (mounted) await _controller.start();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Сканировать QR'),
        actions: [
          IconButton(
            tooltip: 'Фонарик',
            onPressed: () => unawaited(_controller.toggleTorch()),
            icon: const Icon(Icons.flashlight_on_outlined),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, e) => _Error(
              e.errorCode == MobileScannerErrorCode.permissionDenied
                  ? 'Нет доступа к камере. Разрешите его в настройках телефона.'
                  : 'Камера недоступна',
            ),
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.primary, width: 3),
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
            ),
          ),
          const Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Text(
              'Наведите камеру на QR-код профиля, группы или приглашения',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

class _Error extends StatelessWidget {
  const _Error(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white),
        ),
      ),
    ),
  );
}

/// QR-код, но не ссылка Burrow: текст как есть, «Скопировать» и — для веб-ссылки —
/// «Открыть» с обычным подтверждением (домен крупно, предупреждение о подделке).
class ScannedTextSheet extends StatelessWidget {
  const ScannedTextSheet({super.key, required this.text});

  final String text;

  bool get _isWeb {
    final u = Uri.tryParse(text.trim());
    return u != null && (u.scheme == 'https' || u.scheme == 'http') && u.host.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Это не ссылка Burrow', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              _isWeb ? 'В коде ссылка на сайт. Открывайте, только если доверяете источнику.' : 'В коде такой текст:',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Container(
              constraints: const BoxConstraints(maxHeight: 200),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: t.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SingleChildScrollView(child: SelectableText(text)),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Закрыть')),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Скопировано')));
                      Navigator.pop(context);
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Скопировать'),
                ),
                if (_isWeb) ...[
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final nav = Navigator.of(context);
                      final ctx = nav.context;
                      nav.pop();
                      unawaited(openLink(ctx, text.trim()));
                    },
                    child: const Text('Открыть'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
