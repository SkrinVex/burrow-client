import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/text/mentions.dart';
import '../../widgets/avatar.dart';

/// Выбор людей по @имени: каждое имя проверяется на сервере, найденные — чипами.
/// Подсказки — собеседники из личных чатов.
class PeoplePicker extends ConsumerStatefulWidget {
  const PeoplePicker({super.key, required this.selected, required this.onChanged, this.exclude = const {}});

  final List<User> selected;
  final ValueChanged<List<User>> onChanged;

  /// Кого не предлагать (уже в группе).
  final Set<String> exclude;

  @override
  ConsumerState<PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends ConsumerState<PeoplePicker> {
  final _input = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _add([String? address]) async {
    final raw = (address ?? _input.text).trim();
    if (raw.isEmpty) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final u = await api.user(raw.startsWith('@') ? raw : '@$raw');
      final me = ref.read(sessionProvider).value?.userId;
      if (u.id == me) {
        setState(() => _error = 'Себя добавлять не нужно — вы уже здесь');
      } else if (widget.exclude.contains(u.id)) {
        setState(() => _error = '${u.title} уже здесь');
      } else if (!widget.selected.any((s) => s.id == u.id)) {
        widget.onChanged([...widget.selected, u]);
        _input.clear();
      } else {
        _input.clear();
      }
    } on ApiException catch (e) {
      setState(
        () => _error = e.code == 'not_found'
            ? 'Такого пользователя нет'
            : e.code == 'federation_disabled'
            ? 'Пользователи других серверов пока недоступны'
            : e.message,
      );
    } catch (_) {
      setState(() => _error = 'Нет связи с сервером');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final domain = ref.watch(sessionProvider).value?.domain ?? '';
    final chosen = {for (final u in widget.selected) u.id};
    final contacts = [
      for (final c in ref.watch(chatsProvider).value ?? const [])
        if (c.type == 'direct' &&
            c.peerId != null &&
            !chosen.contains(c.peerId) &&
            !widget.exclude.contains(c.peerId) &&
            c.peerAddress != null)
          c,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _input,
          autocorrect: false,
          onSubmitted: (_) => _add(),
          decoration: InputDecoration(
            labelText: 'Добавить по имени',
            hintText: '@alice',
            prefixIcon: const Icon(Icons.person_add_alt_rounded),
            errorText: _error,
            suffixIcon: _busy
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : IconButton(icon: const Icon(Icons.add_rounded), onPressed: _add),
          ),
        ),
        if (widget.selected.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final u in widget.selected)
                InputChip(
                  avatar: Avatar(title: u.title, seed: u.id, mediaId: u.avatarMedia, size: 24),
                  label: Text(u.title),
                  onDeleted: () => widget.onChanged([...widget.selected]..removeWhere((s) => s.id == u.id)),
                ),
            ],
          ),
        ],
        if (contacts.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final c in contacts.take(30))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Avatar(title: c.peerName ?? '?', seed: c.peerId, mediaId: c.peerAvatar, size: 40),
              title: Text(c.peerName ?? c.peerAddress!),
              subtitle: Text(displayAddress(c.peerAddress!, domain)),
              trailing: const Icon(Icons.add_circle_outline_rounded),
              onTap: () => _add(c.peerAddress),
            ),
        ],
      ],
    );
  }
}
