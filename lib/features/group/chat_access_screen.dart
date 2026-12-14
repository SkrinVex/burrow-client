import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/api/models.dart';
import '../../core/text/public_name.dart';
import '../../widgets/panel.dart';
import '../../widgets/pill_switch.dart';

/// «Тип чата» (владелец и админы): закрытый — только по приглашениям,
/// публичный — со ссылкой /c/{имя}, вступают все или по заявке.
class ChatAccessScreen extends ConsumerStatefulWidget {
  const ChatAccessScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatAccessScreen> createState() => _ChatAccessScreenState();
}

class _ChatAccessScreenState extends ConsumerState<ChatAccessScreen> {
  final _name = TextEditingController();
  bool _loaded = false;
  bool _public = false;
  String _joinMode = 'open'; // для публичного: open | request | invite
  String? _initialName;
  String _initialMode = 'invite';
  String? _serverError;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _load(Chat c) {
    _loaded = true;
    _initialName = c.publicName;
    _initialMode = c.joinMode;
    _public = c.publicName != null;
    _name.text = c.publicName ?? '';
    // Закрытый чат, ставший публичным, по умолчанию открыт для всех.
    _joinMode = c.publicName != null && const {'open', 'request', 'invite'}.contains(c.joinMode) ? c.joinMode : 'open';
  }

  String? get _nameError => _public && _name.text.isNotEmpty ? publicNameError(_name.text) : null;

  bool get _changed {
    if (!_public) return _initialName != null || _initialMode != 'invite';
    return normalizePublicName(_name.text) != _initialName || _joinMode != _initialMode;
  }

  bool get _valid => !_public || publicNameError(_name.text) == null;

  Future<void> _save() async {
    final api = ref.read(apiProvider);
    if (api == null || !_valid) return;
    setState(() {
      _busy = true;
      _serverError = null;
    });
    try {
      final name = _public ? normalizePublicName(_name.text) : null;
      final c = await api.setChatAccess(widget.chatId, publicName: name, joinMode: _public ? _joinMode : 'invite');
      ref.invalidate(chatInfoProvider(widget.chatId));
      if (!mounted) return;
      setState(() => _load(c));
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сохранено')));
    } on ApiException catch (e) {
      if (!mounted) return;
      final taken = e.code == 'public_name_taken' || e.status == 409;
      final invalid = e.code == 'invalid_public_name';
      setState(
        () => _serverError = taken
            ? 'Имя занято — попробуйте другое'
            : invalid
            ? (publicNameError(_name.text) ?? e.message)
            : null,
      );
      if (!taken && !invalid) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Нет связи с сервером')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final info = ref.watch(chatInfoProvider(widget.chatId));
    final s = ref.watch(sessionProvider).value;
    if (!_loaded && info.hasValue) _load(info.value!);
    final channel = info.value?.type == 'channel';
    final prefix = s == null ? '' : '${s.domain}/c/';
    return Scaffold(
      appBar: AppBar(
        title: Text(channel ? 'Доступ к каналу' : 'Тип группы'),
        actions: [
          if (_loaded)
            TextButton(onPressed: _busy || !_changed || !_valid ? null : _save, child: const Text('Сохранить')),
          const SizedBox(width: 8),
        ],
      ),
      body: !_loaded
          ? Center(
              child: info.hasError
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Не удалось загрузить настройки'),
                        TextButton(
                          onPressed: () => ref.invalidate(chatInfoProvider(widget.chatId)),
                          child: const Text('Повторить'),
                        ),
                      ],
                    )
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: readablePadding(context),
              children: [
                Panel(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: RadioGroup<bool>(
                    groupValue: _public,
                    onChanged: (v) => setState(() {
                      _public = v ?? false;
                      _serverError = null;
                    }),
                    child: Column(
                      children: [
                        RadioListTile<bool>(
                          value: false,
                          title: const Text('Закрытый (по приглашениям)'),
                          subtitle: Text(
                            channel
                                ? 'Не виден в поиске. Подписаться можно только по пригласительной ссылке'
                                : 'Не видна в поиске. Вступить можно по пригласительной ссылке или если добавят',
                          ),
                        ),
                        RadioListTile<bool>(
                          value: true,
                          title: const Text('Публичный'),
                          subtitle: Text(
                            channel
                                ? 'Канал находят поиском по имени и названию, у него есть постоянная ссылка'
                                : 'Группу находят поиском по имени и названию, у неё есть постоянная ссылка',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_public) ...[
                  const SectionLabel('Публичная ссылка'),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _name,
                          autocorrect: false,
                          enableSuggestions: false,
                          maxLength: 32,
                          inputFormatters: [
                            FilteringTextInputFormatter.deny(RegExp(r'\s')),
                            TextInputFormatter.withFunction((_, v) => v.copyWith(text: v.text.toLowerCase())),
                          ],
                          onChanged: (_) => setState(() => _serverError = null),
                          decoration: InputDecoration(
                            labelText: 'Имя',
                            prefixText: prefix,
                            errorText: _serverError ?? _nameError,
                            helperText: '5–32 символа: a–z, 0–9 и «_», не с цифры',
                            helperMaxLines: 2,
                            errorMaxLines: 2,
                            counterText: '',
                          ),
                        ),
                      ],
                    ),
                  ),
                  SectionLabel(channel ? 'Кто может подписаться' : 'Кто может вступить'),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PillSwitch<String>(
                          options: const [('open', 'Все'), ('request', 'По заявке'), ('invite', 'Никто')],
                          value: _joinMode,
                          onChanged: (v) => setState(() => _joinMode = v),
                        ),
                        const SizedBox(height: 10),
                        Text(switch (_joinMode) {
                          'open' =>
                            channel
                                ? 'Любой, у кого есть ссылка, подписывается сразу.'
                                : 'Любой, у кого есть ссылка, вступает сразу.',
                          'request' => 'Человек отправляет заявку, а вы или другой администратор одобряете её.',
                          _ =>
                            channel
                                ? 'Канал находят по имени, но подписаться можно только по пригласительной ссылке.'
                                : 'Группу находят по имени, но вступить можно только по пригласительной ссылке.',
                        }, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

/// «Закрытый», «Публичный», «Публичный, по заявке» — подпись в информации о чате.
String chatAccessLabel(Chat c) => c.publicName == null
    ? 'Закрытый'
    : switch (c.joinMode) {
        'request' => 'Публичный, по заявке',
        'invite' =>
          c.type == 'channel' ? 'Публичный, подписка по приглашениям' : 'Публичный, вступление по приглашениям',
        _ => 'Публичный',
      };
