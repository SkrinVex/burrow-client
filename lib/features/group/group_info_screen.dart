import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/server_features.dart';
import '../../core/api/server_features.dart';
import '../../core/api/models.dart';
import '../../core/db/database.dart';
import '../../core/text/last_seen.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';
import '../../widgets/member_tag.dart';
import '../../widgets/panel.dart';
import '../links/share_links.dart';
import '../media/shared_media_screen.dart';
import '../profile/avatar_picker.dart';
import '../reports/report_sheet.dart';
import 'chat_access_screen.dart' show chatAccessLabel;
import 'people_picker.dart';
import 'delete_chat.dart';

/// Информация о группе или канале: участники, приглашение, выход.
class GroupInfoScreen extends ConsumerStatefulWidget {
  const GroupInfoScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends ConsumerState<GroupInfoScreen> {
  bool _avatarBusy = false;

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Действие на сервере: ошибку — внизу, успех — обновить список участников.
  Future<bool> _run(Future<void> Function() f) async {
    try {
      await f();
      ref.invalidate(membersProvider(widget.chatId));
      return true;
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack('Нет связи с сервером');
    }
    return false;
  }

  Future<void> _edit(ChatRow chat) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final title = TextEditingController(text: chat.title);
    final about = TextEditingController(text: chat.about);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Изменить'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: title,
              maxLength: 128,
              decoration: const InputDecoration(labelText: 'Название'),
            ),
            TextField(
              controller: about,
              maxLength: 1024,
              minLines: 1,
              maxLines: 5,
              decoration: const InputDecoration(labelText: 'Описание'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Сохранить')),
        ],
      ),
    );
    if (ok == true) {
      await _run(() => api.updateChat(widget.chatId, title: title.text.trim(), about: about.text.trim()));
    }
    title.dispose();
    about.dispose();
  }

  Future<void> _avatar(ChatRow chat) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final remove = await askAvatarAction(context, hasPhoto: chat.avatarMedia != null);
    if (remove == null || !mounted) return;
    setState(() => _avatarBusy = true);
    try {
      if (remove) {
        await api.updateChat(widget.chatId, avatarMedia: '');
      } else {
        final id = await pickAvatar(context, api);
        if (id != null) await api.updateChat(widget.chatId, avatarMedia: id);
      }
    } catch (e) {
      _snack(avatarError(e));
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<void> _add(Set<String> already) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    var people = <User>[];
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ref.read(chatInfoProvider(widget.chatId)).value?.type == 'channel'
                      ? 'Добавить в канал'
                      : 'Добавить участников',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                PeoplePicker(selected: people, exclude: already, onChanged: (v) => set(() => people = v)),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: people.isEmpty ? null : () => Navigator.pop(context, true),
                  child: Text(people.isEmpty ? 'Добавить' : 'Добавить (${people.length})'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok == true && people.isNotEmpty) {
      await _run(() => api.addMembers(widget.chatId, [for (final u in people) u.address]));
    }
  }

  Future<void> _memberMenu(ChatRow chat, Member m) async {
    final api = ref.read(apiProvider);
    final myId = ref.read(sessionProvider).value?.userId;
    final self = m.user.id == myId;
    final owner = chat.role == 'owner';
    final admin = owner || chat.role == 'admin';
    final channel = chat.type == 'channel';
    final linkPrivs = ref.read(activeSupportsProvider(ServerFeatures.linkPrivileges));
    final canReport = !self && !m.user.deleted && ref.read(activeSupportsProvider(ServerFeatures.reports));
    if (api == null || (self && !(admin && linkPrivs))) return;
    final bans = ref.read(activeSupportsProvider(ServerFeatures.chatBans));
    final canEditTag = linkPrivs && (self || owner || (admin && !m.isAdmin));
    final canKick =
        !self &&
        m.role != 'owner' &&
        (owner || ((admin || chat.hasPrivilege(ChatPrivileges.banMembers)) && !m.isAdmin));
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: Text(self ? 'Мой профиль' : 'Профиль'),
              onTap: () => Navigator.pop(context, self ? 'my_profile' : 'profile'),
            ),
            if (!self && owner && m.role != 'owner')
              ListTile(
                leading: const Icon(Icons.shield_outlined),
                title: Text(m.role == 'admin' ? 'Снять администратора' : 'Сделать администратором'),
                onTap: () => Navigator.pop(context, 'role'),
              ),
            if (canEditTag)
              ListTile(
                leading: const Icon(Icons.label_outline_rounded),
                title: Text(!channel && owner && m.role != 'owner' ? 'Изменить тег и права' : 'Изменить тег'),
                onTap: () => Navigator.pop(context, 'tag'),
              ),
            if (canReport)
              ListTile(
                leading: Icon(Icons.flag_outlined, color: Theme.of(context).colorScheme.error),
                title: Text('Пожаловаться на участника', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () => Navigator.pop(context, 'report'),
              ),
            if (canKick)
              ListTile(
                leading: Icon(Icons.person_remove_outlined, color: Theme.of(context).colorScheme.error),
                title: Text(
                  channel ? 'Удалить из канала' : 'Удалить из группы',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
            if (canKick && bans)
              ListTile(
                leading: Icon(Icons.block_rounded, color: Theme.of(context).colorScheme.error),
                title: Text('Удалить и заблокировать', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () => Navigator.pop(context, 'ban'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'my_profile':
        unawaited(context.push('/profile'));
      case 'profile':
        unawaited(context.push('/user/${Uri.encodeComponent(m.user.address)}'));
      case 'report':
        await showReportSheet(
          context,
          api: api,
          targetType: 'user',
          targetId: m.user.id,
          targetTitle: m.user.title,
          targetSubtitle: '@${m.user.username}',
          avatarMedia: m.user.avatarMedia,
        );
      case 'role':
        await _run(() => api.setRole(widget.chatId, m.user.id, m.role == 'admin' ? 'member' : 'admin'));
      case 'remove':
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Исключить ${m.user.title}?'),
            content: const Text('Человек перестанет видеть новые сообщения. Позвать обратно можно в любой момент.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Исключить'),
              ),
            ],
          ),
        );
        if (ok == true) await _run(() => api.removeMember(widget.chatId, m.user.id));
      case 'tag':
        await _editMemberTag(chat, m);
      case 'ban':
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Удалить и заблокировать?'),
            content: Text(
              '${m.user.title} будет удалён(а) ${channel ? 'из канала' : 'из группы'} и не сможет вернуться ни по ссылке, '
              'ни по публичному имени, ни по заявке, пока его не разблокируют. Ждущая заявка будет отклонена.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Заблокировать'),
              ),
            ],
          ),
        );
        if (ok == true && await _run(() => api.banMember(widget.chatId, m.user.id))) {
          _snack('${m.user.title} удалён(а) и заблокирован(а)');
        }
    }
  }

  Future<void> _editMemberTag(ChatRow chat, Member m) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final channel = chat.type == 'channel';
    final canEditPrivs = !channel && chat.role == 'owner' && m.role != 'owner';
    final tagCtrl = TextEditingController(text: m.tag);
    var color = m.tagColor;
    final privs = m.privileges.toSet();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) {
          final t = Theme.of(context);
          final preview = tagCtrl.text.trim();
          return AlertDialog(
            title: Text(canEditPrivs ? 'Тег и привилегии' : 'Тег участника'),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.user.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.titleSmall,
                          ),
                        ),
                        if (preview.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: MemberTagBadge(tag: preview, colorHex: color),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: tagCtrl,
                      maxLength: 24,
                      onChanged: (_) => set(() {}),
                      decoration: InputDecoration(
                        labelText: 'Тег',
                        hintText: 'Например: Модератор',
                        suffixIcon: tagCtrl.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Очистить тег',
                                icon: const Icon(Icons.clear_rounded),
                                onPressed: () => set(() => tagCtrl.clear()),
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('Цвет тега', style: t.textTheme.labelMedium),
                    const SizedBox(height: 8),
                    TagColorPicker(selected: color, onSelected: (c) => set(() => color = c)),
                    if (canEditPrivs) ...[
                      const SizedBox(height: 16),
                      Text('Привилегии', style: t.textTheme.labelMedium),
                      const SizedBox(height: 4),
                      if (m.isAdmin)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Администратор уже обладает всеми правами',
                            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                          ),
                        )
                      else
                        for (final p in ChatPrivileges.all)
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: privs.contains(p),
                            title: Text(privilegeLabel(p, channel: channel)),
                            onChanged: (v) => set(() => v == true ? privs.add(p) : privs.remove(p)),
                          ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Сохранить')),
            ],
          );
        },
      ),
    );
    final newTag = tagCtrl.text.trim();
    tagCtrl.dispose();
    if (ok == true) {
      await _run(
        () => api.updateMemberTag(
          widget.chatId,
          m.user.id,
          tag: newTag,
          tagColor: color,
          privileges: canEditPrivs && !m.isAdmin ? privs.toList() : null,
        ),
      );
      ref.invalidate(chatInfoProvider(widget.chatId));
    }
  }

  Future<void> _leave(ChatRow chat) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final channel = chat.type == 'channel';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(channel ? 'Покинуть канал?' : 'Выйти из группы?'),
        content: Text(
          chat.role == 'owner'
              ? 'Вы создатель. После выхода управление перейдёт администратору, а если их нет — самому давнему участнику.'
              : 'Переписка пропадёт с ваших устройств. Вернуться можно, только если вас снова добавят.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (await _run(() => api.removeMember(widget.chatId))) {
      // Чат исчезнет из базы событием chat.member_left; уходим к списку.
      if (mounted) context.go('/');
    }
  }

  /// Удалить группу или канал у всех: создатель — свой, администратор сервера — любой.
  Future<void> _delete(ChatRow chat, {required bool moderator}) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final ok = await confirmDeleteChat(
      context,
      channel: chat.type == 'channel',
      moderator: moderator,
      public: ref.read(chatInfoProvider(widget.chatId)).value?.publicName != null,
    );
    if (ok != true) return;
    if (await _run(() => api.deleteChat(widget.chatId, moderator: moderator))) {
      if (mounted) context.go('/');
    }
  }

  /// Публичный чат — ссылка /c/{имя} с QR-кодом; приватный — к пригласительным ссылкам.
  void _share(ChatRow chat, Chat info) {
    final api = ref.read(apiProvider);
    final name = info.publicName;
    if (name == null) {
      context.push('/chat/${Uri.encodeComponent(widget.chatId)}/info/links');
      return;
    }
    if (api == null) return;
    unawaited(
      sharePublicChat(
        context,
        origin: api.origin,
        publicName: name,
        title: chat.title.isEmpty ? 'Без названия' : chat.title,
        avatar: Avatar(title: chat.title, seed: chat.id, mediaId: chat.avatarMedia, size: 72),
      ),
    );
  }

  Future<void> _mute(ChatRow chat) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final muted = chat.mutedUntil < 0 || chat.mutedUntil > DateTime.now().millisecondsSinceEpoch;
    await _run(() => api.chatPrefs(widget.chatId, mutedUntil: muted ? 0 : -1));
  }

  @override
  Widget build(BuildContext context) {
    final chatRes = ref.watch(chatProvider(widget.chatId));
    final chat = chatRes.value;
    final session = ref.watch(sessionProvider).value;
    final t = Theme.of(context);
    if (chat == null && chatRes.isLoading) return Scaffold(appBar: AppBar());
    if (chat == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Чат недоступен')),
      );
    }
    final channel = chat.type == 'channel';
    final admin = chat.role == 'owner' || chat.role == 'admin';
    final canEditInfo = chat.hasPrivilege(ChatPrivileges.editInfo);
    final linkPrivs = ref.watch(activeSupportsProvider(ServerFeatures.linkPrivileges));
    final canAdd = channel ? admin : chat.role != 'subscriber';
    final muted = chat.mutedUntil < 0 || chat.mutedUntil > DateTime.now().millisecondsSinceEpoch;
    final links = ref.watch(activeSupportsProvider(ServerFeatures.chatLinks));
    final info = links ? ref.watch(chatInfoProvider(widget.chatId)).value : null;
    // Публичным чатом делится любой участник; приватным — тот, кто управляет ссылками.
    final canShare = info != null && (info.publicName != null || chat.hasPrivilege(ChatPrivileges.manageLinks));
    final canDelete =
        ref.watch(activeSupportsProvider(ServerFeatures.chatDelete)) &&
        (chat.role == 'owner' || (ref.watch(meProvider).value?.isAdmin ?? false));
    final members = ref.watch(membersProvider(widget.chatId));
    final list = [...(members.value?.values ?? const <Member>[])]
      ..sort((a, b) {
        int rank(Member m) => m.role == 'owner' ? 0 : (m.role == 'admin' ? 1 : 2);
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.user.title.toLowerCase().compareTo(b.user.title.toLowerCase());
      });

    return Scaffold(
      appBar: AppBar(
        title: Text(channel ? 'Канал' : 'Группа'),
        actions: [
          if (canEditInfo)
            IconButton(tooltip: 'Изменить', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(chat)),
        ],
      ),
      body: ListView(
        padding: readablePadding(context),
        children: [
          Center(
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: canEditInfo && !_avatarBusy ? () => _avatar(chat) : null,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Avatar(title: chat.title, seed: chat.id, mediaId: chat.avatarMedia, size: 104),
                  if (_avatarBusy)
                    const SizedBox.square(dimension: 104, child: CircularProgressIndicator(strokeWidth: 3)),
                  if (canEditInfo && !_avatarBusy)
                    const Positioned(right: 0, bottom: 0, child: AvatarEditBadge(radius: 16)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            chat.title.isEmpty ? 'Без названия' : chat.title,
            textAlign: TextAlign.center,
            style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            membersLabel(chat.memberCount, channel: channel),
            textAlign: TextAlign.center,
            style: TextStyle(color: t.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _ActionButton(
                  icon: muted ? Icons.notifications_off_outlined : Icons.notifications_none_rounded,
                  label: muted ? 'Вкл. звук' : 'Без звука',
                  onTap: () => _mute(chat),
                ),
              ),
              if (canAdd) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: _ActionButton(
                    icon: Icons.person_add_alt_rounded,
                    label: 'Добавить',
                    onTap: () => _add({for (final m in list) m.user.id}),
                  ),
                ),
              ],
              if (canShare) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: _ActionButton(
                    icon: Icons.share_outlined,
                    label: 'Поделиться',
                    onTap: () => _share(chat, info),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Expanded(
                child: _ActionButton(
                  icon: Icons.logout_rounded,
                  label: 'Выйти',
                  danger: true,
                  onTap: () => _leave(chat),
                ),
              ),
            ],
          ),
          if (chat.about.isNotEmpty) ...[const SizedBox(height: 12), Panel(child: SelectableText(chat.about))],
          if (links &&
              (admin ||
                  chat.hasPrivilege(ChatPrivileges.manageLinks) ||
                  chat.hasPrivilege(ChatPrivileges.approveRequests) ||
                  (chat.hasPrivilege(ChatPrivileges.banMembers) &&
                      ref.watch(activeSupportsProvider(ServerFeatures.chatBans)))))
            _ManagePanel(chatId: widget.chatId),
          SharedMediaSection(chatId: widget.chatId, title: chat.title),
          if (!channel || admin) ...[
            SectionLabel(channel ? 'Подписчики и администраторы' : 'Участники'),
            Panel(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: members.isLoading && list.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : members.hasError && list.isEmpty
                  ? ListTile(
                      title: const Text('Не удалось загрузить участников'),
                      trailing: TextButton(
                        onPressed: () => ref.invalidate(membersProvider(widget.chatId)),
                        child: const Text('Повторить'),
                      ),
                    )
                  : Column(
                      children: [
                        for (final m in list)
                          _MemberTile(
                            m: m,
                            me: m.user.id == session?.userId,
                            domain: session?.domain ?? '',
                            onTap: () => m.user.id == session?.userId && !(admin && linkPrivs)
                                ? context.push('/profile')
                                : _memberMenu(chat, m),
                          ),
                      ],
                    ),
            ),
          ],
          if (canDelete)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: Icon(Icons.delete_forever_outlined, color: t.colorScheme.error),
                  title: Text(
                    channel ? 'Удалить канал' : 'Удалить группу',
                    style: TextStyle(color: t.colorScheme.error),
                  ),
                  subtitle: chat.role == 'owner' ? null : const Text('Как администратор сервера'),
                  onTap: () => _delete(chat, moderator: chat.role != 'owner'),
                ),
              ),
            ),
          if (chat.role != 'owner' && ref.watch(activeSupportsProvider(ServerFeatures.reports)))
            Padding(
              padding: EdgeInsets.only(top: canDelete ? 0 : 12, bottom: 8),
              child: Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: Icon(Icons.flag_outlined, color: t.colorScheme.error),
                  title: Text(
                    channel ? 'Пожаловаться на канал' : 'Пожаловаться на группу',
                    style: TextStyle(color: t.colorScheme.error),
                  ),
                  onTap: () {
                    final api = ref.read(apiProvider);
                    if (api == null) return;
                    unawaited(
                      showReportSheet(
                        context,
                        api: api,
                        targetType: 'chat',
                        targetId: chat.id,
                        targetTitle: chat.title.isEmpty ? 'Без названия' : chat.title,
                        targetSubtitle: membersLabel(chat.memberCount, channel: channel),
                        avatarMedia: chat.avatarMedia,
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Управление вступлением и правами: тип чата, ссылки, заявки, блокировки.
class _ManagePanel extends ConsumerWidget {
  const _ManagePanel({required this.chatId});

  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final chat = ref.watch(chatProvider(chatId)).value;
    final info = ref.watch(chatInfoProvider(chatId)).value;
    final channel = (info?.type ?? chat?.type) == 'channel';
    final admin = chat?.isChatAdmin ?? false;
    final canLinks = chat?.hasPrivilege(ChatPrivileges.manageLinks) ?? false;
    final canRequests = chat?.hasPrivilege(ChatPrivileges.approveRequests) ?? false;
    final canBans =
        (chat?.hasPrivilege(ChatPrivileges.banMembers) ?? false) &&
        ref.watch(activeSupportsProvider(ServerFeatures.chatBans));
    if (!admin && !canLinks && !canRequests && !canBans) {
      return const SizedBox.shrink();
    }
    final requests = canRequests ? (ref.watch(joinRequestCountProvider(chatId)).value ?? 0) : 0;
    final base = '/chat/${Uri.encodeComponent(chatId)}/info';
    final type = info == null ? '' : chatAccessLabel(info);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Panel(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            if (admin)
              ListTile(
                leading: const Icon(Icons.public_rounded),
                title: Text(channel ? 'Тип канала' : 'Тип группы'),
                subtitle: type.isEmpty ? null : Text(type),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('$base/type'),
              ),
            if (canLinks)
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Пригласительные ссылки'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('$base/links'),
              ),
            if (canRequests)
              ListTile(
                leading: const Icon(Icons.how_to_reg_outlined),
                title: const Text('Заявки'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (requests > 0)
                      Badge(
                        label: Text('$requests'),
                        backgroundColor: t.colorScheme.primary,
                        textColor: t.colorScheme.onPrimary,
                      ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
                onTap: () => context.push('$base/requests'),
              ),
            if (canBans)
              ListTile(
                leading: const Icon(Icons.block_rounded),
                title: const Text('Заблокированные'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('$base/bans'),
              ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.icon, required this.label, required this.onTap, this.danger = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = danger ? t.colorScheme.error : t.colorScheme.primary;
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      onTap: onTap,
      child: Column(
        children: [
          Icon(icon, color: c),
          const SizedBox(height: 4),
          // Четыре кнопки в ряд на узком экране: подпись ужимается, а не обрезается.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, maxLines: 1, style: TextStyle(color: c, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _MemberTile extends ConsumerWidget {
  const _MemberTile({required this.m, required this.me, required this.domain, required this.onTap});

  final Member m;
  final bool me;
  final String domain;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final live = ref.watch(presenceProvider(m.user.id)).value;
    final online = !me && (live?.online ?? m.user.online);
    final status = me
        ? 'это вы'
        : m.user.isBot
        ? 'бот'
        : lastSeenLabel(online: online, lastSeen: live?.at ?? m.user.lastSeen, hidden: m.user.hidesLastSeen);
    final role = switch (m.role) {
      'owner' => 'создатель',
      'admin' => 'админ',
      _ => null,
    };
    return ListTile(
      onTap: onTap,
      leading: Avatar(title: m.user.title, seed: m.user.id, mediaId: m.user.avatarMedia, size: 42, online: online),
      title: Row(
        children: [
          Flexible(child: Text(m.user.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (m.tag.isNotEmpty) ...[
            const SizedBox(width: 6),
            Flexible(
              child: MemberTagBadge(tag: m.tag, colorHex: m.tagColor, compact: true),
            ),
          ],
        ],
      ),
      subtitle: Text(
        online ? status : '${displayAddress(m.user.address, domain)} · $status',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: online ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant),
      ),
      trailing: role == null ? null : Text(role, style: TextStyle(color: t.colorScheme.primary, fontSize: 12)),
    );
  }
}
