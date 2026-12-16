import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../core/links/burrow_links.dart';
import 'public_search.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import '../links/join_chat_sheet.dart';
import '../links/qr_scanner_screen.dart';
import '../settings/about.dart' show originOf;

/// Новый личный чат: @имя — на этом сервере, @имя:домен — на другом.
/// Основной поиск и создание чата используют общую выдачу.
class NewChatScreen extends ConsumerStatefulWidget {
  const NewChatScreen({super.key, this.searchOnly = false});

  final bool searchOnly;

  @override
  ConsumerState<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends ConsumerState<NewChatScreen> {
  final _peer = TextEditingController();
  String? _error;
  bool _busy = false;
  void _changed(String text) => setState(() => _error = null);

  /// Свой чат — сразу открыть, чужой — карточка со «Вступить».
  Future<void> _openFound(LinkChatPreview c) async {
    if (c.isMember) {
      context.pushReplacement('/chat/${Uri.encodeComponent(c.id)}');
      return;
    }
    final name = c.publicName;
    if (name != null) await _joinSheet(name);
  }

  Future<void> _joinSheet(String name) async {
    final api = ref.read(apiProvider);
    final acc = ref.read(sessionProvider).value;
    if (api == null || acc == null) return;
    final moderator =
        (ref.read(meProvider).value?.isAdmin ?? false) && ref.read(activeSupportsProvider(ServerFeatures.chatDelete));
    final canReport = ref.read(activeSupportsProvider(ServerFeatures.reports));
    final chatId = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => JoinChatSheet(
        api: api,
        link: BurrowLink(BurrowLinkKind.chat, acc.domain, name),
        account: acc.id,
        origin: originOf(acc.apiBase),
        moderator: moderator,
        canReport: canReport,
      ),
    );
    if (!mounted || ref.read(apiProvider) != api) return;
    if (chatId != null && chatId.isNotEmpty) {
      context.pushReplacement('/chat/${Uri.encodeComponent(chatId)}');
    } else {
      // Чат могли удалить из карточки (администратор сервера) — выдача устарела.
      ref.invalidate(publicChatsProvider);
    }
  }

  Future<void> _open([String? address]) async {
    if (_busy) return;
    final input = address ?? _peer.text.trim();
    // Вставили ссылку на профиль, группу или приглашение — открываем её, а не ищем такое имя.
    final link = parseBurrowLinkText(input);
    if (link != null) {
      Navigator.of(context).pop();
      unawaited(openBurrowLink(Uri.parse(link.toString())));
      return;
    }
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final chat = await api.openDirect(input);
      // Сам чат придёт в базу событием chat.new; экран чата подхватит его из базы.
      if (mounted && ref.read(apiProvider) == api) context.pushReplacement('/chat/${chat.id}');
    } on ApiException catch (e) {
      if (!mounted || ref.read(apiProvider) != api) return;
      if (address == null && e.code == 'not_found' && await _openPublicByName(api, input)) return;
      if (mounted) setState(() => _error = e.code == 'not_found' ? 'Такого пользователя или чата нет' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Человека с таким именем нет — может, это публичная группа или канал.
  Future<bool> _openPublicByName(ApiClient api, String name) async {
    if (name.contains(':') || !ref.read(activeSupportsProvider(ServerFeatures.chatLinks))) return false;
    try {
      await api.publicChat(name);
    } catch (_) {
      return false;
    }
    if (!mounted) return true;
    setState(() => _busy = false);
    await _joinSheet(name.replaceFirst('@', '').toLowerCase());
    return true;
  }

  @override
  void dispose() {
    _peer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final domain = ref.watch(sessionProvider).value?.domain ?? '';
    final results = PublicSearchResults(
      input: _peer.text,
      browse: widget.searchOnly,
      onChat: _openFound,
      onPerson: (user) => _open(user.address),
      onExact: () => _open(),
    );
    if (widget.searchOnly) {
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: TextField(
            controller: _peer,
            autofocus: true,
            autocorrect: false,
            textInputAction: TextInputAction.search,
            onChanged: _changed,
            onSubmitted: (value) {
              if (value.contains(':') || parseBurrowLinkText(value) != null) _open();
            },
            decoration: const InputDecoration(
              hintText: 'Люди, группы и каналы',
              border: InputBorder.none,
              filled: false,
            ),
          ),
          actions: [
            if (_peer.text.isNotEmpty)
              IconButton(
                tooltip: 'Очистить',
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  _peer.clear();
                  _changed('');
                },
              ),
          ],
        ),
        body: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
          children: [
            if (_busy) const SearchProgress(label: "Открываем чат…"),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            results,
          ],
        ),
      );
    }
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
                  onChanged: _changed,
                  decoration: InputDecoration(
                    labelText: 'Поиск или адрес',
                    hintText: '@alice, @bob:other.host или ссылка',
                    prefixIcon: const Icon(Icons.alternate_email_rounded),
                    helperText: 'Люди, группы и каналы на $domain',
                    errorText: _error,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _busy ? null : _open, child: const Text('Написать')),
              ],
            ),
          ),
          results,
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
                if (qrScannerAvailable)
                  ListTile(
                    leading: const Avatar(title: 'Q', icon: Icons.qr_code_scanner_rounded, size: 40),
                    title: const Text('Сканировать QR'),
                    subtitle: const Text('Профиль, группа или приглашение'),
                    onTap: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const QrScannerScreen())),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
