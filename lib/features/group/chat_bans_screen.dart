import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';

/// «Заблокированные»: кого удалили с запретом возвращаться; разблокировать.
/// Список постраничный (новые сверху), следующая страница — по кнопке.
class ChatBansScreen extends ConsumerStatefulWidget {
  const ChatBansScreen({super.key, required this.chatId});

  final String chatId;

  /// Сколько просить за раз.
  static const pageSize = 50;

  @override
  ConsumerState<ChatBansScreen> createState() => _ChatBansScreenState();
}

class _ChatBansScreenState extends ConsumerState<ChatBansScreen> {
  final _list = <ChatBan>[];
  bool _loading = true;
  bool _hasMore = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final before = reset || _list.isEmpty ? null : _list.last.createdAt;
      final page = await api.chatBans(widget.chatId, limit: ChatBansScreen.pageSize, before: before);
      if (!mounted) return;
      setState(() {
        if (reset) _list.clear();
        final known = {for (final b in _list) b.user.id};
        _list.addAll(page.where((b) => known.add(b.user.id)));
        _hasMore = page.length >= ChatBansScreen.pageSize;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _unban(ChatBan b) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final u = b.user;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Разблокировать?'),
        content: Text('${u.title} снова сможет вступить по ссылке, публичному имени или заявке.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Разблокировать')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await api.unbanMember(widget.chatId, u.id);
      if (mounted) setState(() => _list.removeWhere((x) => x.user.id == u.id));
      messenger.showSnackBar(SnackBar(content: Text('${u.title} разблокирован(а)')));
    } on ApiException catch (e) {
      // Уже разблокировал другой админ — просто убираем из списка.
      if (e.status == 404) {
        if (mounted) setState(() => _list.removeWhere((x) => x.user.id == u.id));
      } else {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Нет связи с сервером')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final domain = ref.watch(sessionProvider).value?.domain ?? '';
    final myId = ref.watch(sessionProvider).value?.userId;
    final names = ref.watch(memberNamesProvider(widget.chatId));
    final err = _error;
    return Scaffold(
      appBar: AppBar(title: const Text('Заблокированные')),
      body: RefreshIndicator(
        onRefresh: () => _load(reset: true),
        child: ListView(
          padding: readablePadding(context),
          children: [
            if (_loading && _list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (err != null && _list.isEmpty)
              Panel(
                child: Row(
                  children: [
                    Expanded(child: Text(err is ApiException ? err.message : 'Не удалось загрузить')),
                    TextButton(onPressed: () => _load(reset: true), child: const Text('Повторить')),
                  ],
                ),
              )
            else if (_list.isEmpty)
              Panel(
                child: Row(
                  children: [
                    Icon(Icons.verified_user_outlined, color: t.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'Никто не заблокирован. Заблокированный не сможет вернуться '
                        'ни по ссылке, ни по публичному имени, ни по заявке.',
                        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final b in _list)
                      _BanTile(
                        ban: b,
                        domain: domain,
                        by: b.bannedBy == null
                            ? null
                            : b.bannedBy == myId
                            ? 'заблокировали вы'
                            : (names[b.bannedBy] == null ? null : 'заблокировал(а) ${names[b.bannedBy]}'),
                        onUnban: () => _unban(b),
                      ),
                  ],
                ),
              ),
              if (_hasMore || (_loading && _list.isNotEmpty) || err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(
                    child: _loading
                        ? const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator())
                        : TextButton(
                            onPressed: _load,
                            child: Text(err != null ? 'Не загрузилось — повторить' : 'Показать ещё'),
                          ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BanTile extends StatelessWidget {
  const _BanTile({required this.ban, required this.domain, required this.by, required this.onUnban});

  final ChatBan ban;
  final String domain;

  /// Кто заблокировал: «заблокировали вы» или с именем (если он ещё в чате).
  final String? by;
  final VoidCallback onUnban;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final u = ban.user;
    final when = ban.createdAt == 0 ? null : banDate(ban.createdAt);
    final details = [displayAddress(u.address, domain), ?when, ?by].join(' · ');
    return ListTile(
      leading: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, size: 42),
      title: Text(u.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        details,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
      ),
      trailing: IconButton(tooltip: 'Разблокировать', icon: const Icon(Icons.lock_open_rounded), onPressed: onUnban),
    );
  }
}

/// «12 дек.» или «12 дек. 2025» — когда заблокировали.
String banDate(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return DateFormat(d.year == DateTime.now().year ? 'd MMM' : 'd MMM y', 'ru').format(d);
}
