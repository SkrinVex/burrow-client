import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../widgets/panel.dart';

/// Страницы и контакты администратора сервера [apiBase]. Сначала отдаёт то, что
/// сохранено с прошлого раза (работает без сети), затем свежее с сервера.
final aboutProvider = StreamProvider.autoDispose.family<ServerAbout?, String>((ref, apiBase) async* {
  final file = await _cacheFile(apiBase);
  ServerAbout? cached;
  try {
    if (await file.exists()) {
      cached = ServerAbout.fromJson(jsonDecode(await file.readAsString()) as Map<String, dynamic>);
      yield cached;
    }
  } catch (_) {}
  try {
    final fresh = await ApiClient(apiBase: apiBase).about();
    await file.writeAsString(jsonEncode(fresh.toJson())).catchError((_) => file);
    yield fresh;
  } on ApiException {
    if (cached == null) yield null;
  }
}, retry: (_, _) => null);

Future<File> _cacheFile(String apiBase) async {
  final dir = await getApplicationSupportDirectory();
  final name = base64Url.encode(utf8.encode(apiBase)).replaceAll('=', '');
  return File('${dir.path}/about-$name.json');
}

/// Адрес сайта сервера по адресу его API.
String originOf(String apiBase) => apiBase.replaceFirst(RegExp(r'/api/v1/?$'), '');

Future<void> openLink(BuildContext context, String url) async {
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Не удалось открыть $url')));
  }
}

IconData contactIcon(String kind) => switch (kind) {
  'burrow' => Icons.chat_bubble_outline_rounded,
  'telegram' => Icons.send_rounded,
  'email' => Icons.alternate_email_rounded,
  'phone' => Icons.call_outlined,
  'link' => Icons.link_rounded,
  _ => Icons.info_outline_rounded,
};

String contactKindTitle(String kind) => switch (kind) {
  'burrow' => 'Burrow',
  'telegram' => 'Telegram',
  'email' => 'Почта',
  'phone' => 'Телефон',
  'link' => 'Сайт',
  _ => 'Текст',
};

/// Внешняя ссылка контакта; null — только скопировать (или написать в Burrow).
String? contactUrl(ServerContact c) => switch (c.kind) {
  'telegram' => 'https://t.me/${c.value.replaceFirst('@', '')}',
  'email' => 'mailto:${c.value}',
  'phone' => 'tel:${c.value.replaceAll(RegExp(r'[^+0-9]'), '')}',
  'link' => c.value,
  _ => null,
};

/// Список контактов: нажать — написать или открыть, кнопка справа — скопировать.
/// [canWrite] — человек вошёл на этот сервер, и Burrow-контакту можно написать прямо здесь.
class ContactsList extends ConsumerWidget {
  const ContactsList({super.key, required this.contacts, this.canWrite = false});

  final List<ServerContact> contacts;
  final bool canWrite;

  Future<void> _tap(BuildContext context, WidgetRef ref, ServerContact c) async {
    final url = contactUrl(c);
    if (url != null) return openLink(context, url);
    final api = ref.read(apiProvider);
    if (c.kind == 'burrow' && canWrite && api != null) {
      try {
        final chat = await api.openDirect(c.value);
        if (context.mounted) await context.push('/chat/${chat.id}');
      } on ApiException catch (e) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    _copy(context, c.value);
  }

  void _copy(BuildContext context, String v) {
    Clipboard.setData(ClipboardData(text: v));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Скопировано')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    return Column(
      children: [
        for (final c in contacts)
          ListTile(
            leading: CircleAvatar(
              backgroundColor: t.colorScheme.primary.withValues(alpha: 0.14),
              foregroundColor: t.colorScheme.primary,
              child: Icon(contactIcon(c.kind), size: 20),
            ),
            title: Text(c.value),
            subtitle: Text(c.label.isNotEmpty ? c.label : contactKindTitle(c.kind)),
            onTap: () => _tap(context, ref, c),
            trailing: IconButton(
              tooltip: 'Скопировать',
              icon: const Icon(Icons.copy_rounded, size: 20),
              onPressed: () => _copy(context, c.value),
            ),
          ),
      ],
    );
  }
}

/// «Помощь» на экране входа: контакты администратора и страницы сервера —
/// для того, кто забыл пароль и войти не может.
Future<void> showServerHelp(BuildContext context, ServerInfo server) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _ServerHelpSheet(server: server),
);

class _ServerHelpSheet extends ConsumerWidget {
  const _ServerHelpSheet({required this.server});

  final ServerInfo server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final about = ref.watch(aboutProvider(server.api));
    final data = about.value;
    final origin = originOf(server.api);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text('Помощь', style: t.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              'Пароль и доступ к аккаунту восстанавливает администратор сервера ${server.server}. '
              'Напишите ему — он выдаст код для «Забыли пароль?».',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
            const SectionLabel('Связаться с администратором'),
            if (about.isLoading && data == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (data == null || data.contacts.isEmpty)
              Panel(
                child: Text(
                  data == null
                      ? 'Не удалось связаться с сервером. Проверьте интернет и попробуйте ещё раз.'
                      : 'Администратор пока не оставил контактов.',
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                ),
              )
            else
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ContactsList(contacts: data.contacts),
              ),
            if (data != null && data.pages.isNotEmpty) ...[
              const SectionLabel('Страницы сервера'),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: PagesList(pages: data.pages, origin: origin),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

IconData pageIcon(String slug) => switch (slug) {
  'contacts' => Icons.support_agent_rounded,
  'help' => Icons.menu_book_outlined,
  'privacy' => Icons.privacy_tip_outlined,
  _ => Icons.article_outlined,
};

/// Страницы сервера; открываются в браузере.
class PagesList extends StatelessWidget {
  const PagesList({super.key, required this.pages, required this.origin, this.skip = const {}});

  final List<ServerPage> pages;
  final String origin;
  final Set<String> skip;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final p in pages)
          if (!skip.contains(p.slug))
            ListTile(
              leading: Icon(pageIcon(p.slug)),
              title: Text(p.title),
              trailing: const Icon(Icons.open_in_new_rounded, size: 20),
              onTap: () => openLink(context, '$origin${p.url}'),
            ),
      ],
    );
  }
}
