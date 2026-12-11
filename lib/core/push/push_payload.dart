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
    this.to = '',
    this.chatType = '',
    this.chatTitle = '',
    this.sender = '',
    this.text = '',
  });

  final String server;
  final String chatId;
  final String messageId;
  final bool mention;

  /// Id получателя: на устройстве может быть несколько аккаунтов одного сервера.
  final String to;
  final String chatType;
  final String chatTitle;
  final String sender;
  final String text;

  bool get group => chatType == 'group' || chatType == 'channel';

  /// null — не наш формат или мусор.
  static PushPayload? parse(Uint8List content) {
    try {
      final j = jsonDecode(utf8.decode(content));
      if (j is! Map<String, dynamic> || j['type'] != 'message') return null;
      final chat = j['chat_id'], server = j['server'], id = j['message_id'];
      if (chat is! String || server is! String || id is! String || chat.isEmpty) return null;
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
        to: str('to', 64),
        chatType: str('chat_type', 16),
        chatTitle: str('chat_title', 128),
        sender: str('sender', 64),
        text: str('text', 200),
      );
    } catch (_) {
      return null;
    }
  }
}
