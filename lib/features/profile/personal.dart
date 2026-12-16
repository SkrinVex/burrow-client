import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/panel.dart';

void _error(BuildContext context, Object e) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(e is ApiException ? e.message : 'Не удалось сохранить. Проверьте соединение.')),
  );
}

Future<void> _save(
  BuildContext context,
  WidgetRef ref,
  String account,
  String id, {
  String? nickname,
  bool? blocked,
}) async {
  final api = ref.read(apiForProvider(account));
  if (api == null || ref.read(sessionProvider).value?.id != account) return;
  try {
    await api.setPersonal(id, nickname: nickname, blocked: blocked);
    if (context.mounted) ref.invalidate(personalForProvider(account));
  } catch (e) {
    if (context.mounted) _error(context, e);
  }
}

Future<void> toggleBlock(BuildContext context, WidgetRef ref, String id, String name, bool blocked) async {
  final account = ref.read(sessionProvider).value?.id;
  if (account == null) return;
  final action = blocked ? 'Разблокировать' : 'Заблокировать';
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('$action $name?'),
      content: Text(
        blocked ? 'Снова можно будет переписываться, если это разрешено настройками приватности.' : 'Вы не сможете писать друг другу в личный чат и приглашать друг друга в группы и каналы. История останется. В общих группах вы по-прежнему увидите сообщения друг друга.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
      ],
    ),
  );
  if (yes == true && context.mounted) await _save(context, ref, account, id, blocked: !blocked);
}

Future<void> editNickname(BuildContext context, WidgetRef ref, User user, String initial) async {
  final account = ref.read(sessionProvider).value?.id;
  if (account == null) return;
  var value = initial;
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Имя для меня'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Это имя увидите только вы на своих устройствах. В профиле останется «${user.title}».'),
            const SizedBox(height: 12),
            TextFormField(
              initialValue: initial,
              autofocus: true,
              maxLength: 64,
              decoration: InputDecoration(hintText: user.title),
              onChanged: (v) => value = v,
              onFieldSubmitted: (v) => Navigator.pop(ctx, v.trim()),
            ),
          ],
        ),
      ),
      actions: [
        if (initial.isNotEmpty) TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Сбросить')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(ctx, value.trim()), child: const Text('Сохранить')),
      ],
    ),
  );
  if (name != null && name != initial && context.mounted) await _save(context, ref, account, user.id, nickname: name);
}

class PrivacyPanel extends ConsumerWidget {
  const PrivacyPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    final privacy = me.value?.privacy;
    final count = ref.watch(personalProvider).values.where((p) => p.blocked).length;
    Widget rule(String key, String title, String value, Map<String, String> options, String hint) {
      return ListTile(
        title: Text(title),
        subtitle: Text(options[value] ?? '—'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          final api = ref.read(apiProvider);
          if (api == null) return;
          final selected = await showDialog<String>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: Text(title),
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(24, 4, 24, 12), child: Text(hint)),
                for (final o in options.entries)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    title: Text(o.value),
                    trailing: o.key == value ? const Icon(Icons.check_rounded) : null,
                    onTap: () => Navigator.pop(ctx, o.key),
                  ),
              ],
            ),
          );
          if (!context.mounted || selected == null || selected == value || api != ref.read(apiProvider)) return;
          try {
            await api.setPrivacy(key, selected);
            if (context.mounted) ref.invalidate(meProvider);
          } catch (e) {
            if (context.mounted) _error(context, e);
          }
        },
      );
    }

    const binary = {'everyone': 'Все', 'nobody': 'Никто'};
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          if (privacy != null) ...[
            rule(
              'messages',
              'Кто может мне писать',
              privacy.messages,
              const {'everyone': 'Все', 'replies': 'Только те, кому я писал', 'nobody': 'Никто'},
              'Ограничение действует и в уже открытых личных чатах. Для ответов нужно, чтобы в переписке было ваше сообщение.',
            ),
            rule('groups', 'Кто может добавлять меня в группы и каналы', privacy.groups, const {
              'everyone': 'Все',
              'contacts': 'Люди с личным чатом',
              'nobody': 'Никто',
            }, 'Вы по-прежнему сможете вступать самостоятельно по ссылкам.'),
            rule(
              'search',
              'Кто может найти меня в поиске',
              privacy.search,
              binary,
              'Скрывает профиль из общего поиска людей. По точному адресу, через общие группы и старые чаты профиль останется доступен.',
            ),
            rule(
              'last_seen',
              'Кто видит, когда я в сети',
              privacy.lastSeen,
              binary,
              'Настройка также управляет показом времени последнего посещения.',
            ),
          ] else if (me.isLoading)
            const LinearProgressIndicator()
          else
            TextButton(onPressed: () => ref.invalidate(meProvider), child: const Text('Загрузить настройки заново')),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.block_rounded),
            title: const Text('Заблокированные пользователи'),
            trailing: Text('$count'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const _BlockedScreen())),
          ),
        ],
      ),
    );
  }
}

class _BlockedScreen extends ConsumerWidget {
  const _BlockedScreen();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(sessionProvider).value?.id;
    if (id == null) return const SizedBox.shrink();
    final state = ref.watch(personalForProvider(id));
    final blocked = ref.watch(personalProvider).values.where((p) => p.blocked).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Заблокированные')),
      body: ListView(
        padding: readablePadding(context),
        children: [
          if (state.isLoading) const LinearProgressIndicator(),
          if (state.hasError)
            TextButton(
              onPressed: () => ref.invalidate(personalForProvider(id)),
              child: const Text('Не удалось обновить. Повторить'),
            ),
          if (blocked.isEmpty && !state.isLoading && !state.hasError)
            const Center(child: Text('Вы никого не заблокировали')),
          for (final p in blocked)
            ListTile(
              title: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('@${p.username}'),
              trailing: TextButton(
                onPressed: () => toggleBlock(context, ref, p.id, p.title, true),
                child: const Text('Разблокировать'),
              ),
            ),
        ],
      ),
    );
  }
}
