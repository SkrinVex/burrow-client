import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/database.dart';
import '../../widgets/avatar.dart';

/// Что выбрали в меню чата.
sealed class ChatAction {
  const ChatAction();
}

class ChangeWallpaper extends ChatAction {
  const ChangeWallpaper();
}

class OpenInfo extends ChatAction {
  const OpenInfo();
}

/// Без звука до [until] (мс); -1 — навсегда, 0 — включить звук.
class Mute extends ChatAction {
  const Mute(this.until);
  final int until;
}

class TogglePin extends ChatAction {
  const TogglePin();
}

class Leave extends ChatAction {
  const Leave();
}

class ReportChat extends ChatAction {
  const ReportChat();
}

/// Меню чата снизу, как в Telegram: шапка с чатом, крупные быстрые действия и список.
Future<ChatAction?> showChatMenu(
  BuildContext context, {
  required ChatRow chat,
  required String title,
  required String subtitle,
  String? address,
  bool canReport = false,
}) => showModalBottomSheet<ChatAction>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _ChatMenu(chat: chat, title: title, subtitle: subtitle, address: address, canReport: canReport),
);

class _ChatMenu extends StatefulWidget {
  const _ChatMenu({
    required this.chat,
    required this.title,
    required this.subtitle,
    this.address,
    this.canReport = false,
  });

  final ChatRow chat;
  final String title;
  final String subtitle;
  final String? address;
  final bool canReport;

  @override
  State<_ChatMenu> createState() => _ChatMenuState();
}

class _ChatMenuState extends State<_ChatMenu> {
  bool _muteOptions = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = widget.chat;
    final muted = c.mutedUntil > DateTime.now().millisecondsSinceEpoch || c.mutedUntil == -1;
    final group = c.type == 'group' || c.type == 'channel';
    final infoLabel = switch (c.type) {
      'direct' => 'Профиль',
      'channel' => 'О канале',
      _ => 'О группе',
    };
    void done(ChatAction a) => Navigator.pop(context, a);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Avatar(title: widget.title, seed: c.peerId ?? c.id, mediaId: c.avatarMedia ?? c.peerAvatar, size: 52),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _Quick(
                  icon: c.type == 'direct' ? Icons.person_outline_rounded : Icons.info_outline_rounded,
                  label: infoLabel,
                  onTap: () => done(const OpenInfo()),
                ),
                const SizedBox(width: 8),
                _Quick(
                  icon: muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
                  label: muted ? 'Включить звук' : 'Без звука',
                  selected: _muteOptions,
                  onTap: muted ? () => done(const Mute(0)) : () => setState(() => _muteOptions = !_muteOptions),
                ),
                const SizedBox(width: 8),
                _Quick(
                  icon: c.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  label: c.pinned ? 'Открепить' : 'Закрепить',
                  onTap: () => done(const TogglePin()),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: !_muteOptions
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (label, d) in const [
                            ('На 1 час', Duration(hours: 1)),
                            ('На 8 часов', Duration(hours: 8)),
                            ('На 2 дня', Duration(days: 2)),
                          ])
                            ActionChip(
                              avatar: const Icon(Icons.schedule_rounded, size: 18),
                              label: Text(label),
                              onPressed: () => done(Mute(DateTime.now().add(d).millisecondsSinceEpoch)),
                            ),
                          ActionChip(
                            avatar: const Icon(Icons.all_inclusive_rounded, size: 18),
                            label: const Text('Навсегда'),
                            onPressed: () => done(const Mute(-1)),
                          ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            Material(
              color: t.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.wallpaper_rounded),
                    title: const Text('Фон чата'),
                    onTap: () => done(const ChangeWallpaper()),
                  ),
                  if (widget.address != null)
                    ListTile(
                      leading: const Icon(Icons.alternate_email_rounded),
                      title: const Text('Скопировать адрес'),
                      subtitle: Text(widget.address!),
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: widget.address!));
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Адрес скопирован')));
                      },
                    ),
                  if (widget.canReport)
                    ListTile(
                      leading: Icon(Icons.flag_outlined, color: t.colorScheme.error),
                      title: Text('Пожаловаться', style: TextStyle(color: t.colorScheme.error)),
                      onTap: () => done(const ReportChat()),
                    ),
                  if (group)
                    ListTile(
                      leading: Icon(Icons.logout_rounded, color: t.colorScheme.error),
                      title: Text(
                        c.type == 'channel' ? 'Покинуть канал' : 'Выйти из группы',
                        style: TextStyle(color: t.colorScheme.error),
                      ),
                      onTap: () => done(const Leave()),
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

class _Quick extends StatelessWidget {
  const _Quick({required this.icon, required this.label, required this.onTap, this.selected = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Expanded(
      child: Material(
        color: selected ? t.colorScheme.primary.withValues(alpha: 0.18) : t.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
            child: Column(
              children: [
                Icon(icon, color: t.colorScheme.primary),
                const SizedBox(height: 6),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.labelMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
