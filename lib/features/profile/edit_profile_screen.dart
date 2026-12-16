import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import 'personal.dart';
import '../../app/server_features.dart';
import '../../core/api/models.dart';
import '../../core/api/server_features.dart';
import '../../widgets/avatar.dart';
import '../../widgets/panel.dart';
import '../../widgets/password_field.dart';
import '../../widgets/pill_switch.dart';
import '../links/share_links.dart';
import 'avatar_picker.dart';
import 'social_links.dart';

/// Мой профиль: аватарка, имя, «о себе» и приватность.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _name = TextEditingController();
  final _bio = TextEditingController();
  bool _filled = false;
  bool _busy = false;
  bool _avatarBusy = false;
  String? _error;
  final _links = GlobalKey<SocialLinksEditorState>();

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save(User me) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var savingLinks = false;
    try {
      // Соцсети: ошибки ввода подсвечены в своих строках, сохранять рано.
      final editor = _links.currentState;
      editor?.setError(null);
      if (editor != null && editor.changed && editor.hasNotFound) {
        editor.setError('Исправьте или уберите несуществующие ссылки перед сохранением');
        return;
      }
      final links = editor != null && editor.changed ? editor.collect() : null;
      if (editor != null && editor.changed && links == null) return;
      // Сначала соцсети: их сервер проверяет строже, и при отказе остальное не сохранится наполовину.
      if (links != null) {
        savingLinks = true;
        await api.setProfileLinks(links);
        savingLinks = false;
      }
      await api.updateMe(displayName: _name.text.trim(), bio: _bio.text.trim());
      ref.invalidate(meProvider);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'invalid_links' ||
          e.code == 'link_not_found' ||
          e.code == 'unsupported' ||
          (savingLinks && e.code == 'rate_limited')) {
        final msg = e.code == 'rate_limited' && e.message.isEmpty
            ? 'Слишком много попыток — подождите немного'
            : (e.message.isNotEmpty ? e.message : 'Сервер не принял ссылки');
        _links.currentState?.setError(msg);
      } else {
        setState(
          () => _error = e.code == 'rate_limited' && e.message.isEmpty
              ? 'Слишком много попыток — подождите немного'
              : e.message,
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Нет связи с сервером');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _avatar(User me) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final remove = await askAvatarAction(context, hasPhoto: me.avatarMedia != null);
    if (remove == null || !mounted) return;
    setState(() => _avatarBusy = true);
    try {
      if (remove) {
        await api.updateMe(avatarMedia: '');
      } else {
        final id = await pickAvatar(context, api);
        if (id == null) return;
        await api.updateMe(avatarMedia: id);
      }
      ref.invalidate(meProvider);
    } catch (e) {
      if (mounted) _snack(avatarError(e));
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<void> _privacy(User me, Privacy p) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    try {
      await api.updateMe(privacy: p);
      ref.invalidate(meProvider);
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } catch (_) {
      if (mounted) _snack('Нет связи с сервером');
    }
  }

  @override
  Widget build(BuildContext context) {
    final res = ref.watch(meProvider);
    final session = ref.watch(sessionProvider).value;
    final t = Theme.of(context);
    final me = res.value;
    if (me != null && !_filled) {
      _filled = true;
      _name.text = me.displayName;
      _bio.text = me.bio;
    }
    final privacy = me?.privacy ?? const Privacy();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Профиль'),
        actions: [
          if (me != null && session != null)
            IconButton(
              tooltip: 'Поделиться профилем',
              onPressed: () => shareProfile(context, me, session),
              icon: const Icon(Icons.share_outlined),
            ),
          if (me != null) TextButton(onPressed: _busy ? null : () => _save(me), child: const Text('Сохранить')),
          const SizedBox(width: 8),
        ],
      ),
      body: me == null
          ? Center(
              child: res.hasError
                  ? OutlinedButton(onPressed: () => ref.invalidate(meProvider), child: const Text('Повторить'))
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: readablePadding(context),
              children: [
                Center(
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _avatarBusy ? null : () => _avatar(me),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Avatar(title: me.title, seed: me.id, mediaId: me.avatarMedia, size: 112),
                        if (_avatarBusy)
                          const SizedBox.square(dimension: 112, child: CircularProgressIndicator(strokeWidth: 3)),
                        const Positioned(right: 0, bottom: 0, child: AvatarEditBadge()),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    '@${session?.username}:${session?.domain}',
                    style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 16),
                Panel(
                  child: Column(
                    children: [
                      TextField(
                        controller: _name,
                        maxLength: 64,
                        decoration: const InputDecoration(labelText: 'Имя'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _bio,
                        maxLength: 300,
                        minLines: 1,
                        maxLines: 4,
                        decoration: InputDecoration(
                          labelText: 'О себе',
                          hintText: 'Пара слов о вас',
                          errorText: _error,
                        ),
                      ),
                    ],
                  ),
                ),
                if (ref.watch(activeSupportsProvider(ServerFeatures.profileLinks))) ...[
                  const SectionLabel('Соцсети и сайт'),
                  Panel(
                    child: SocialLinksEditor(
                      key: _links,
                      initial: me.links,
                      api: ref.watch(apiProvider),
                      verifySupported: ref.watch(activeSupportsProvider(ServerFeatures.profileLinksVerify)),
                    ),
                  ),
                ],
                if (ref.watch(activeSupportsProvider(ServerFeatures.personalPrivacy))) ...[
                  const SectionLabel('Приватность'),
                  const PrivacyPanel(),
                ] else ...[
                  const SectionLabel('Кто видит, когда я был в сети'),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PillSwitch<String>(
                          options: const [('everyone', 'Все'), ('nobody', 'Никто')],
                          value: privacy.lastSeen,
                          onChanged: (v) => _privacy(me, Privacy(lastSeen: v, groups: privacy.groups)),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          privacy.lastSeen == 'nobody'
                              ? 'Собеседники увидят «был(а) недавно» вместо точного времени и не узнают, что вы в сети.'
                              : 'Собеседники видят «в сети» и когда вы заходили.',
                          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SectionLabel('Кто может добавлять меня в группы'),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PillSwitch<String>(
                          options: const [('everyone', 'Все'), ('contacts', 'Знакомые')],
                          value: privacy.groups,
                          onChanged: (v) => _privacy(me, Privacy(lastSeen: privacy.lastSeen, groups: v)),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Знакомые — те, с кем у вас есть личный чат. Из любой группы можно выйти.',
                          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
                const SectionLabel('Безопасность'),
                Panel(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: const Icon(Icons.password_rounded),
                    title: const Text('Сменить пароль'),
                    subtitle: const Text('Остальные устройства выйдут из аккаунта'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => showDialog<void>(context: context, builder: (_) => const ChangePasswordDialog()),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Смена своего пароля: старый, новый, повтор.
class ChangePasswordDialog extends ConsumerStatefulWidget {
  const ChangePasswordDialog({super.key});

  @override
  ConsumerState<ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends ConsumerState<ChangePasswordDialog> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_old, _new, _repeat]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_new.text.length < 8) return setState(() => _error = 'Новый пароль — не короче 8 символов');
    if (_new.text != _repeat.text) return setState(() => _error = 'Пароли не совпадают');
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.changePassword(_old.text, _new.text);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('Пароль изменён. Другие устройства вышли из аккаунта.')));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Сменить пароль'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PasswordField(controller: _old, label: 'Текущий пароль', autofocus: true),
            const SizedBox(height: 12),
            PasswordField(controller: _new, label: 'Новый пароль', strength: true, helperText: 'Не короче 8 символов'),
            const SizedBox(height: 12),
            PasswordField(
              controller: _repeat,
              label: 'Ещё раз',
              errorText: _error,
              onSubmitted: (_) => _busy ? null : _save(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Сменить')),
      ],
    );
  }
}
