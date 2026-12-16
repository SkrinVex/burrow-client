import 'package:material_ui/material_ui.dart';

/// Быстрые реакции сверху в меню сообщения (включая «👌»).
const quickReactions = ['👍', '❤️', '🔥', '😂', '👌', '😮', '😢'];

/// Полный набор реакций для раскрывающейся сетки в меню сообщения.
const allReactions = <String>[
  '👍',
  '👎',
  '👌',
  '👏',
  '🙏',
  '🤝',
  '✌️',
  '🤞',
  '🤙',
  '💪',
  '🫡',
  '🫶',
  '👀',
  '💯',
  '❤️',
  '🧡',
  '🔥',
  '😂',
  '🤣',
  '😊',
  '🥰',
  '😍',
  '🤩',
  '😎',
  '🤔',
  '🤨',
  '😮',
  '😱',
  '😢',
  '😭',
  '😤',
  '😡',
  '🤬',
  '🤯',
  '🥳',
  '😴',
  '🤮',
  '🤡',
  '💀',
  '👻',
  '💩',
  '🙈',
  '🎉',
  '🏆',
  '⚡',
  '✨',
  '⭐',
  '💥',
  '💔',
  '❤️‍🔥',
  '✅',
  '❌',
  '❓',
  '❗',
  '💡',
  '🚀',
  '☕',
  '🍻',
  '🎵',
  '👑',
];

/// Строка быстрых реакций с кнопкой раскрытия полной сетки.
class ReactionPickerBar extends StatelessWidget {
  const ReactionPickerBar({
    super.key,
    required this.selected,
    this.recent = const [],
    required this.expanded,
    required this.onToggleExpand,
    required this.onPick,
  });

  final List<String> recent;
  final Set<String> selected;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    Widget button(String emoji) {
      final own = selected.contains(emoji);
      return IconButton(
        isSelected: own,
        style: IconButton.styleFrom(minimumSize: const Size(44, 44), backgroundColor: own ? cs.primaryContainer : null),
        onPressed: () => onPick(emoji),
        icon: Text(emoji, style: const TextStyle(fontSize: 23)),
      );
    }

    if (!expanded) {
      final strip = {
        ...recent,
        ...quickReactions,
        for (final e in selected)
          if (!quickReactions.contains(e)) e,
      };
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [for (final e in strip) button(e)]),
              ),
            ),
            IconButton(
              tooltip: 'Больше реакций',
              onPressed: onToggleExpand,
              icon: const Icon(Icons.expand_more_rounded),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(width: 4),
              Text('Реакции', style: Theme.of(context).textTheme.labelLarge),
              const Spacer(),
              IconButton(
                tooltip: 'Свернуть реакции',
                onPressed: onToggleExpand,
                icon: const Icon(Icons.expand_less_rounded),
              ),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: SingleChildScrollView(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final e in {...recent, ...allReactions}) button(e),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
