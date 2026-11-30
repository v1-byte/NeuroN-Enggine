import 'line_diff.dart';

/// Logika murni Copilot (tanpa Flutter dan tanpa bridge) supaya mudah dites:
/// model usulan patch, perbandingan eval sebelum/sesudah, riwayat undo bertingkat, dan penomoran baris diff.

/// Satu usulan perubahan untuk satu berkas, sesuai peta dari `copilotSuggest`.
class CopilotChange {
  const CopilotChange({required this.path, required this.oldText, required this.newText, this.error, this.reason = ''});

  final String path;
  final String oldText;
  final String? newText;
  final String? error;
  final String reason;

  /// Dapat diterima: lolos validasi native dan punya teks baru.
  bool get valid => error == null && newText != null && newText!.trim().isNotEmpty;

  /// Valid tetapi isinya sama dengan berkas sekarang (tidak ada yang perlu diterapkan).
  bool get unchanged => valid && oldText == newText;

  factory CopilotChange.fromMap(Map<dynamic, dynamic> m) {
    final err = m['error'];
    final text = m['newText'];
    return CopilotChange(
      path: '${m['path'] ?? ''}',
      oldText: '${m['oldText'] ?? ''}',
      newText: text == null ? null : '$text',
      error: err == null || '$err'.trim().isEmpty ? null : '$err',
      reason: '${m['reason'] ?? ''}',
    );
  }
}

List<CopilotChange> parseChanges(Object? raw) =>
    (raw is List ? raw : const []).whereType<Map>().map(CopilotChange.fromMap).where((c) => c.path.isNotEmpty).toList();

/// Ringkasan "+N −M" untuk satu usulan; null bila usulan tidak punya teks baru.
String? changeStat(CopilotChange c) {
  final next = c.newText;
  if (next == null) return null;
  final d = diffLines(c.oldText, next);
  return '+${d.added} −${d.removed}';
}

/// Usulan yang boleh diterapkan sekaligus: valid, berubah, dan sudah ditinjau, dengan urutan tampilan dipertahankan.
List<CopilotChange> applicable(Iterable<CopilotChange> changes, Set<String> reviewedPaths) =>
    changes.where((c) => c.valid && !c.unchanged && reviewedPaths.contains(c.path)).toList();

// ---------------------------------------------------------------- Eval

enum EvalVerdict { improved, regressed, stillPass, stillFail }

String verdictLabel(EvalVerdict v) => switch (v) {
      EvalVerdict.improved => 'membaik',
      EvalVerdict.regressed => 'memburuk',
      EvalVerdict.stillPass => 'tetap lulus',
      EvalVerdict.stillFail => 'tetap gagal',
    };

/// Hasil satu kasus eval, sesuai `EvalResult.toMap()` di Kotlin.
class EvalCaseResult {
  const EvalCaseResult({required this.name, required this.output, required this.passed, this.missing = const [], this.forbidden = const []});

  final String name;
  final String output;
  final bool passed;
  final List<String> missing;
  final List<String> forbidden;

  factory EvalCaseResult.fromMap(Map<dynamic, dynamic> m) => EvalCaseResult(
        name: '${m['name'] ?? ''}',
        output: '${m['output'] ?? ''}',
        passed: m['passed'] == true,
        missing: (m['missing'] is List ? m['missing'] as List : const []).map((e) => '$e').toList(),
        forbidden: (m['forbidden'] is List ? m['forbidden'] as List : const []).map((e) => '$e').toList(),
      );

  /// Alasan gagal dalam satu kalimat; kosong bila lulus.
  String get failureReason {
    if (passed) return '';
    final parts = <String>[];
    if (output.trim().isEmpty) parts.add('jawaban kosong');
    if (missing.isNotEmpty) parts.add('tidak memuat: ${missing.join(', ')}');
    if (forbidden.isNotEmpty) parts.add('memuat kata terlarang: ${forbidden.join(', ')}');
    return parts.join('; ');
  }
}

/// Satu putaran eval.
class EvalRun {
  const EvalRun({required this.cases, this.ms = 0, this.preview = false});

  final List<EvalCaseResult> cases;
  final int ms;

  /// True bila dijalankan pada salinan yang sudah ditambal di memori (project tersimpan tidak berubah).
  final bool preview;

  int get total => cases.length;
  int get passedCount => cases.where((c) => c.passed).length;

  factory EvalRun.fromMap(Map<dynamic, dynamic> m) => EvalRun(
        cases: (m['cases'] is List ? m['cases'] as List : const []).whereType<Map>().map(EvalCaseResult.fromMap).toList(),
        ms: (m['ms'] is num) ? (m['ms'] as num).toInt() : 0,
        preview: m['preview'] == true,
      );
}

class EvalCompareRow {
  const EvalCompareRow(this.name, this.verdict, this.before, this.after);

  final String name;
  final EvalVerdict verdict;
  final EvalCaseResult before;
  final EvalCaseResult after;
}

/// Perbandingan dua putaran eval berdasarkan urutan kasus yang sama (seperti `EvalRunner.compare` di Kotlin).
class EvalComparison {
  const EvalComparison(this.rows, {this.mismatch = false});

  final List<EvalCompareRow> rows;

  /// True bila jumlah kasus berbeda (eval/cases.json diubah di antara dua putaran); hanya kasus bersama yang dibandingkan.
  final bool mismatch;

  int _count(EvalVerdict v) => rows.where((r) => r.verdict == v).length;
  int get improved => _count(EvalVerdict.improved);
  int get regressed => _count(EvalVerdict.regressed);
  int get stillPass => _count(EvalVerdict.stillPass);
  int get stillFail => _count(EvalVerdict.stillFail);
  bool get hasRegression => regressed > 0;
  int get total => rows.length;

  /// Kalimat ringkas yang jujur soal arti hasilnya.
  String get summary {
    if (rows.isEmpty) return 'Tidak ada kasus yang bisa dibandingkan.';
    final parts = <String>[
      if (improved > 0) '$improved membaik',
      if (regressed > 0) '$regressed memburuk',
      if (stillPass > 0) '$stillPass tetap lulus',
      if (stillFail > 0) '$stillFail tetap gagal',
    ];
    return '${parts.join(' · ')} (dari $total kasus)';
  }

  /// Saran singkat. Eval hanya memeriksa kata dan jumlah kasus biasanya kecil, jadi bunyinya sengaja hati-hati.
  String get advice {
    if (rows.isEmpty) return '';
    final tail = total < 5 ? ' Kasusnya hanya $total, jadi anggap ini petunjuk, bukan bukti.' : '';
    if (hasRegression) return 'Ada kasus yang memburuk. Periksa jawabannya sebelum menerapkan.$tail';
    if (improved > 0) return 'Ada yang membaik dan tidak ada yang memburuk menurut kasus uji.$tail';
    return 'Tidak ada perbedaan hasil lulus/gagal pada kasus uji.$tail';
  }
}

EvalComparison compareEval(EvalRun before, EvalRun after) {
  final n = before.cases.length < after.cases.length ? before.cases.length : after.cases.length;
  final rows = <EvalCompareRow>[];
  for (var i = 0; i < n; i++) {
    final b = before.cases[i];
    final a = after.cases[i];
    final verdict = !b.passed && a.passed
        ? EvalVerdict.improved
        : b.passed && !a.passed
            ? EvalVerdict.regressed
            : a.passed
                ? EvalVerdict.stillPass
                : EvalVerdict.stillFail;
    rows.add(EvalCompareRow(a.name.isEmpty ? 'kasus ${i + 1}' : a.name, verdict, b, a));
  }
  return EvalComparison(rows, mismatch: before.cases.length != after.cases.length);
}

// ---------------------------------------------------------------- Riwayat undo

/// Satu patch yang sudah diterima. [restoreText] = isi sebelum patch; [appliedText] = isi yang benar-benar tersimpan sesudahnya.
class AppliedPatch {
  const AppliedPatch({required this.path, required this.restoreText, required this.appliedText, required this.appliedAt, this.reason = ''});

  final String path;
  final String restoreText;
  final String appliedText;
  final DateTime appliedAt;
  final String reason;
}

/// Tumpukan patch yang sudah diterima. Pembatalan selalu dari yang terbaru (LIFO) supaya urutan perubahan pada
/// berkas yang sama tetap konsisten.
class CopilotHistory {
  final List<AppliedPatch> _items = [];

  /// Terlama di indeks 0, terbaru di akhir.
  List<AppliedPatch> get items => List.unmodifiable(_items);
  int get length => _items.length;
  bool get canUndo => _items.isNotEmpty;
  AppliedPatch? get last => _items.isEmpty ? null : _items.last;

  void push(AppliedPatch patch) => _items.add(patch);

  /// Keluarkan patch terbaru (setelah berhasil dibatalkan, atau saat pengguna melepasnya dari riwayat).
  AppliedPatch? pop() => _items.isEmpty ? null : _items.removeLast();

  void clear() => _items.clear();
}

/// Riwayat yang bertahan selama aplikasi hidup, supaya meninggalkan layar Copilot tidak menghilangkan kesempatan undo.
class CopilotSession {
  static final CopilotHistory history = CopilotHistory();
}

// ---------------------------------------------------------------- Diff bernomor

/// Satu baris tampilan diff dengan nomor baris lama/baru. [skipped] > 0 berarti penanda "N baris sama".
class NumberedDiffLine {
  const NumberedDiffLine(this.kind, this.text, {this.oldNo, this.newNo, this.skipped = 0});

  final DiffKind kind;
  final String text;
  final int? oldNo;
  final int? newNo;
  final int skipped;
}

/// Beri nomor pada seluruh hasil diff, lalu (bila [full] false) sisakan baris berubah plus [context] baris di sekitarnya.
/// Rentang baris sama yang dipangkas diganti satu penanda dengan jumlah barisnya.
List<NumberedDiffLine> numberDiff(DiffResult r, {int context = 2, bool full = false}) {
  final numbered = <NumberedDiffLine>[];
  var o = 1;
  var n = 1;
  for (final l in r.lines) {
    switch (l.kind) {
      case DiffKind.same:
        numbered.add(NumberedDiffLine(l.kind, l.text, oldNo: o++, newNo: n++));
      case DiffKind.del:
        numbered.add(NumberedDiffLine(l.kind, l.text, oldNo: o++));
      case DiffKind.add:
        numbered.add(NumberedDiffLine(l.kind, l.text, newNo: n++));
      case DiffKind.skip:
        break; // `lines` dari diffLines tidak pernah berisi skip
    }
  }
  if (full) return numbered;
  final keep = List<bool>.filled(numbered.length, false);
  for (var i = 0; i < numbered.length; i++) {
    if (numbered[i].kind == DiffKind.same) continue;
    for (var j = i - context; j <= i + context; j++) {
      if (j >= 0 && j < numbered.length) keep[j] = true;
    }
  }
  final out = <NumberedDiffLine>[];
  var skipped = 0;
  void flush() {
    if (skipped > 0) out.add(NumberedDiffLine(DiffKind.skip, '… $skipped baris sama …', skipped: skipped));
    skipped = 0;
  }

  for (var i = 0; i < numbered.length; i++) {
    if (keep[i]) {
      flush();
      out.add(numbered[i]);
    } else {
      skipped++;
    }
  }
  flush();
  return out;
}
