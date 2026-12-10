import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';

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

  Future<void> _next() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final info = await ApiClient.discover(_domain.text);
      if (mounted) context.push('/login', extra: info);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  'Burrow',
                  style: t.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w700, color: t.colorScheme.primary),
                ),
                const SizedBox(height: 8),
                Text(
                  'Свой мессенджер на своём сервере. Введите адрес сервера — как домен в почте.',
                  style: t.textTheme.bodyLarge?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: _domain,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _next(),
                  decoration: InputDecoration(labelText: 'Сервер', hintText: 'chat.example.com', errorText: _error),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _next,
                  child: _busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : const Text('Дальше'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
