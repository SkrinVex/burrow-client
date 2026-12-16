import 'dart:async';
import 'dart:ffi' show Abi;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_version.dart';
import 'release_installer.dart';

/// Используется и над Navigator (обязательное обновление), поэтому подтверждение
/// установки, ошибки и прогресс показываем прямо в карточке.
class UpdateActions extends StatefulWidget {
  const UpdateActions({
    super.key,
    required this.url,
    required this.version,
    required this.directUpdates,
    this.onDismiss,
  });

  final String url;
  final String version;
  final bool directUpdates;
  final VoidCallback? onDismiss;

  @override
  State<UpdateActions> createState() => _UpdateActionsState();
}

class _UpdateActionsState extends State<UpdateActions> with WidgetsBindingObserver {
  final _target = ReleaseTarget.forAbi(Abi.current());
  ReleaseDownload? _download;
  DownloadedRelease? _ready;
  double? _progress;
  String? _error;
  bool _installing = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _download?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _asking) {
      _asking = false;
      unawaited(_install(returnedFromSettings: true));
    }
  }

  Future<void> _start() async {
    final request = ReleaseDownload();
    setState(() {
      _download = request;
      _progress = null;
      _error = null;
    });
    try {
      final release = await request.fetch(_target!, AppVersion.tryParse(widget.version), (progress) {
        if (mounted && _download == request && (_progress == null || progress - _progress! >= 0.01 || progress == 1)) {
          setState(() => _progress = progress);
        }
      });
      if (mounted && _download == request) _ready = release;
    } catch (e) {
      if (mounted && _download == request) {
        _error = e is UpdateFailure
            ? e.message
            : 'Не удалось скачать обновление. Проверьте соединение и свободное место.';
      }
    } finally {
      if (mounted && _download == request) setState(() => _download = null);
    }
  }

  Future<void> _install({bool returnedFromSettings = false}) async {
    final release = _ready;
    if (release == null || _installing) return;
    setState(() {
      _error = null;
      _installing = true;
    });
    try {
      final permitted = await release.canInstall;
      if (!mounted) return;
      if (permitted) {
        await release.install();
      } else if (returnedFromSettings) {
        _error = 'Для установки разрешите Burrow устанавливать приложения в настройках Android.';
      } else {
        _asking = true;
        await release.requestPermission();
      }
    } catch (e) {
      _asking = false;
      _ready = null;
      _error = e is UpdateFailure
          ? e.message
          : 'Не удалось открыть установщик. Попробуйте скачать файл со страницы релиза.';
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  Future<void> _openPage() async {
    final ok =
        safeDownloadUrl(widget.url) &&
        await launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && mounted) setState(() => _error = 'Не удалось открыть страницу обновления.');
  }

  @override
  Widget build(BuildContext context) {
    final official = widget.url.toLowerCase().replaceFirst(RegExp(r'/+$'), '') == defaultDownloadUrl.toLowerCase();
    final direct = official && widget.directUpdates && _target != null;
    final pageLabel = official
        ? (widget.onDismiss == null ? 'Страница последнего релиза' : 'Открыть релиз')
        : 'Скачать обновление';
    final release = _ready;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        if (_download != null) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          TextButton(
            onPressed: () {
              _download?.cancel();
              setState(() => _download = null);
            },
            child: Text(_progress == null ? 'Отменить загрузку' : 'Отменить загрузку · ${(_progress! * 100).round()}%'),
          ),
        ] else if (direct && release != null)
          FilledButton.icon(
            onPressed: _installing ? null : _install,
            icon: const Icon(Icons.system_update_alt),
            label: Text('Установить Burrow ${release.asset.version}'),
          )
        else if (direct)
          FilledButton.icon(
            onPressed: _start,
            icon: const Icon(Icons.download),
            label: const Text('Скачать обновление'),
          ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            if (widget.onDismiss != null) TextButton(onPressed: widget.onDismiss, child: const Text('Позже')),
            TextButton.icon(
              onPressed: _openPage,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(pageLabel),
            ),
          ],
        ),
      ],
    );
  }
}
