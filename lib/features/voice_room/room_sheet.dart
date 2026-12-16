import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/push/chat_sound.dart';
import '../../core/sync/sync_engine.dart' show AccountInfo;
import '../../widgets/avatar.dart';
import 'room.dart';

Future<void> openVoiceRoom(BuildContext context, AccountInfo account, String chatId, String title) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => _RoomSheet(account: account, chatId: chatId, title: title),
    );

class _RoomSheet extends ConsumerStatefulWidget {
  const _RoomSheet({required this.account, required this.chatId, required this.title});
  final AccountInfo account;
  final String chatId, title;
  @override
  ConsumerState<_RoomSheet> createState() => _RoomSheetState();
}

class _RoomSheetState extends ConsumerState<_RoomSheet> with WidgetsBindingObserver {
  VoiceRoom? _room;
  List<RoomMember> _preview = const [];
  String? _error;
  bool _loading = false;
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loading || _invalid) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = RoomMember.parse(await api.voiceRoomState(widget.chatId));
      if (mounted) setState(() => _preview = list);
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : 'Не удалось получить список участников.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _join() {
    if (_invalid || _loading || ref.read(sessionProvider).value?.token != widget.account.token) return;
    if (ChatSound.instance.recording) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сначала завершите текущую запись.')));
      return;
    }
    _room?.dispose();
    final room = VoiceRoom(widget.account, widget.chatId)..addListener(_changed);
    setState(() => _room = room);
    unawaited(room.join());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _invalidate() {
    if (_invalid) return;
    _invalid = true;
    _room?.leave('Чат недоступен');
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached || (Platform.isAndroid && state == AppLifecycleState.paused)) {
      _room?.leave('Вы покинули комнату при сворачивании приложения.');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _room?.dispose();
    super.dispose();
  }

  Future<void> _moderate(RoomMember target, bool kick) async {
    final room = _room;
    if (room == null) return;
    if (kick) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Исключить из комнаты?'),
          content: Text('@${target.username} сможет вернуться через 5 минут. Доступ к группе сохранится.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Исключить')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    room.moderate(target.id, kick: kick);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (_, next) {
      if (next.value?.token != widget.account.token || next.value?.id != widget.account.id) _invalidate();
    });
    ref.listen(chatProvider(widget.chatId), (_, next) {
      if (next.hasValue && next.value == null) _invalidate();
    });
    final room = _room;
    final colors = Theme.of(context).colorScheme;
    final active = room != null && !room.ended;
    final participants = active ? room.members : _preview;
    final members = ref.watch(membersProvider(widget.chatId)).value;
    final personal = ref.watch(personalProvider);
    final mutedByAdmin = room?.me?.forced == true;
    final mic = room?.micEnabled == true;
    final error = _invalid ? 'Чат недоступен' : room?.error ?? _error;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Row(
              children: [
                Expanded(child: Text('Голосовая комната', style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: active ? 'Выйти' : 'Закрыть',
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            if (_loading || room?.phase == RoomPhase.connecting || room?.phase == RoomPhase.microphone)
              const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(error, style: TextStyle(color: colors.error)),
              ),
            if (!_invalid) ...[
              if (!active && room == null && _error == null) ...[
                const Text('При входе потребуется доступ к микрофону. Вас услышат только после включения микрофона.'),
                const SizedBox(height: 8),
                Text(
                  Platform.isAndroid
                      ? 'Закрытие комнаты или сворачивание приложения завершит разговор.'
                      : 'Закрытие комнаты завершит разговор.',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
              if (active)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(switch (room.phase) {
                    RoomPhase.microphone => 'Проверяем доступ к микрофону…',
                    RoomPhase.connecting => 'Подключение…',
                    RoomPhase.live when mutedByAdmin => 'Администратор запретил вам говорить',
                    RoomPhase.live when mic => 'Микрофон включён',
                    _ => 'Микрофон выключен',
                  }),
                ),
              if (room?.ended != true && !_loading && _error == null) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'В комнате · ${participants.length} из 8',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    if (!active)
                      IconButton(onPressed: _load, tooltip: 'Обновить', icon: const Icon(Icons.refresh_rounded)),
                  ],
                ),
                for (final user in participants)
                  Builder(
                    builder: (_) {
                      final own = user.id == widget.account.userId;
                      final alias = personal[user.id]?.nickname ?? '';
                      final name = alias.isEmpty ? user.title : alias;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Avatar(
                          title: name,
                          seed: user.id,
                          mediaId: members?[user.id]?.user.avatarMedia,
                          size: 38,
                        ),
                        title: Text(own ? '$name (вы)' : name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          user.forced ? 'Запрещено говорить' : '@${user.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              user.muted || user.forced ? Icons.mic_off_rounded : Icons.mic_rounded,
                              color: user.muted || user.forced ? colors.onSurfaceVariant : colors.primary,
                              semanticLabel: user.muted || user.forced ? 'Микрофон выключен' : 'Микрофон включён',
                            ),
                            if (room?.live == true && room?.me?.mayManage(user) == true)
                              PopupMenuButton<bool>(
                                tooltip: 'Управление участником',
                                onSelected: (kick) => _moderate(user, kick),
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: false,
                                    child: Text(user.forced ? 'Разрешить говорить' : 'Запретить говорить'),
                                  ),
                                  const PopupMenuItem(value: true, child: Text('Исключить из комнаты')),
                                ],
                              ),
                          ],
                        ),
                      );
                    },
                  ),
              ],
              const SizedBox(height: 12),
              if (!active)
                if (_error != null || participants.length >= 8 || room != null)
                  OutlinedButton(
                    onPressed: _loading
                        ? null
                        : () {
                            _room?.dispose();
                            _room = null;
                            unawaited(_load());
                          },
                    child: Text(participants.length >= 8 ? 'Комната заполнена · Обновить' : 'Повторить'),
                  )
                else
                  FilledButton.icon(
                    onPressed: _loading ? null : _join,
                    icon: const Icon(Icons.headset_rounded),
                    label: const Text('Войти с выключенным микрофоном'),
                  )
              else ...[
                if (room.live)
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: room.canToggle ? room.toggleMic : null,
                          icon: Icon(mic ? Icons.mic_off_rounded : Icons.mic_rounded),
                          label: Text(mic ? 'Выключить микрофон' : 'Включить микрофон'),
                        ),
                      ),
                      if (Platform.isAndroid)
                        IconButton(
                          tooltip: room.speakerEnabled ? 'Выключить громкую связь' : 'Включить громкую связь',
                          onPressed: room.switchingSpeaker ? null : room.toggleSpeaker,
                          icon: Icon(room.speakerEnabled ? Icons.volume_up_rounded : Icons.phone_in_talk_rounded),
                        ),
                    ],
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: colors.error, foregroundColor: colors.onError),
                  onPressed: () {
                    room.leave();
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.call_end_rounded),
                  label: const Text('Выйти из комнаты'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
