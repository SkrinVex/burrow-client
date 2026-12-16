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
import 'activity.dart';
import 'background.dart';
import '../../core/push/notifications.dart';

final roomFactoryProvider = Provider<VoiceRoom Function(AccountInfo, String)>(
  (ref) =>
      (account, id) => VoiceRoom(account, id),
);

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

class _RoomSheetState extends ConsumerState<_RoomSheet> {
  VoiceRoom? _room;
  List<RoomMember> _preview = const [];
  String? _error;
  bool _loading = false;
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    final current = ref.read(roomSessionProvider(widget.chatId)).current;
    if (current != null && !current.ended && current.account.token == widget.account.token) {
      _room = current..addListener(_changed);
    } else {
      unawaited(_load());
    }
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

  Future<void> _join() async {
    if (_invalid || _loading || ref.read(sessionProvider).value?.token != widget.account.token) return;
    if (Platform.isAndroid) {
      setState(() => _loading = true);
      try {
        await Notifications.requestPermission();
      } catch (_) {}
      if (!mounted) return;
      setState(() => _loading = false);
      if (ModalRoute.of(context)?.isCurrent != true ||
          _invalid ||
          ref.read(sessionProvider).value?.token != widget.account.token) {
        return;
      }
    }
    if (ChatSound.instance.recording) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сначала завершите текущую запись.')));
      return;
    }
    _room?.removeListener(_changed);
    final room = ref.read(roomFactoryProvider)(widget.account, widget.chatId)..addListener(_changed);
    ref.read(roomSessionProvider(widget.chatId)).replace(room, title: widget.title);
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
  void dispose() {
    _room?.removeListener(_changed);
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
    ref.watch(roomSessionProvider(widget.chatId));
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Row(
                    children: [
                      Expanded(child: Text('Голосовая комната', style: Theme.of(context).textTheme.titleLarge)),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        tooltip: active ? 'Свернуть' : 'Закрыть',
                        icon: Icon(active ? Icons.keyboard_arrow_down_rounded : Icons.close_rounded),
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
                      const Text(
                        'При входе потребуется доступ к микрофону. Вас услышат только после включения микрофона.',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        Platform.isAndroid
                            ? 'Сверните панель, чтобы писать в чат. В фоне микрофоном и выходом можно управлять из уведомления.'
                            : 'Сверните панель, чтобы писать в чат. Выход из чата завершит разговор.',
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
                          RoomPhase.live when mic && room.me?.gain == 0 => 'Громкость голоса на нуле. Вас не слышно',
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
                      const SizedBox(height: 8),
                      for (final user in participants)
                        Builder(
                          key: ValueKey(user.id),
                          builder: (_) {
                            final own = user.id == widget.account.userId;
                            final alias = personal[user.id]?.nickname ?? '';
                            final name = alias.isEmpty ? user.title : alias;
                            return VoiceTile(
                              user: user,
                              name: name,
                              own: own,
                              room: room,
                              avatar: members?[user.id]?.user.avatarMedia,
                              moderate: (kick) => _moderate(user, kick),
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
                                  _room?.removeListener(_changed);
                                  ref.read(roomSessionProvider(widget.chatId)).replace(null);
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
                        ),
                  ],
                ],
              ),
            ),
            if (active && !_invalid)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    if (room.live) ...[
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: room.canToggle ? room.toggleMic : null,
                          icon: Icon(mic ? Icons.mic_off_rounded : Icons.mic_rounded),
                          label: Text(
                            mic ? 'Выключить микрофон' : 'Включить микрофон',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (Platform.isAndroid)
                        IconButton(
                          tooltip: room.speakerEnabled ? 'Выключить громкую связь' : 'Включить громкую связь',
                          onPressed: room.switchingSpeaker ? null : room.toggleSpeaker,
                          icon: Icon(room.speakerEnabled ? Icons.volume_up_rounded : Icons.phone_in_talk_rounded),
                        ),
                    ] else
                      const Spacer(),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Выйти из комнаты',
                      style: IconButton.styleFrom(backgroundColor: colors.error, foregroundColor: colors.onError),
                      onPressed: () {
                        room.leave();
                        Navigator.pop(context);
                      },
                      icon: const Icon(Icons.call_end_rounded),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class VoiceTile extends StatefulWidget {
  const VoiceTile({
    super.key,
    required this.user,
    required this.name,
    required this.own,
    required this.room,
    required this.moderate,
    this.avatar,
  });
  final RoomMember user;
  final String name;
  final String? avatar;
  final bool own;
  final VoiceRoom? room;
  final ValueChanged<bool> moderate;
  @override
  State<VoiceTile> createState() => _VoiceTileState();
}

class _VoiceTileState extends State<VoiceTile> {
  bool expanded = false;
  double? drag;

  @override
  Widget build(BuildContext context) {
    final user = widget.user, room = widget.room;
    final live = room != null && room.live;
    final t = Theme.of(context);
    final c = t.colorScheme;
    final own = widget.own;
    final muted = user.muted || user.forced || user.gain == 0;
    final volume = drag?.round() ?? room?.volume(user) ?? 100;
    final adjustable = live && user.slot >= 0 && (room.me?.slot ?? -1) >= 0;
    final label = own ? 'Мой голос для других' : 'Громкость для меня';
    final manage = live && room.me?.mayManage(user) == true;
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 130);
    Widget portrait(double level) {
      final speaking = level > 0 && !muted;
      return Stack(
        alignment: Alignment.center,
        children: [
          AnimatedContainer(
            duration: duration,
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: speaking ? c.primary.withValues(alpha: .1 + level * .16) : Colors.transparent,
              border: Border.all(color: speaking ? c.primary : Colors.transparent, width: 1 + level * 3),
            ),
            child: Center(
              child: Avatar(title: widget.name, seed: user.id, mediaId: widget.avatar, size: 42),
            ),
          ),
          if (speaking)
            Positioned(
              bottom: 0,
              right: 0,
              child: Semantics(
                label: 'Говорит',
                child: Container(
                  width: 24,
                  height: 21,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.primary,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.surface, width: 1.5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final h in [7, 12, 9])
                        AnimatedContainer(
                          duration: duration,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          width: 2.5,
                          height: 3 + h * level,
                          decoration: BoxDecoration(color: c.onPrimary, borderRadius: BorderRadius.circular(3)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    }

    void toggle() => setState(() => expanded = !expanded);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: expanded ? c.surfaceContainerHigh : c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            InkWell(
              onTap: adjustable ? toggle : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 9, 4, 9),
                child: Row(
                  children: [
                    if (live)
                      ValueListenableBuilder<Map<String, double>>(
                        valueListenable: room.levels,
                        builder: (_, values, _) => portrait(values[user.id] ?? 0),
                      )
                    else
                      portrait(0),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            own ? '${widget.name} (вы)' : widget.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Icon(
                                muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                                size: 15,
                                color: muted ? c.onSurfaceVariant : c.primary,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  user.forced
                                      ? 'Запрещено говорить'
                                      : user.role == 'owner'
                                      ? 'Создатель'
                                      : user.role == 'admin'
                                      ? 'Администратор'
                                      : '@${user.username}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (adjustable)
                      IconButton(
                        tooltip: '$label · $volume%',
                        onPressed: toggle,
                        icon: Icon(
                          own
                              ? Icons.tune_rounded
                              : volume == 0
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          color: expanded ? c.primary : c.onSurfaceVariant,
                        ),
                      ),
                    if (manage)
                      PopupMenuButton<bool>(
                        tooltip: 'Управление участником',
                        onSelected: widget.moderate,
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: false,
                            child: Text(user.forced ? 'Разрешить говорить' : 'Запретить говорить'),
                          ),
                          PopupMenuItem(
                            value: true,
                            child: Text('Исключить из комнаты', style: TextStyle(color: c.error)),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            if (expanded && adjustable)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(label, style: t.textTheme.bodyMedium)),
                        Text('$volume%', style: t.textTheme.titleSmall?.copyWith(color: c.primary)),
                      ],
                    ),
                    Slider(
                      min: 0,
                      max: own ? 100 : 150,
                      divisions: own ? 20 : 30,
                      value: volume.toDouble(),
                      semanticFormatterCallback: (v) => '$label ${v.round()}%',
                      onChanged: (v) {
                        setState(() => drag = v);
                        if (!own) room.setVolume(user, v.round());
                      },
                      onChangeEnd: (v) {
                        setState(() => drag = null);
                        if (own) room.setVolume(user, v.round());
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Экран группы и панель держат одну сессию. Когда оба закрыты,
/// autoDispose останавливает WebRTC и освобождает микрофон.
final roomSessionProvider = Provider.autoDispose.family<RoomSession, String>((ref, chatId) {
  final holder = RoomSession();
  ref.listen(sessionProvider, (_, next) {
    final room = holder.current;
    if (room != null && next.value?.token != room.account.token) room.leave('Сеанс завершён');
  });
  ref.listen(chatProvider(chatId), (_, next) {
    if (next.hasValue && next.value == null) holder.current?.leave('Чат недоступен');
  });
  ref.onDispose(holder.dispose);
  return holder;
});

class RoomSession extends ChangeNotifier {
  VoiceRoom? current;
  RoomControls? _controls;
  void replace(VoiceRoom? next, {String title = ""}) {
    _controls?.dispose();
    current?.removeListener(notifyListeners);
    current?.dispose();
    current = next;
    _controls = next == null ? null : RoomControls(next, title);
    current?.addListener(notifyListeners);
    notifyListeners();
  }

  @override
  void dispose() {
    _controls?.dispose();
    current?.removeListener(notifyListeners);
    current?.dispose();
    super.dispose();
  }
}

class VoiceDock extends ConsumerWidget {
  const VoiceDock(this.chatId, {super.key, required this.onOpen});
  final String chatId;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(roomSessionProvider(chatId));
    final t = Theme.of(context);
    final c = t.colorScheme;
    return ListenableBuilder(
      listenable: session,
      builder: (_, _) {
        final room = session.current;
        if (room == null || (room.ended && room.error == null)) return VoiceActivity(chatId, onJoin: onOpen);
        if (room.ended) {
          return Material(
            color: c.errorContainer,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(room.error!, style: t.textTheme.bodySmall?.copyWith(color: c.onErrorContainer)),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  onPressed: () => session.replace(null),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          );
        }
        return Material(
          color: c.primaryContainer,
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: onOpen,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 2, 8),
                    child: Row(
                      children: [
                        Icon(Icons.keyboard_arrow_up_rounded, color: c.onPrimaryContainer),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                room.live ? 'В комнате · ${room.members.length}' : 'Подключение…',
                                style: t.textTheme.titleSmall?.copyWith(color: c.onPrimaryContainer),
                              ),
                              ValueListenableBuilder<Map<String, double>>(
                                valueListenable: room.levels,
                                builder: (_, levels, _) {
                                  final speaking = room.members
                                      .where((m) => levels.containsKey(m.id) && m.id != room.account.userId)
                                      .map((m) => m.title)
                                      .join(', ');
                                  return Text(
                                    speaking.isEmpty
                                        ? (room.me?.forced == true
                                              ? 'Микрофон заблокирован'
                                              : room.micEnabled && room.me?.gain != 0
                                              ? 'Микрофон включён'
                                              : 'Вас не слышно')
                                        : speaking,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.textTheme.bodySmall?.copyWith(color: c.onPrimaryContainer),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: room.micEnabled ? 'Выключить микрофон' : 'Включить микрофон',
                onPressed: room.canToggle ? room.toggleMic : null,
                color: c.onPrimaryContainer,
                icon: Icon(room.micEnabled ? Icons.mic_rounded : Icons.mic_off_rounded),
              ),
              IconButton.filled(
                tooltip: 'Выйти из комнаты',
                style: IconButton.styleFrom(backgroundColor: c.error, foregroundColor: c.onError),
                onPressed: () => room.leave(),
                icon: const Icon(Icons.call_end_rounded),
              ),
              const SizedBox(width: 6),
            ],
          ),
        );
      },
    );
  }
}
