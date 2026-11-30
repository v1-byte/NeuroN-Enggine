import 'package:flutter_test/flutter_test.dart';
import 'package:neuron_engine/copilot_logic.dart';
import 'package:neuron_engine/line_diff.dart';

EvalCaseResult c(String name, bool passed, {String output = 'jawaban'}) =>
    EvalCaseResult(name: name, output: output, passed: passed);

EvalRun run(List<EvalCaseResult> cases) => EvalRun(cases: cases);

void main() {
  group('usulan patch', () {
    test('parseChanges membuang entri tanpa path dan menormalkan error kosong', () {
      final list = parseChanges([
        {'path': 'chat/params.json', 'oldText': 'a', 'newText': 'b', 'error': null, 'reason': 'alasan'},
        {'path': 'x.json', 'oldText': '', 'newText': null, 'error': 'file ini tidak boleh diubah Copilot'},
        {'path': '', 'oldText': 'a', 'newText': 'b'},
        {'path': 'y.json', 'oldText': 'a', 'newText': 'b', 'error': '  '},
        'bukan map',
      ]);
      expect(list.map((e) => e.path), ['chat/params.json', 'x.json', 'y.json']);
      expect(list[0].valid, isTrue);
      expect(list[0].reason, 'alasan');
      expect(list[1].valid, isFalse);
      expect(list[1].error, 'file ini tidak boleh diubah Copilot');
      expect(list[2].error, isNull);
      expect(parseChanges(null), isEmpty);
    });

    test('valid, unchanged, dan usulan kosong', () {
      expect(const CopilotChange(path: 'a', oldText: 'x', newText: 'x').unchanged, isTrue);
      expect(const CopilotChange(path: 'a', oldText: 'x', newText: 'y').unchanged, isFalse);
      expect(const CopilotChange(path: 'a', oldText: 'x', newText: '  ').valid, isFalse);
      expect(const CopilotChange(path: 'a', oldText: 'x', newText: null).valid, isFalse);
      expect(const CopilotChange(path: 'a', oldText: 'x', newText: 'y', error: 'salah').valid, isFalse);
    });

    test('changeStat menghitung tambah dan hapus; null bila tak ada teks baru', () {
      expect(changeStat(const CopilotChange(path: 'a', oldText: '{"a":1}', newText: '{"a":2}')), '+1 −1');
      expect(changeStat(const CopilotChange(path: 'a', oldText: 'x', newText: null)), isNull);
    });

    test('applicable hanya valid, berubah, dan sudah ditinjau, urutan dipertahankan', () {
      const a = CopilotChange(path: 'a', oldText: '1', newText: '2');
      const b = CopilotChange(path: 'b', oldText: '1', newText: '2');
      const same = CopilotChange(path: 'c', oldText: '1', newText: '1');
      const bad = CopilotChange(path: 'd', oldText: '1', newText: '2', error: 'x');
      expect(applicable([a, b, same, bad], {'b', 'a', 'c', 'd'}).map((e) => e.path), ['a', 'b']);
      expect(applicable([a, b], {'b'}).map((e) => e.path), ['b']);
      expect(applicable([a, b], <String>{}), isEmpty);
    });
  });

  group('eval sebelum/sesudah', () {
    test('EvalRun.fromMap membaca kasus dan alasan gagal', () {
      final r = EvalRun.fromMap({
        'preview': true,
        'ms': 1200,
        'cases': [
          {'name': 'sapa', 'output': 'halo', 'passed': true, 'missing': <String>[], 'forbidden': <String>[]},
          {'name': 'kota', 'output': '', 'passed': false, 'missing': ['Jakarta'], 'forbidden': ['maaf']},
        ],
      });
      expect(r.preview, isTrue);
      expect(r.ms, 1200);
      expect(r.total, 2);
      expect(r.passedCount, 1);
      expect(r.cases[0].failureReason, '');
      expect(r.cases[1].failureReason, 'jawaban kosong; tidak memuat: Jakarta; memuat kata terlarang: maaf');
    });

    test('compareEval memberi empat vonis dan ringkasan yang tepat', () {
      final cmp = compareEval(
        run([c('a', false), c('b', true), c('c', true), c('d', false)]),
        run([c('a', true), c('b', false), c('c', true), c('d', false)]),
      );
      expect(cmp.rows.map((r) => r.verdict), [EvalVerdict.improved, EvalVerdict.regressed, EvalVerdict.stillPass, EvalVerdict.stillFail]);
      expect(cmp.improved, 1);
      expect(cmp.regressed, 1);
      expect(cmp.hasRegression, isTrue);
      expect(cmp.summary, '1 membaik · 1 memburuk · 1 tetap lulus · 1 tetap gagal (dari 4 kasus)');
      expect(cmp.advice, contains('memburuk'));
      expect(cmp.advice, contains('hanya 4'));
      expect(cmp.mismatch, isFalse);
    });

    test('saran: membaik tanpa memburuk, dan peringatan jumlah kasus hanya bila kasus < 5', () {
      final few = compareEval(run([c('a', false)]), run([c('a', true)]));
      expect(few.advice, startsWith('Ada yang membaik dan tidak ada yang memburuk'));
      expect(few.advice, contains('petunjuk, bukan bukti'));

      final many = compareEval(
        run([for (var i = 0; i < 5; i++) c('k$i', i == 0 ? false : true)]),
        run([for (var i = 0; i < 5; i++) c('k$i', true)]),
      );
      expect(many.advice, isNot(contains('petunjuk, bukan bukti')));

      final same = compareEval(run([c('a', true)]), run([c('a', true)]));
      expect(same.advice, startsWith('Tidak ada perbedaan'));
    });

    test('jumlah kasus berbeda: hanya kasus bersama dibandingkan dan diberi tanda', () {
      final cmp = compareEval(run([c('a', true), c('b', true)]), run([c('a', true), c('b', false), c('c', true)]));
      expect(cmp.rows.length, 2);
      expect(cmp.mismatch, isTrue);
      expect(cmp.regressed, 1);
    });

    test('tanpa kasus: ringkasan kosong yang jujur', () {
      final cmp = compareEval(run([]), run([]));
      expect(cmp.rows, isEmpty);
      expect(cmp.summary, 'Tidak ada kasus yang bisa dibandingkan.');
      expect(cmp.advice, '');
    });

    test('nama kosong diganti nomor kasus', () {
      final cmp = compareEval(run([c('', true)]), run([c('', true)]));
      expect(cmp.rows.single.name, 'kasus 1');
    });
  });

  group('riwayat undo bertingkat', () {
    AppliedPatch p(String path) => AppliedPatch(path: path, restoreText: 'lama', appliedText: 'baru', appliedAt: DateTime(2026, 11, 30));

    test('LIFO: yang terbaru dibatalkan lebih dulu', () {
      final h = CopilotHistory();
      expect(h.canUndo, isFalse);
      expect(h.pop(), isNull);
      h.push(p('a'));
      h.push(p('b'));
      h.push(p('c'));
      expect(h.length, 3);
      expect(h.last!.path, 'c');
      expect(h.pop()!.path, 'c');
      expect(h.pop()!.path, 'b');
      expect(h.items.map((e) => e.path), ['a']);
      h.clear();
      expect(h.canUndo, isFalse);
    });

    test('items tidak bisa dimodifikasi dari luar', () {
      final h = CopilotHistory()..push(p('a'));
      expect(() => h.items.add(p('x')), throwsUnsupportedError);
      expect(h.length, 1);
    });
  });

  group('diff bernomor', () {
    final before = List.generate(9, (i) => '${i + 1}').join('\n');
    final after = List.generate(9, (i) => i == 4 ? 'X' : '${i + 1}').join('\n');

    test('nomor baris lama dan baru, serta baris sama dipangkas', () {
      final rows = numberDiff(diffLines(before, after));
      expect(rows.length, 8);
      expect(rows.first.kind, DiffKind.skip);
      expect(rows.first.skipped, 2);
      expect(rows.last.kind, DiffKind.skip);
      expect(rows.last.skipped, 2);
      final del = rows.firstWhere((r) => r.kind == DiffKind.del);
      expect(del.text, '5');
      expect(del.oldNo, 5);
      expect(del.newNo, isNull);
      final add = rows.firstWhere((r) => r.kind == DiffKind.add);
      expect(add.text, 'X');
      expect(add.newNo, 5);
      expect(add.oldNo, isNull);
      final six = rows.firstWhere((r) => r.text == '6');
      expect(six.oldNo, 6);
      expect(six.newNo, 6);
    });

    test('mode penuh menampilkan semua baris tanpa penanda', () {
      final rows = numberDiff(diffLines(before, after), full: true);
      expect(rows.length, 10);
      expect(rows.any((r) => r.kind == DiffKind.skip), isFalse);
    });

    test('tanpa perubahan: semua baris sama dipangkas jadi satu penanda', () {
      final rows = numberDiff(diffLines('a\nb', 'a\nb'));
      expect(rows.length, 1);
      expect(rows.single.kind, DiffKind.skip);
      expect(rows.single.skipped, 2);
    });
  });
}
