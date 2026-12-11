import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Нижний лист со ссылкой на чат: адрес целиком и «Скопировать».
/// Те же параметры, что у общего листа «Поделиться», — его можно подставить сюда без правок вызовов.
Future<void> showChatLinkSheet(BuildContext context, {required String url, required String title, String? subtitle}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ChatLinkSheet(url: url, title: title, subtitle: subtitle),
    );

class ChatLinkSheet extends StatelessWidget {
  const ChatLinkSheet({super.key, required this.url, required this.title, this.subtitle});

  final String url;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: t.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(url, style: TextStyle(color: t.colorScheme.primary)),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await Clipboard.setData(ClipboardData(text: url));
                if (context.mounted) Navigator.pop(context);
                messenger.showSnackBar(const SnackBar(content: Text('Ссылка скопирована')));
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Скопировать ссылку'),
            ),
          ],
        ),
      ),
    );
  }
}
