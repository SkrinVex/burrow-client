import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/server_features.dart';
import 'providers.dart';

/// Возможности сервера аккаунта (features из /.well-known/burrow). Пока неизвестны — пусто:
/// новые поля старому серверу не отправляем и новые разделы не показываем.
/// Не узнали (нет сети) — через полминуты спросим снова.
final serverFeaturesProvider = FutureProvider.family<ServerFeatures, String>((ref, accountId) async {
  final api = ref.watch(apiForProvider(accountId));
  if (api == null) return ServerFeatures.none;
  final f = await api.features();
  if (ServerFeatures.known(api.origin) == null) {
    final retry = Timer(const Duration(seconds: 30), ref.invalidateSelf);
    ref.onDispose(retry.cancel);
  }
  return f;
});

/// Сервер открытого аккаунта умеет [feature] ([ServerFeatures.profileLinks] и т. п.).
final activeSupportsProvider = Provider.family<bool, String>((ref, feature) {
  final id = ref.watch(sessionProvider).value?.id;
  if (id == null) return false;
  return ref.watch(serverFeaturesProvider(id)).value?.has(feature) ?? false;
});
