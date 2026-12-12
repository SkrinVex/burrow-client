import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../widgets/burrow_logo.dart';
import '../../widgets/panel.dart';

/// Официальный сервер — подсказка на первом экране. Сборка для своего сервера:
/// `--dart-define=BURROW_DEFAULT_SERVER=chat.example.com`; пустое значение убирает кнопку.
const officialServer = String.fromEnvironment('BURROW_DEFAULT_SERVER', defaultValue: 'burrow.nyxora.top');

/// Шаг 1: пользователь вводит только домен, API клиент находит сам (/.well-known/burrow).
class ServerScreen extends StatefulWidget {
  const ServerScreen({super.key});

  @override
  State<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends State<ServerScreen> {
  final _domain = TextEditingController();
  String? _error;
  bool _busy = false;

  /// Сервер требует версию новее — где её скачать.
  String? _download;

  Future<void> _official() async {
    _domain.text = officialServer;
    await _next();
  }

  Future<void> _next() async {
    setState(() {
      _busy = true;
      _error = null;
      _download = null;
    });
    try {
      final info = await ApiClient.discover(_domain.text);
      if (mounted) context.push(_adding ? '/login?add=1' : '/login', extra: info);
    } on ClientOutdatedException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _download = e.downloadUrl;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('discover: $e');
      if (mounted) setState(() => _error = 'Не удалось найти сервер Burrow по этому адресу');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Добавляем ещё один аккаунт (открыто из настроек).
  bool get _adding => GoRouterState.of(context).uri.queryParameters['add'] == '1';

  /// Адрес из ссылки, который уже подставили (ссылку могут открыть и когда этот экран уже на виду).
  String? _prefilled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Открыли ссылку на сервер без аккаунта — его адрес уже известен.
    final domain = GoRouterState.of(context).uri.queryParameters['domain'];
    if (domain == null || domain.isEmpty || domain == _prefilled) return;
    _prefilled = domain;
    _domain.text = domain;
  }

  @override
  void dispose() {
    _domain.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: _adding ? AppBar(title: const Text('Новый аккаунт')) : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [
                const Center(child: BurrowLogo(size: 112)),
                const SizedBox(height: 20),
                Text(
                  'Burrow',
                  textAlign: TextAlign.center,
                  style: t.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5),
                ),
                const SizedBox(height: 6),
                Text(
                  'Свой мессенджер на своём сервере',
                  textAlign: TextAlign.center,
                  style: t.textTheme.bodyLarge?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 32),
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _domain,
                        autofocus: true,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        textInputAction: TextInputAction.go,
                        onSubmitted: (_) => _next(),
                        decoration: InputDecoration(
                          labelText: 'Адрес сервера',
                          hintText: 'chat.example.com',
                          prefixIcon: const Icon(Icons.dns_outlined),
                          errorText: _error,
                          errorMaxLines: 4,
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _busy ? null : _next,
                        child: _busy
                            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                            : const Text('Дальше'),
                      ),
                      if (_download case final url?) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () =>
                              launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false),
                          icon: const Icon(Icons.download),
                          label: const Text('Скачать обновление'),
                        ),
                      ],
                    ],
                  ),
                ),
                if (officialServer.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Center(
                    child: TextButton.icon(
                      onPressed: _busy ? null : _official,
                      icon: const Icon(Icons.verified_outlined, size: 20),
                      label: const Text('Официальный сервер Burrow'),
                    ),
                  ),
                  Text(
                    'Или любой другой — свой, друзей, сообщества',
                    textAlign: TextAlign.center,
                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
