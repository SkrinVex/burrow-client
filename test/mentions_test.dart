import 'package:burrow/core/text/mentions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('те же правила, что на сервере', () {
    expect(parseMentions('привет @alice!'), [const MentionRef(7, 6, 'alice')]);
    expect(parseMentions('@bob:Other.Host, глянь'), [const MentionRef(0, 15, 'bob', 'other.host')]);
    expect(parseMentions('🦊 @fox'), [const MentionRef(3, 4, 'fox')]);
    expect(parseMentions('пиши на mail@alice.ru'), isEmpty);
    expect(parseMentions('@al'), isEmpty);
    expect(parseMentions('@alice:bob'), isEmpty);
    expect(parseMentions('@alice@bob.ru'), isEmpty);
    expect(parseMentions('@alice: привет'), [const MentionRef(0, 6, 'alice')]);
    expect(parseMentions('@bob:other.host:8080'), isEmpty);
  });

  test('свой сервер — коротко, чужой — полностью', () {
    expect(displayAddress('@alice:nora.su', 'nora.su'), '@alice');
    expect(displayAddress('@bob:other.host', 'nora.su'), '@bob:other.host');
  });

  test('«@» под курсором для подсказок', () {
    expect(mentionAtCursor('привет @bo', 10)?.query, 'bo');
    expect(mentionAtCursor('привет @', 8)?.query, '');
    expect(mentionAtCursor('mail@bo', 7), isNull);
    expect(mentionAtCursor('без собаки', 5), isNull);
  });
}
