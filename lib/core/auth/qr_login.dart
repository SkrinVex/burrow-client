import 'dart:convert';

import 'package:crypto/crypto.dart';

/// QR не содержит секрет опроса, проверочные цифры или адрес, по которому
/// сканер должен был бы куда-то подключиться.
const qrLoginPrefix = 'burrow-login:1:';
final _token = RegExp(r'^[A-Za-z0-9_-]{43}$');
final _check = RegExp(r'^\d{6}$');

String _binding(String domain, String api) {
  final uri = Uri.parse(api);
  if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    throw const FormatException('Для входа по QR нужен HTTPS');
  }
  final bytes = utf8.encode('${domain.toLowerCase()}\n${uri.toString().replaceFirst(RegExp(r'/+$'), '')}');
  return base64Url.encode(sha256.convert(bytes).bytes).replaceAll('=', '');
}

String? qrLoginScan(String raw, String domain, String api) {
  if (raw.length > 160 || !raw.startsWith(qrLoginPrefix)) return null;
  final parts = raw.substring(qrLoginPrefix.length).split(':');
  if (parts.length != 2 || !_token.hasMatch(parts[1])) return null;
  try {
    return parts[0] == _binding(domain, api) ? parts[1] : null;
  } on FormatException {
    return null;
  }
}

class LoginChallenge {
  LoginChallenge.fromJson(Map<String, dynamic> j)
    : scan = j['scan'] as String,
      _poll = j['poll'] as String,
      check = j['check'] as String,
      ttl = j['ttl'] as int {
    if (!_token.hasMatch(scan) ||
        !_token.hasMatch(_poll) ||
        scan == _poll ||
        !_check.hasMatch(check) ||
        ttl < 1 ||
        ttl > 120) {
      throw const FormatException();
    }
  }
  final String scan, _poll, check;
  final int ttl;
  String encode(String domain, String api) => '$qrLoginPrefix${_binding(domain, api)}:$scan';
  Map<String, String> proof() => {'scan': scan, 'poll': _poll};
}

class LoginPreview {
  LoginPreview.fromJson(Map<String, dynamic> j) : device = j['device'] as String, check = j['check'] as String {
    if (!_check.hasMatch(check) || !const {'Android', 'Linux', 'Windows', 'macOS', 'iOS'}.contains(device)) {
      throw const FormatException();
    }
  }
  final String device, check;
}
