import 'dart:convert';
import 'dart:typed_data';

import '../api/models.dart' show cleanName;

/// Содержимое пуша от сервера (после расшифровки): где, от кого и начало текста.
/// Имени и текста может не быть (старый сервер или BURROW_PUSH__PREVIEW=false).
class PushPayload {
  PushPayload({
    required this.server,
    required this.chatId,
    required this.messageId,
    required this.mention,
    this.chatSeq = 0,
    this.to = '',
    this.chatType = '',
    this.chatTitle = '',
    this.sender = '',
    this.text = '',
    this.type = 'message',
  });

  final String server;
  final String chatId;
  final String messageId;
  final bool mention;
  final int chatSeq;

  /// Id получателя: на устройстве может быть несколько аккаунтов одного сервера.
  final String to;
  final String chatType;
  final String chatTitle;
  final String sender;
  final String text;

  /// message — новое сообщение; join_request — заявка на вступление (админам чата);
  /// security — тревога о безопасности аккаунта (текст в [text], чата нет);
  /// read — чат прочитан на другом устройстве, убрать уведомление.
  final String type;

  bool get joinRequest => type == 'join_request';

  bool get security => type == 'security';

  bool get read => type == 'read';

  /// Группа: перед текстом — имя автора. В канале пишет сам канал, заголовок — его название.
  bool get group => chatType == 'group';

  /// null — не наш формат или мусор.
  static PushPayload? parse(Uint8List content) {
    try {
      final j = jsonDecode(utf8.decode(content));
      if (j is! Map<String, dynamic>) return null;
      final type = j['type'];
      if (type != 'message' && type != 'join_request' && type != 'security' && type != 'read') return null;
      final server = j['server'];
      // У заявки, прочтения и тревоги нет сообщения — message_id пустой; у тревоги нет и чата.
      final chat = j['chat_id'] ?? (type == 'security' ? '' : null);
      final id = j['message_id'] ?? (type == 'message' ? null : '');
      if (chat is! String || server is! String || id is! String) return null;
      if (chat.isEmpty && type != 'security') return null;
      String str(String k, int max) {
        final v = j[k];
        if (v is! String) return '';
        final c = cleanName(v);
        return c.length > max ? c.substring(0, max) : c;
      }

      return PushPayload(
        server: server,
        chatId: chat,
        messageId: id,
        mention: j['mention'] == true,
        chatSeq: (j['chat_seq'] as num?)?.toInt() ?? 0,
        to: str('to', 64),
        chatType: str('chat_type', 16),
        chatTitle: str('chat_title', 128),
        sender: str('sender', 64),
        text: str('text', 200),
        type: type as String,
      );
    } catch (_) {
      return null;
    }
  }
}
