import 'package:burrow/widgets/password_field.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('сложность пароля', () {
    expect(passwordStrength(''), 0);
    expect(passwordStrength('abc'), 1);
    expect(passwordStrength('password123'), 1);
    expect(passwordStrength('12345678'), 1);
    expect(passwordStrength('aaaaaaaaaaaa'), 1);
    expect(passwordStrength('qwertyuiop'), 1);
    expect(passwordStrength('barsuknora'), 2);
    expect(passwordStrength('Barsuk-nora7'), 3);
    expect(passwordStrength('Нора барсука 2026!'), 4);
  });
}
