import 'dart:typed_data';

enum DiffKind { same, add, del, skip }

class DiffLine {
  const DiffLine(this.kind, this.text);
  final DiffKind kind;
  final String text;
}

class DiffResult {
  const DiffResult(this.lines, this.added, this.removed);
  final List<DiffLine> lines;
  final int added;
  final int removed;

  bool get unchanged => added == 0 && removed == 0;

  /// Tampilan ringkas: hanya baris berubah plus [context] baris di sekitarnya.
  /// Rentang baris sama yang panjang diganti satu penanda `skip`.
  List<DiffLine> view({int context = 2}) {
    final keep = List<bool>.filled(lines.length, false);
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].kind == DiffKind.same) continue;
      for (var j = i - context; j <= i + context; j++) {
        if (j >= 0 && j < lines.length) keep[j] = true;
      }
    }
    final out = <DiffLine>[];
    var skipped = 0;
    void flush() {
      if (skipped > 0) out.add(DiffLine(DiffKind.skip, '… $skipped baris sama …'));
      skipped = 0;
    }

    for (var i = 0; i < lines.length; i++) {
      if (keep[i]) {
        flush();
        out.add(lines[i]);
      } else {
        skipped++;
      }
    }
    flush();
    return out;
  }
}

/// Diff per baris (LCS). Awalan dan akhiran yang sama dipangkas dulu. Bila bagian tengah terlalu besar
/// (n x m di atas [maxCells]) dipakai cadangan sederhana: semua baris lama dihapus, semua baris baru ditambah.
DiffResult diffLines(String a, String b, {int maxCells = 4000000}) {
  final x = a.split('\n');
  final y = b.split('\n');
  var pre = 0;
  while (pre < x.length && pre < y.length && x[pre] == y[pre]) {
    pre++;
  }
  var suf = 0;
  while (suf < x.length - pre && suf < y.length - pre && x[x.length - 1 - suf] == y[y.length - 1 - suf]) {
    suf++;
  }
  final mx = x.sublist(pre, x.length - suf);
  final my = y.sublist(pre, y.length - suf);
  final out = <DiffLine>[for (var i = 0; i < pre; i++) DiffLine(DiffKind.same, x[i])];
  var added = 0;
  var removed = 0;
  final n = mx.length;
  final m = my.length;

  if (n * m > maxCells) {
    for (final l in mx) {
      out.add(DiffLine(DiffKind.del, l));
      removed++;
    }
    for (final l in my) {
      out.add(DiffLine(DiffKind.add, l));
      added++;
    }
  } else {
    final w = m + 1;
    final t = Int32List((n + 1) * w);
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        if (mx[i] == my[j]) {
          t[i * w + j] = t[(i + 1) * w + j + 1] + 1;
        } else {
          final down = t[(i + 1) * w + j];
          final right = t[i * w + j + 1];
          t[i * w + j] = down >= right ? down : right;
        }
      }
    }
    var i = 0;
    var j = 0;
    while (i < n && j < m) {
      if (mx[i] == my[j]) {
        out.add(DiffLine(DiffKind.same, mx[i]));
        i++;
        j++;
      } else if (t[(i + 1) * w + j] >= t[i * w + j + 1]) {
        out.add(DiffLine(DiffKind.del, mx[i]));
        removed++;
        i++;
      } else {
        out.add(DiffLine(DiffKind.add, my[j]));
        added++;
        j++;
      }
    }
    while (i < n) {
      out.add(DiffLine(DiffKind.del, mx[i++]));
      removed++;
    }
    while (j < m) {
      out.add(DiffLine(DiffKind.add, my[j++]));
      added++;
    }
  }

  for (var k = x.length - suf; k < x.length; k++) {
    out.add(DiffLine(DiffKind.same, x[k]));
  }
  return DiffResult(out, added, removed);
}
