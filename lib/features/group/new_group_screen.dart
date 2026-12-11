import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../widgets/panel.dart';
import 'people_picker.dart';

/// Новая группа или канал: название и кого позвать.
class NewGroupScreen extends ConsumerStatefulWidget {
  const NewGroupScreen({super.key, this.channel = false});

  final bool channel;

  @override
  ConsumerState<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends ConsumerState<NewGroupScreen> {
  final _title = TextEditingController();
  final _about = TextEditingController();
  var _people = <User>[];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Придумайте название');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final chat = await api.createGroup(
        _title.text.trim(),
        [for (final u in _people) u.address],
        channel: widget.channel,
        about: _about.text.trim(),
      );
      if (mounted) context.pushReplacement('/chat/${chat.id}');
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Нет связи с сервером');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final what = widget.channel ? 'канал' : 'группу';
    return Scaffold(
      appBar: AppBar(title: Text(widget.channel ? 'Новый канал' : 'Новая группа')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 32),
        children: [
          Panel(
            child: Column(
              children: [
                TextField(
                  controller: _title,
                  autofocus: true,
                  maxLength: 128,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(labelText: 'Название', errorText: _error),
                ),
                TextField(
                  controller: _about,
                  maxLength: 1024,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Описание (необязательно)'),
                ),
              ],
            ),
          ),
          SectionLabel(widget.channel ? 'Подписчики' : 'Участники'),
          Panel(
            child: PeoplePicker(selected: _people, onChanged: (v) => setState(() => _people = v)),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              widget.channel
                  ? 'В канале пишут только администраторы, подписчики читают и ставят реакции.'
                  : 'Позвать людей можно и потом. Участники группы тоже могут звать своих знакомых.',
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(onPressed: _busy ? null : _create, child: Text(_busy ? 'Создаём…' : 'Создать $what')),
        ],
      ),
    );
  }
}
