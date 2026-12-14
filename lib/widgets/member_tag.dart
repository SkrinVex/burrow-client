import 'dart:convert' show jsonDecode;

import 'package:material_ui/material_ui.dart';

import '../core/api/models.dart';
import '../core/db/database.dart';

/// Палитра из 8 цветов для тегов участников в группах и каналах (#RRGGBB).
const tagColors = <String>['#2563EB', '#16A34A', '#D97706', '#DC2626', '#9333EA', '#DB2777', '#0D9488', '#4F46E5'];

final _hexColorRe = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// Разбирает #RRGGBB в [Color]; некорректная или пустая строка даёт null.
Color? parseTagColor(String? hex) {
  if (hex == null || !_hexColorRe.hasMatch(hex)) return null;
  final rgb = int.tryParse(hex.substring(1), radix: 16);
  return rgb == null ? null : Color(0xFF000000 | rgb);
}

/// Подпись привилегии участника или пригласительной ссылки на русском.
String privilegeLabel(String privilege, {bool channel = false}) => switch (privilege) {
  ChatPrivileges.deleteMessages => channel ? 'Удалять посты' : 'Удалять сообщения',
  ChatPrivileges.banMembers => channel ? 'Блокировать подписчиков' : 'Блокировать участников',
  ChatPrivileges.manageLinks => 'Управлять ссылками',
  ChatPrivileges.approveRequests => 'Принимать заявки',
  ChatPrivileges.editInfo => channel ? 'Редактировать канал' : 'Редактировать группу',
  _ => privilege,
};

/// Небольшая цветная плашка тега рядом с именем участника (как в Telegram).
class MemberTagBadge extends StatelessWidget {
  const MemberTagBadge({super.key, required this.tag, this.colorHex = '', this.compact = false});

  final String tag;
  final String colorHex;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = tag.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    final color = parseTagColor(colorHex) ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 7, vertical: compact ? 1 : 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.7),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: compact ? 10.5 : 11.5, fontWeight: FontWeight.w600, color: color, height: 1.2),
      ),
    );
  }
}

/// Выбор цвета тега из 8 предустановленных оттенков (или цвет темы по умолчанию).
class TagColorPicker extends StatelessWidget {
  const TagColorPicker({super.key, required this.selected, required this.onSelected});

  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final current = selected.trim().toUpperCase();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _ColorDot(
          color: primary,
          isDefault: true,
          selected: current.isEmpty,
          tooltip: 'Цвет темы',
          onTap: () => onSelected(''),
        ),
        for (final hex in tagColors)
          _ColorDot(
            color: parseTagColor(hex) ?? primary,
            isDefault: false,
            selected: current == hex.toUpperCase(),
            tooltip: hex,
            onTap: () => onSelected(hex),
          ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.isDefault,
    required this.selected,
    required this.tooltip,
    required this.onTap,
  });

  final Color color;
  final bool isDefault;
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDefault ? color.withValues(alpha: 0.16) : color,
            border: Border.all(
              color: selected ? t.colorScheme.onSurface : (isDefault ? color : Colors.transparent),
              width: selected ? 2.2 : 1.2,
            ),
          ),
          child: selected
              ? Icon(Icons.check_rounded, size: 16, color: isDefault ? color : Colors.white)
              : isDefault
              ? Icon(Icons.auto_awesome_rounded, size: 15, color: color)
              : null,
        ),
      ),
    );
  }
}

/// Права текущего пользователя на основе кэшированной строки [ChatRow].
extension ChatRowPrivileges on ChatRow {
  bool get isChatAdmin => role == 'owner' || role == 'admin';

  List<String> get privilegesList {
    try {
      final decoded = jsonDecode(myPrivilegesJson);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is String && item.isNotEmpty) item,
        ];
      }
    } on FormatException {
      // Игнорируем повреждённый JSON в локальном кэше.
    }
    return const [];
  }

  bool hasPrivilege(String priv) => isChatAdmin || privilegesList.contains(priv);
}
