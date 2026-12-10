import 'dart:convert';
import 'dart:typed_data';

/// Содержимое пуша от сервера (после расшифровки): только «где» и «что», без текста.
class PushPayload {
  PushPayload({required this.server, required this.chatId, required this.messageId, required this.mention});

  final String server;
  final String chatId;
  final String messageId;
  final bool mention;

  /// null — не наш формат или мусор.
  static PushPayload? parse(Uint8List content) {
    try {
      final j = jsonDecode(utf8.decode(content));
      if (j is! Map<String, dynamic> || j['type'] != 'message') return null;
      final chat = j['chat_id'], server = j['server'], id = j['message_id'];
      if (chat is! String || server is! String || id is! String || chat.isEmpty) return null;
      return PushPayload(server: server, chatId: chat, messageId: id, mention: j['mention'] == true);
    } catch (_) {
      return null;
    }
  }
}
