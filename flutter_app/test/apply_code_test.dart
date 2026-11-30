import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/apply_code.dart';

void main() {
  const text = 'abc\ndef\n';

  test('ganti seluruh berkas mempertahankan baris baru akhir', () {
    expect(applyCode(ApplyMode.replaceFile, text, -1, -1, 'xyz'), 'xyz\n');
    expect(applyCode(ApplyMode.replaceFile, 'a', -1, -1, 'xyz'), 'xyz');
    expect(applyCode(ApplyMode.replaceFile, text, -1, -1, 'xyz\n'), 'xyz\n');
  });

  test('ganti pilihan hanya mengubah rentang terpilih', () {
    expect(applyCode(ApplyMode.replaceSelection, text, 4, 7, 'XYZ'), 'abc\nXYZ\n');
  });

  test('rentang terbalik dan di luar batas dirapikan', () {
    expect(applyCode(ApplyMode.replaceSelection, text, 7, 4, 'XYZ'), 'abc\nXYZ\n');
    expect(applyCode(ApplyMode.replaceSelection, text, 4, 999, 'Q'), 'abc\nQ');
  });

  test('sisipkan di kursor tidak menghapus apa pun', () {
    expect(applyCode(ApplyMode.insertAtCursor, text, 3, 3, '!'), 'abc!\ndef\n');
    expect(applyCode(ApplyMode.insertAtCursor, text, -1, -1, '!'), 'abc\ndef\n!');
  });

  test('hasSelection', () {
    expect(hasSelection(2, 5), true);
    expect(hasSelection(3, 3), false);
    expect(hasSelection(-1, -1), false);
  });
}
