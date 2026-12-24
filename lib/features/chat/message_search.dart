import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';

/// Результаты от новых к старым. Сервер может вернуть пустую страницу
/// с курсором, если совпадение лежит глубже в истории.
class MessageSearch extends StatefulWidget {
  const MessageSearch({super.key, required this.search, required this.onSelect, required this.onClose});

  final Future<MessageSearchPage> Function(String query, int? before) search;
  final ValueChanged<String> onSelect;
  final VoidCallback onClose;

  @override
  State<MessageSearch> createState() => _MessageSearchState();
}

class _MessageSearchState extends State<MessageSearch> {
  final _controller = TextEditingController();
  final _hits = <MessageSearchHit>[];
  Timer? _debounce;
  int _generation = 0;
  int _index = 0;
  int? _before;
  bool _loading = false;
  bool _failed = false;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _change(String text) {
    _debounce?.cancel();
    setState(() {
      _generation++;
      _query = text.trim();
      _index = 0;
      _hits.clear();
      _failed = false;
      _before = null;
      _loading = _query.isNotEmpty;
    });
    if (_loading) _debounce = Timer(const Duration(milliseconds: 400), _more);
  }

  Future<void> _more() async {
    final generation = _generation;
    final next = _hits.length;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      do {
        final page = await widget.search(_query, _before);
        if (!mounted || generation != _generation) return;
        if (_before != null && page.nextBefore != null && page.nextBefore! >= _before!) {
          throw const FormatException('Некорректная страница поиска');
        }
        _before = page.nextBefore;
        _hits.addAll(page.hits);
      } while (_hits.length == next && _before != null);
      setState(() => _loading = false);
      if (_hits.length > next) _select(next);
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _select(int i) {
    setState(() => _index = i);
    widget.onSelect(_hits[i].id);
  }

  Widget _snippet(BuildContext context, String text) {
    final match = RegExp(RegExp.escape(_query), caseSensitive: false, unicode: true).firstMatch(text);
    if (match == null) return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis);
    // У длинного списка нужная строка может быть далеко от начала.
    final preceding = text.substring(0, match.start).characters;
    final start = math.max(0, preceding.length - 16);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${start > 0 ? '…' : ''}${preceding.skip(start).toString()}'.replaceAll('\n', ' ')),
          TextSpan(
            text: match.group(0),
            style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold),
          ),
          TextSpan(text: text.substring(match.end)),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Future<void> _list() async {
    final generation = _generation;
    final choice = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView.builder(
          itemCount: _hits.length + (_before == null ? 0 : 1),
          itemBuilder: (context, i) {
            if (i == _hits.length) {
              return TextButton(onPressed: () => Navigator.pop(context, i), child: const Text('Ещё результаты'));
            }
            final hit = _hits[i];
            final date = DateFormat('d MMM y, HH:mm', 'ru').format(DateTime.fromMillisecondsSinceEpoch(hit.createdAt));
            return ListTile(
              selected: i == _index,
              title: Text(hit.sender, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Text(date),
              subtitle: _snippet(context, hit.text),
              onTap: () => Navigator.pop(context, i),
            );
          },
        ),
      ),
    );
    if (!mounted || choice == null || generation != _generation) return;
    if (choice == _hits.length) {
      await _more();
    } else {
      _select(choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final older = _index + 1 < _hits.length;
    final label = _hits.isNotEmpty
        ? '${_index + 1} из ${_hits.length}${_before == null ? '' : '+'}'
        : _query.isEmpty
        ? ''
        : 'Ничего не найдено';
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Закрыть поиск',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: widget.onClose,
                ),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    maxLength: 128,
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: 'Поиск по сообщениям',
                      border: InputBorder.none,
                      counterText: '',
                    ),
                    onChanged: _change,
                    onSubmitted: (_) {
                      if (_debounce?.isActive == true) {
                        _debounce?.cancel();
                        unawaited(_more());
                      }
                    },
                  ),
                ),
                if (_controller.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Очистить поиск',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      _controller.clear();
                      _change('');
                    },
                  ),
              ],
            ),
            Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _loading
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : _failed
                        ? TextButton(onPressed: _more, child: const Text('Повторить поиск'))
                        : TextButton.icon(
                            onPressed: _hits.isEmpty ? null : _list,
                            icon: _hits.isEmpty ? null : const Icon(Icons.list_rounded),
                            label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                  ),
                ),
                IconButton(
                  tooltip: 'К более старому',
                  icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  onPressed: _loading || (!older && _before == null)
                      ? null
                      : () => older ? _select(_index + 1) : _more(),
                ),
                IconButton(
                  tooltip: 'К более новому',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  onPressed: _loading || _index == 0 ? null : () => _select(_index - 1),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
