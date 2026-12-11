import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';

/// Новый личный чат: @имя — на этом сервере, @имя:домен — на другом.
class NewChatScreen extends ConsumerStatefulWidget {
  const NewChatScreen({super.key});

  @override
  ConsumerState<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends ConsumerState<NewChatScreen> {
  final _peer = TextEditingController();
  String? _error;
  bool _busy = false;

  Future<void> _open() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final chat = await api.openDirect(_peer.text.trim());
      // Сам чат придёт в базу событием chat.new; экран чата подхватит его из базы.
      if (mounted) context.pushReplacement('/chat/${chat.id}');
    } on ApiException catch (e) {
      setState(() => _error = e.code == 'not_found' ? 'Такого пользователя нет' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _peer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final domain = ref.watch(sessionProvider).value?.domain ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Новый чат')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 32),
        children: [
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _peer,
                  autofocus: true,
                  autocorrect: false,
                  maxLength: 300,
                  buildCounter: (_, {required currentLength, required isFocused, required maxLength}) => null,
                  onSubmitted: (_) => _open(),
                  decoration: InputDecoration(
                    labelText: 'Кому',
                    hintText: '@alice или @bob:other.host',
                    prefixIcon: const Icon(Icons.alternate_email_rounded),
                    helperText: 'Без домена — пользователь сервера $domain',
                    errorText: _error,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _busy ? null : _open, child: const Text('Написать')),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                ListTile(
                  leading: const Avatar(title: 'Г', icon: Icons.group_rounded, size: 40),
                  title: const Text('Новая группа'),
                  subtitle: const Text('Переписка на несколько человек'),
                  onTap: () => context.pushReplacement('/new/group'),
                ),
                ListTile(
                  leading: const Avatar(title: 'К', icon: Icons.campaign_rounded, size: 40),
                  title: const Text('Новый канал'),
                  subtitle: const Text('Пишут админы, остальные читают'),
                  onTap: () => context.pushReplacement('/new/channel'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
