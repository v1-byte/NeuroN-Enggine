import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/tokenizer_logic.dart';

void main() {
  test('TokenizeResult.fromMap membaca token, total, dan rasio', () {
    final r = TokenizeResult.fromMap({
      'total': 3,
      'truncated': false,
      'chars': 9,
      'bytes': 9,
      'tokens': [
        {'id': 1, 'text': 'Halo', 'partial': false, 'hex': ''},
        {'id': 2, 'text': ' dun', 'partial': false, 'hex': ''},
        {'id': 3, 'text': '', 'partial': true, 'hex': r'\xF0\x9F'},
      ],
    });
    expect(r.total, 3);
    expect(r.tokens.length, 3);
    expect(r.charsPerToken, 3.0);
    expect(r.truncated, isFalse);
    expect(r.tokens[1].shown, ' dun');
    expect(r.tokens[2].shown, r'\xF0\x9F');
  });

  test('hasil kosong: tanpa rasio dan tanpa token', () {
    final r = TokenizeResult.fromMap({'total': 0, 'chars': 0, 'bytes': 0, 'tokens': []});
    expect(r.charsPerToken, isNull);
    expect(r.tokens, isEmpty);
  });

  test('token dengan baris baru dan awalan SentencePiece dibuat terlihat', () {
    const p = TokenPiece(5, '\u2581kata\n', false, '');
    expect(p.shown, '·kata\\n');
  });

  test('truncated dibaca dari map', () {
    final r = TokenizeResult.fromMap({'total': 9000, 'truncated': true, 'chars': 100, 'bytes': 100, 'tokens': []});
    expect(r.truncated, isTrue);
    expect(r.total, 9000);
  });
}
