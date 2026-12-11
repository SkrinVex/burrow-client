import 'package:burrow/core/api/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Account читает поля администратора поверх пользователя', () {
    final a = Account.fromJson({
      'id': 'u1',
      'username': 'alice',
      'address': '@alice:example.com',
      'display_name': 'Алиса',
      'is_admin': true,
      'blocked': true,
      'blocked_at': 1700000000000,
      'sessions': 2,
      'seen_at': 1700000001000,
    });
    expect(a.user.username, 'alice');
    expect(a.isAdmin, isTrue);
    expect(a.blocked, isTrue);
    expect(a.blockedAt, 1700000000000);
    expect(a.sessions, 2);
    expect(a.seenAt, 1700000001000);
  });

  test('удалённый аккаунт показывается как «Удалённый аккаунт»', () {
    final u = User.fromJson({
      'id': 'u2',
      'username': 'deleted_abc',
      'address': '@deleted_abc:example.com',
      'display_name': 'Боря',
      'deleted': true,
    });
    expect(u.deleted, isTrue);
    expect(u.title, 'Удалённый аккаунт');
  });
}
