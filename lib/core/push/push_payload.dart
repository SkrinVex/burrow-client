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
    this.avatar = '',
    this.chatAvatar = '',
    this.text = '',
    this.type = 'message',
    this.reportId = '',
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
  final String avatar;
  final String chatAvatar;
  final String text;

  /// message — новое сообщение; join_request — заявка на вступление (админам чата);
  /// security — тревога о безопасности аккаунта (текст в [text], чата нет);
  /// report — новая жалоба (админам сервера, чата нет, [reportId] — карточка);
  /// read — чат прочитан на другом устройстве, убрать уведомление.
  final String type;
  final String reportId;

  bool get joinRequest => type == 'join_request';

  bool get security => type == 'security';

  bool get report => type == 'report';

  bool get read => type == 'read';

  /// Группа: перед текстом — имя автора. В канале пишет сам канал, заголовок — его название.
  bool get group => chatType == 'group';

  /// null — не наш формат или мусор.
  static PushPayload? parse(Uint8List content) {
    try {
      final j = jsonDecode(utf8.decode(content));
      if (j is! Map<String, dynamic>) return null;
      final type = j['type'];
      if (type != 'message' && type != 'join_request' && type != 'security' && type != 'read' && type != 'report') {
        return null;
      }
      final server = j['server'];
      // У заявки, прочтения, тревоги и жалобы нет сообщения; у тревоги и жалобы нет и чата.
      final noChat = type == 'security' || type == 'report';
      final chat = j['chat_id'] ?? (noChat ? '' : null);
      final id = j['message_id'] ?? (type == 'message' ? null : '');
      if (chat is! String || server is! String || id is! String) return null;
      if (chat.isEmpty && !noChat) return null;
      String str(String k, int max) {
        final v = j[k];
        if (v is! String) return '';
        final c = cleanName(v);
        return c.length > max ? c.substring(0, max) : c;
      }

      final rawSeq = j['chat_seq'];
      return PushPayload(
        server: server,
        chatId: chat,
        messageId: id,
        mention: j['mention'] == true,
        chatSeq: rawSeq is num ? rawSeq.toInt() : 0,
        to: str('to', 64),
        chatType: str('chat_type', 16),
        chatTitle: str('chat_title', 128),
        sender: str('sender', 64),
        avatar: str('avatar', 64),
        chatAvatar: str('chat_avatar', 64),
        text: str('text', 200),
        type: type as String,
        reportId: str('report_id', 64),
      );
    } catch (_) {
      return null;
    }
  }
}
