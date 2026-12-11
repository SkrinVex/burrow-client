import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// Возможности сервера аккаунта (features из /.well-known/burrow). Пока неизвестны — пусто:
/// новые поля старому серверу не отправляем и новые разделы не показываем.
final serverFeaturesProvider = FutureProvider.family<Set<String>, String>((ref, accountId) async {
  final api = ref.watch(apiForProvider(accountId));
  return api == null ? const <String>{} : api.features();
});

/// Сервер открытого аккаунта умеет [feature].
final activeSupportsProvider = Provider.family<bool, String>((ref, feature) {
  final id = ref.watch(sessionProvider).value?.id;
  if (id == null) return false;
  return ref.watch(serverFeaturesProvider(id)).value?.contains(feature) ?? false;
});
