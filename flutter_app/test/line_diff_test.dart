import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/line_diff.dart';

String show(DiffResult r) => r.lines
    .map((l) => switch (l.kind) {
          DiffKind.add => '+${l.text}',
          DiffKind.del => '-${l.text}',
          _ => ' ${l.text}',
        })
    .join('|');

void main() {
  test('tanpa perubahan', () {
    final r = diffLines('a\nb\nc', 'a\nb\nc');
    expect(r.unchanged, true);
    expect(r.added + r.removed, 0);
  });

  test('satu baris diganti', () {
    final r = diffLines('a\nb\nc', 'a\nX\nc');
    expect(show(r), ' a|-b|+X| c');
    expect(r.added, 1);
    expect(r.removed, 1);
  });

  test('sisip dan hapus di tengah memakai LCS', () {
    final r = diffLines('1\n2\n3\n4\n5', '1\n3\n4\nnew\n5');
    expect(show(r), ' 1|-2| 3| 4|+new| 5');
    expect(r.added, 1);
    expect(r.removed, 1);
  });

  test('berkas kosong menjadi berisi', () {
    final r = diffLines('', 'a\nb');
    expect(r.added, 2);
    expect(r.removed, 1); // baris kosong awal ('') terhitung dihapus
  });

  test('cadangan untuk diff terlalu besar tetap benar jumlahnya', () {
    final a = List.generate(30, (i) => 'a$i').join('\n');
    final b = List.generate(30, (i) => 'b$i').join('\n');
    final r = diffLines(a, b, maxCells: 10);
    expect(r.removed, 30);
    expect(r.added, 30);
  });

  test('view meringkas baris sama yang panjang', () {
    final a = List.generate(50, (i) => 'l$i').join('\n');
    final b = a.replaceFirst('l25', 'GANTI');
    final v = diffLines(a, b).view(context: 1);
    expect(v.where((l) => l.kind == DiffKind.skip).length, 2);
    expect(v.any((l) => l.kind == DiffKind.add && l.text == 'GANTI'), true);
    expect(v.length < 12, true);
  });
}
