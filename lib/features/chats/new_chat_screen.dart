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
import '../../core/text/last_seen.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import '../links/join_chat_sheet.dart';
import '../links/qr_scanner_screen.dart';
import '../settings/about.dart' show originOf;

/// Новый личный чат: @имя — на этом сервере, @имя:домен — на другом.
/// Пока вводят, ниже ищутся публичные группы и каналы сервера.
class NewChatScreen extends ConsumerStatefulWidget {
  const NewChatScreen({super.key});

  @override
  ConsumerState<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends ConsumerState<NewChatScreen> {
  final _peer = TextEditingController();
  String? _error;
  bool _busy = false;
  Timer? _debounce;
  List<LinkChatPreview> _found = const [];
  String _foundFor = '';
  bool _searching = false;

  /// Что искать среди публичных чатов: не ссылка, не адрес другого сервера, от двух букв.
  String? _query(String text) {
    final q = text.trim();
    if (parseBurrowLinkText(q) != null || q.contains(':')) return null;
    return q.replaceFirst('@', '').length >= 2 ? q : null;
  }

  void _changed(String text) {
    _debounce?.cancel();
    if (_error != null) setState(() => _error = null);
    final q = _query(text);
    if (q == null) {
      if (_found.isNotEmpty || _searching) {
        setState(() {
          _found = const [];
          _foundFor = '';
          _searching = false;
        });
      }
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(q));
  }

  Future<void> _search(String q) async {
    final api = ref.read(apiProvider);
    if (api == null || !ref.read(activeSupportsProvider(ServerFeatures.chatSearch))) return;
    setState(() => _searching = true);
    try {
      final list = await api.searchPublicChats(q);
      // Пока ждали ответ, текст поменяли — этот ответ уже не нужен.
      if (!mounted || _query(_peer.text) != q) return;
      setState(() {
        _found = list;
        _foundFor = q;
      });
    } catch (_) {
      // Поиск — подсказка: без сети или при лимите просто ничего не показываем.
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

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
    if (chatId != null && chatId.isNotEmpty && mounted) {
      context.pushReplacement('/chat/${Uri.encodeComponent(chatId)}');
    } else if (mounted && _foundFor.isNotEmpty) {
      // Чат могли удалить из карточки (администратор сервера) — выдача устарела.
      unawaited(_search(_foundFor));
    }
  }

  Future<void> _open() async {
    // Вставили ссылку на профиль, группу или приглашение — открываем её, а не ищем такое имя.
    final link = parseBurrowLinkText(_peer.text);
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
      final chat = await api.openDirect(_peer.text.trim());
      // Сам чат придёт в базу событием chat.new; экран чата подхватит его из базы.
      if (mounted) context.pushReplacement('/chat/${chat.id}');
    } on ApiException catch (e) {
      if (e.code == 'not_found' && await _openPublicByName(api)) return;
      if (mounted) setState(() => _error = e.code == 'not_found' ? 'Такого пользователя или чата нет' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Человека с таким именем нет — может, это публичная группа или канал.
  Future<bool> _openPublicByName(ApiClient api) async {
    final name = _peer.text.trim();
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
    _debounce?.cancel();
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
                  onChanged: _changed,
                  decoration: InputDecoration(
                    labelText: 'Кому',
                    hintText: '@alice, @bob:other.host или ссылка',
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
          if (_found.isNotEmpty || (_searching && _foundFor.isEmpty)) ...[
            const SectionLabel('Публичные группы и каналы'),
            Panel(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: _found.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator())),
                    )
                  : Column(
                      children: [for (final c in _found) _FoundTile(c: c, onTap: () => _openFound(c))],
                    ),
            ),
          ],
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

/// Строка выдачи: аватарка, название, @имя и сколько участников.
class _FoundTile extends StatelessWidget {
  const _FoundTile({required this.c, required this.onTap});

  final LinkChatPreview c;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final channel = c.type == 'channel';
    return ListTile(
      onTap: onTap,
      leading: Avatar(title: c.title, seed: c.id, mediaId: c.avatarMedia, size: 40),
      title: Row(
        children: [
          Icon(
            channel ? Icons.campaign_outlined : Icons.group_outlined,
            size: 16,
            color: t.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(c.title.isEmpty ? 'Без названия' : c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      subtitle: Text(
        [if (c.publicName != null) '@${c.publicName}', membersLabel(c.membersCount, channel: channel)].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: c.isMember ? Text('вы здесь', style: TextStyle(color: t.colorScheme.primary, fontSize: 12)) : null,
    );
  }
}
