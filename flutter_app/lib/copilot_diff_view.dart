import 'package:flutter/material.dart';

import 'copilot_logic.dart';
import 'line_diff.dart';
import 'theme.dart';
import 'vscode_theme.dart';

enum DiffMode { diff, before, after }

/// Tampilan perubahan satu berkas: diff per baris berwarna (hijau tambah, merah hapus) dengan nomor baris lama/baru,
/// ringkasan +N −M, serta pilihan melihat teks Sebelum atau Usulan utuh. Hanya menampilkan; tidak mengubah apa pun.
class DiffView extends StatefulWidget {
  const DiffView({super.key, required this.before, required this.after, this.maxRows = 300, this.maxHeight = 320, this.afterLabel = 'Usulan'});

  final String before;
  final String after;

  /// Batas baris yang digambar supaya HP tetap lancar; sisanya diberi penanda.
  final int maxRows;
  final double maxHeight;

  /// Nama segmen untuk teks sesudah ('Usulan' di saran, 'Diterapkan' di riwayat).
  final String afterLabel;

  @override
  State<DiffView> createState() => _DiffViewState();
}

class _DiffViewState extends State<DiffView> {
  DiffMode _mode = DiffMode.diff;
  bool _full = false;
  late DiffResult _diff;

  @override
  void initState() {
    super.initState();
    _diff = diffLines(widget.before, widget.after);
  }

  @override
  void didUpdateWidget(covariant DiffView old) {
    super.didUpdateWidget(old);
    if (old.before != widget.before || old.after != widget.after) _diff = diffLines(widget.before, widget.after);
  }

  Color? _bg(DiffKind k) => switch (k) {
        DiffKind.add => green.withOpacity(.16),
        DiffKind.del => errorRed.withOpacity(.16),
        _ => null,
      };

  String _mark(DiffKind k) => switch (k) {
        DiffKind.add => '+',
        DiffKind.del => '-',
        _ => ' ',
      };

  Widget _numCell(int? n, int width) => SizedBox(
        width: width * 7.0 + 8,
        child: Text(n == null ? '' : '$n', textAlign: TextAlign.right, style: const TextStyle(fontFamily: 'monospace', fontSize: 10, height: 1.4, color: vsIconIdle)),
      );

  Widget _row(NumberedDiffLine r, int digits, int occurrence) {
    final skip = r.kind == DiffKind.skip;
    return Container(
      key: ValueKey('diff-row-${r.kind.name}${occurrence == 1 ? '' : '-$occurrence'}'),
      color: _bg(r.kind),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (!skip) ...[_numCell(r.oldNo, digits), _numCell(r.newNo, digits), const SizedBox(width: 6)],
        Text(
          skip ? r.text : '${_mark(r.kind)} ${r.text}',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            height: 1.4,
            color: skip ? vsIconIdle : const Color(0xFFD7DEFF),
            fontStyle: skip ? FontStyle.italic : FontStyle.normal,
          ),
        ),
      ]),
    );
  }

  Widget _plain(String text) => Padding(
        padding: const EdgeInsets.all(8),
        child: Text(text.isEmpty ? '(kosong)' : text, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.4, color: Color(0xFFD7DEFF))),
      );

  Widget _body() {
    switch (_mode) {
      case DiffMode.before:
        return _plain(widget.before);
      case DiffMode.after:
        return _plain(widget.after);
      case DiffMode.diff:
        if (_diff.unchanged) {
          return const Padding(padding: EdgeInsets.all(12), child: Text('Tidak ada perubahan.', style: TextStyle(color: vsIconIdle, fontSize: 12)));
        }
        final rows = numberDiff(_diff, full: _full);
        final shown = rows.length > widget.maxRows ? rows.sublist(0, widget.maxRows) : rows;
        final digits = '${_diff.lines.length}'.length;
        final occurrences = <DiffKind, int>{};
        final rowWidgets = <Widget>[];
        for (final r in shown) {
          final occurrence = (occurrences[r.kind] ?? 0) + 1;
          occurrences[r.kind] = occurrence;
          rowWidgets.add(_row(r, digits, occurrence));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ...rowWidgets,
          if (rows.length > widget.maxRows)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('… ${rows.length - widget.maxRows} baris lagi tidak ditampilkan …', style: const TextStyle(color: vsIconIdle, fontSize: 11)),
            ),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 4, children: [
        Text('+${_diff.added}', key: const ValueKey('diff-added'), style: const TextStyle(color: green, fontSize: 12, fontWeight: FontWeight.w700)),
        Text('−${_diff.removed}', key: const ValueKey('diff-removed'), style: const TextStyle(color: errorRed, fontSize: 12, fontWeight: FontWeight.w700)),
        SegmentedButton<DiffMode>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact, textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11))),
          segments: [
            const ButtonSegment(value: DiffMode.diff, label: Text('Diff')),
            const ButtonSegment(value: DiffMode.before, label: Text('Sebelum')),
            ButtonSegment(value: DiffMode.after, label: Text(widget.afterLabel)),
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),
      ]),
      if (_mode == DiffMode.diff && !_diff.unchanged)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
            onPressed: () => setState(() => _full = !_full),
            child: Text(_full ? 'Ringkas' : 'Tampilkan semua baris', style: const TextStyle(fontSize: 11)),
          ),
        ),
      const SizedBox(height: 4),
      Container(
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        decoration: BoxDecoration(color: vsEditorBg, border: Border.all(color: vsBorder), borderRadius: BorderRadius.circular(8)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                // Latar baris selalu selebar layar, dan baris panjang bisa digeser mendatar.
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: box.maxWidth),
                  child: IntrinsicWidth(child: _body()),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}
