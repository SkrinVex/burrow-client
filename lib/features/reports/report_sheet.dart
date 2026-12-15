import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../widgets/avatar.dart';

String _reportErrorText(ApiException e) => switch (e.code) {
  'duplicate_report' => 'Вы уже отправили жалобу — она уже на рассмотрении',
  'rate_limited' => 'Слишком много жалоб подряд, попробуйте через минуту',
  'cannot_report_self' => 'Нельзя пожаловаться на себя или своё сообщение',
  'not_found' => 'Объект жалобы недоступен или уже удалён',
  'details_too_long' => 'Комментарий не должен превышать 500 символов',
  _ => e.message.isNotEmpty ? e.message : 'Не удалось отправить жалобу',
};

IconData _reasonIcon(ReportReason r) => switch (r) {
  ReportReason.spam => Icons.mark_chat_unread_outlined,
  ReportReason.harassment => Icons.sentiment_very_dissatisfied_rounded,
  ReportReason.violence => Icons.warning_amber_rounded,
  ReportReason.nsfw => Icons.no_adult_content_rounded,
  ReportReason.illegal => Icons.gavel_rounded,
  ReportReason.other => Icons.flag_outlined,
};

/// Стильная карточка снизу для отправки жалобы на сообщение, группу/канал или пользователя.
/// Возвращает `true`, если жалоба успешно отправлена.
Future<bool> showReportSheet(
  BuildContext context, {
  required ApiClient api,
  required String targetType,
  required String targetId,
  required String targetTitle,
  String targetSubtitle = '',
  String? avatarMedia,
  String? avatarAccount,
  String? linkCode,
  String? previewText,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetCtx) => _ReportSheet(
      api: api,
      targetType: targetType,
      targetId: targetId,
      targetTitle: targetTitle,
      targetSubtitle: targetSubtitle,
      avatarMedia: avatarMedia,
      avatarAccount: avatarAccount,
      linkCode: linkCode,
      previewText: previewText,
    ),
  );
  if (ok == true && (messenger?.mounted ?? false)) {
    messenger!.showSnackBar(const SnackBar(content: Text('Жалоба отправлена администраторам')));
  }
  return ok == true;
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({
    required this.api,
    required this.targetType,
    required this.targetId,
    required this.targetTitle,
    required this.targetSubtitle,
    this.avatarMedia,
    this.avatarAccount,
    this.linkCode,
    this.previewText,
  });

  final ApiClient api;
  final String targetType;
  final String targetId;
  final String targetTitle;
  final String targetSubtitle;
  final String? avatarMedia;
  final String? avatarAccount;
  final String? linkCode;
  final String? previewText;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  final _details = TextEditingController();
  ReportReason _reason = ReportReason.spam;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  String get _kindBadge => switch (widget.targetType) {
    'chat' => 'Чат / канал',
    'user' => 'Пользователь',
    _ => 'Сообщение',
  };

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.createReport(
        targetType: widget.targetType,
        targetId: widget.targetId,
        reason: _reason.code,
        details: _details.text.trim(),
        linkCode: widget.linkCode,
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _reportErrorText(e);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Не удалось отправить жалобу';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 520, maxHeight: MediaQuery.sizeOf(context).height * 0.88),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.flag_rounded, color: c.error),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('Пожаловаться', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(_kindBadge, style: t.textTheme.labelSmall?.copyWith(color: c.onSurfaceVariant)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
                  child: Row(
                    children: [
                      Avatar(
                        title: widget.targetTitle,
                        seed: widget.targetId,
                        mediaId: widget.avatarMedia,
                        account: widget.avatarAccount,
                        icon: widget.targetType == 'message' ? Icons.chat_bubble_outline_rounded : null,
                        size: 42,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.targetTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            if (widget.targetSubtitle.isNotEmpty)
                              Text(
                                widget.targetSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
                              ),
                            if (widget.previewText != null && widget.previewText!.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  widget.previewText!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text('Причина жалобы', style: t.textTheme.labelLarge?.copyWith(color: c.onSurfaceVariant)),
                const SizedBox(height: 8),
                for (final r in ReportReason.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Material(
                      color: _reason == r ? c.primary.withValues(alpha: 0.12) : c.surfaceContainerHigh,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: _reason == r ? c.primary : Colors.transparent, width: 1.5),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _busy ? null : () => setState(() => _reason = r),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          child: Row(
                            children: [
                              Icon(_reasonIcon(r), size: 20, color: _reason == r ? c.primary : c.onSurfaceVariant),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(r.title, style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                                    Text(r.subtitle, style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                                  ],
                                ),
                              ),
                              Icon(
                                _reason == r ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                                size: 20,
                                color: _reason == r ? c.primary : c.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: _details,
                  enabled: !_busy,
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Комментарий',
                    hintText: 'Опишите, что нарушено (необязательно)',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline_rounded, size: 18, color: c.error),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_error!, style: TextStyle(color: c.error)),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.error,
                    foregroundColor: c.onError,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _busy ? null : _submit,
                  icon: _busy
                      ? SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: c.onError),
                        )
                      : const Icon(Icons.send_rounded),
                  label: const Text('Отправить жалобу'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
