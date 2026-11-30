import 'package:flutter/material.dart';

import 'bridge.dart';
import 'copilot_diff_view.dart';
import 'copilot_logic.dart';
import 'errors.dart';
import 'theme.dart';

/// Tab Copilot di pohon file Edit AI (AI & DATA → Copilot).
/// Alur: minta saran → baca diff berwarna per berkas → (opsional) uji usulan dengan eval sebelum/sesudah →
/// terapkan atau tolak → batalkan bertingkat dari Riwayat patch. Copilot tidak pernah menulis sendiri: setiap
/// patch butuh centang tinjau dan tombol Terapkan dari pengguna.
class CopilotPage extends StatefulWidget {
  const CopilotPage({super.key, required this.onLog, this.initialComplaint = '', this.initialSample = '', this.initialFocus = '', this.onProjectChanged});

  final void Function(String level, String message) onLog;
  final String initialComplaint;
  final String initialSample;

  /// Path berkas yang sedang dibuka di editor; dikirim sebagai fokus agar Copilot mengutamakannya (kosong = tidak ada).
  final String initialFocus;

  /// Dipanggil setelah project tersimpan berubah (terapkan atau batalkan) agar engine/editor memuat ulang.
  final VoidCallback? onProjectChanged;

  @override
  State<CopilotPage> createState() => _CopilotPageState();
}

class _CopilotPageState extends State<CopilotPage> {
  final _complaint = TextEditingController();
  final _sample = TextEditingController();
  late String _focus = widget.initialFocus;

  bool _busy = false;
  String _busyLabel = '';
  String _status = '';
  String _reason = '';

  List<CopilotChange> _changes = [];
  final Set<String> _reviewed = {};

  /// Eval project tersimpan saat ini (dasar pembanding "sebelum").
  EvalRun? _baseline;

  /// Hasil eval pratinjau per path (project ditambal di memori) dan perbandingannya dengan [_baseline].
  final Map<String, EvalRun> _previews = {};
  final Map<String, EvalComparison> _compare = {};

  /// Eval terakhir sebelum patch pertama diterima, dan perbandingannya dengan eval sesudah penerapan.
  EvalRun? _beforeApply;
  EvalComparison? _postApply;

  CopilotHistory get _history => CopilotSession.history;

  // Diff LCS tidak perlu dihitung ulang tiap build; kunci memakai identitas objek usulan.
  final Map<CopilotChange, String?> _statCache = {};
  String? _stat(CopilotChange c) => _statCache.putIfAbsent(c, () => changeStat(c));

  @override
  void initState() {
    super.initState();
    _complaint.text = widget.initialComplaint;
    _sample.text = widget.initialSample;
  }

  @override
  void dispose() {
    _complaint.dispose();
    _sample.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ infrastruktur

  Future<void> _run(String label, Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = label;
      _status = '';
    });
    try {
      await task();
    } catch (e) {
      widget.onLog('ERROR', '$e');
      if (mounted) setState(() => _status = 'Gagal: ${friendlyError(e)}');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '';
        });
      }
    }
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    return result == true;
  }

  Future<EvalRun> _evalSaved() async => EvalRun.fromMap(await Bridge.copilotEval());

  /// Project tersimpan berubah: dasar pembanding lama tidak berlaku lagi. [snapshotBefore] true hanya saat patch PERTAMA
  /// diterima (riwayat masih kosong): eval terakhir saat itu disimpan sebagai "sebelum penerapan".
  void _afterProjectChanged({bool snapshotBefore = false}) {
    if (snapshotBefore) _beforeApply = _baseline;
    _baseline = null;
    _previews.clear();
    _compare.clear();
    _postApply = null;
  }

  // ------------------------------------------------------------ saran

  Future<void> _suggest() async {
    if (_complaint.text.trim().isEmpty) {
      setState(() => _status = 'Jelaskan dulu masalah yang ingin diperbaiki.');
      return;
    }
    await _run('Meminta saran dari model…', () async {
      final result = await Bridge.copilotSuggest(_complaint.text, _sample.text, _focus);
      if (!mounted) return;
      final changes = parseChanges(result['changes']);
      setState(() {
        _changes = changes;
        _reviewed.clear();
        _previews.clear();
        _compare.clear();
        _reason = '${result['reason'] ?? ''}'.trim();
        _status = changes.isEmpty ? 'Tidak ada perubahan yang diusulkan.' : '';
      });
    });
  }

  // ------------------------------------------------------------ eval

  Future<void> _runBaseline() => _run('Menjalankan eval…', () async {
        final run = await _evalSaved();
        if (!mounted) return;
        setState(() {
          _baseline = run;
          _previews.clear();
          _compare.clear();
        });
      });

  Future<void> _previewChange(CopilotChange c) => _run('Menguji usulan ${c.path}…', () async {
        final hadBaseline = _baseline != null;
        if (!hadBaseline && mounted) setState(() => _busyLabel = 'Eval sebelum perubahan…');
        final EvalRun base = _baseline ?? await _evalSaved();
        if (mounted) setState(() => _busyLabel = 'Eval sesudah perubahan (belum disimpan)…');
        final after = EvalRun.fromMap(await Bridge.copilotEval(path: c.path, oldText: c.oldText, newText: c.newText));
        if (!mounted) return;
        setState(() {
          _baseline = base;
          _previews[c.path] = after;
          _compare[c.path] = compareEval(base, after);
        });
      });

  Future<void> _evalAfterApply() => _run('Menjalankan eval sesudah penerapan…', () async {
        final after = await _evalSaved();
        if (!mounted) return;
        final before = _beforeApply;
        setState(() {
          _baseline = after;
          _previews.clear();
          _compare.clear();
          _postApply = before == null ? null : compareEval(before, after);
          if (before == null) {
            _status = 'Eval selesai, tetapi tidak ada eval sebelum penerapan untuk dibandingkan. Jalankan eval sebelum menerapkan patch berikutnya.';
          }
        });
      });

  // ------------------------------------------------------------ terapkan / tolak

  void _reject(CopilotChange c) {
    setState(() {
      _changes = _changes.where((x) => x.path != c.path).toList();
      _reviewed.remove(c.path);
      _previews.remove(c.path);
      _compare.remove(c.path);
      _status = 'Usulan untuk ${c.path} ditolak. Berkas tidak diubah.';
    });
  }

  void _rejectAll() {
    final n = _changes.length;
    setState(() {
      _changes = [];
      _reviewed.clear();
      _previews.clear();
      _compare.clear();
      _status = '$n usulan ditolak. Berkas tidak diubah.';
    });
  }

  Future<void> _applyOne(CopilotChange c) async {
    final cmp = _compare[c.path];
    if (cmp != null && cmp.hasRegression) {
      final ok = await _confirm('Ada ${cmp.regressed} kasus yang memburuk', 'Menurut eval, patch untuk ${c.path} membuat sebagian kasus uji gagal. Tetap terapkan?', 'Terapkan');
      if (!ok || !mounted) return;
    }
    await _run('Menerapkan ${c.path}…', () async {
      final wasEmpty = !_history.canUndo;
      final r = await Bridge.copilotApply(c.path, c.oldText, c.newText ?? '');
      _history.push(AppliedPatch(
        path: c.path,
        restoreText: c.oldText,
        appliedText: '${r['appliedText'] ?? c.newText ?? ''}',
        appliedAt: DateTime.now(),
        reason: c.reason,
      ));
      widget.onProjectChanged?.call();
      if (!mounted) return;
      setState(() {
        _changes = _changes.where((x) => x.path != c.path).toList();
        _reviewed.remove(c.path);
        _afterProjectChanged(snapshotBefore: wasEmpty);
        _status = 'Patch ${c.path} diterapkan. Bisa dibatalkan dari Riwayat patch.';
      });
    });
  }

  Future<void> _applyReviewed() async {
    final list = applicable(_changes, _reviewed);
    if (list.isEmpty) return;
    final worse = list.where((c) => _compare[c.path]?.hasRegression == true).map((c) => c.path).toList();
    if (worse.isNotEmpty) {
      final ok = await _confirm('Ada kasus yang memburuk', 'Eval menunjukkan kasus memburuk untuk: ${worse.join(', ')}. Tetap terapkan semua patch yang ditinjau?', 'Terapkan semua');
      if (!ok || !mounted) return;
    }
    await _run('Menerapkan ${list.length} patch…', () async {
      final wasEmpty = !_history.canUndo;
      final done = <String>[];
      final failed = <String>[];
      for (final c in list) {
        try {
          final r = await Bridge.copilotApply(c.path, c.oldText, c.newText ?? '');
          _history.push(AppliedPatch(
            path: c.path,
            restoreText: c.oldText,
            appliedText: '${r['appliedText'] ?? c.newText ?? ''}',
            appliedAt: DateTime.now(),
            reason: c.reason,
          ));
          done.add(c.path);
        } catch (e) {
          widget.onLog('ERROR', '${c.path}: $e');
          failed.add('${c.path}: ${friendlyError(e)}');
        }
      }
      if (done.isNotEmpty) widget.onProjectChanged?.call();
      if (!mounted) return;
      setState(() {
        _changes = _changes.where((x) => !done.contains(x.path)).toList();
        for (final p in done) {
          _reviewed.remove(p);
        }
        if (done.isNotEmpty) _afterProjectChanged(snapshotBefore: wasEmpty);
        _status = '${done.length} patch diterapkan.${failed.isEmpty ? '' : '\nGagal:\n${failed.join('\n')}'}';
      });
    });
  }

  // ------------------------------------------------------------ undo bertingkat

  Future<void> _undoLast() async {
    final p = _history.last;
    if (p == null) return;
    await _run('Membatalkan ${p.path}…', () async {
      await Bridge.copilotUndo(p.path, p.appliedText, p.restoreText);
      _history.pop();
      widget.onProjectChanged?.call();
      if (!mounted) return;
      setState(() {
        _afterProjectChanged();
        if (!_history.canUndo) _beforeApply = null;
        _status = 'Patch ${p.path} dibatalkan; isi lama dipulihkan.';
      });
    });
  }

  Future<void> _undoAll() async {
    if (!_history.canUndo) return;
    final ok = await _confirm('Batalkan semua patch?', 'Semua ${_history.length} patch Copilot di riwayat dibatalkan, dari yang terbaru. Berhenti di patch yang tidak bisa dibatalkan.', 'Batalkan semua');
    if (!ok || !mounted) return;
    await _run('Membatalkan semua patch…', () async {
      var undone = 0;
      String? stopped;
      while (_history.canUndo) {
        final p = _history.last!;
        try {
          await Bridge.copilotUndo(p.path, p.appliedText, p.restoreText);
          _history.pop();
          undone++;
        } catch (e) {
          widget.onLog('ERROR', '${p.path}: $e');
          stopped = '${p.path}: ${friendlyError(e)}';
          break;
        }
      }
      if (undone > 0) widget.onProjectChanged?.call();
      if (!mounted) return;
      setState(() {
        if (undone > 0) _afterProjectChanged();
        if (!_history.canUndo) _beforeApply = null;
        _status = '$undone patch dibatalkan.${stopped == null ? '' : '\nBerhenti di $stopped'}';
      });
    });
  }

  Future<void> _dropLast() async {
    final p = _history.last;
    if (p == null) return;
    final ok = await _confirm('Lepas dari riwayat?', 'Patch ${p.path} dihapus dari riwayat tanpa mengubah berkas. Pakai ini bila berkas sudah Anda edit sendiri dan undo otomatis ditolak.', 'Lepas');
    if (!ok || !mounted) return;
    setState(() {
      _history.pop();
      if (!_history.canUndo) _beforeApply = null;
      _status = 'Patch ${p.path} dilepas dari riwayat. Berkas tidak diubah.';
    });
  }

  // ------------------------------------------------------------ tampilan

  Widget _card(String title, String detail, {Widget? child, IconData? icon}) => Card(
        color: panel,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (icon != null) ...[Icon(icon, color: purple), const SizedBox(width: 9)],
              Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
            ]),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(detail, style: const TextStyle(color: muted, height: 1.4, fontSize: 12)),
            ],
            if (child != null) ...[const SizedBox(height: 14), child],
          ]),
        ),
      );

  Color _verdictColor(EvalVerdict v) => switch (v) {
        EvalVerdict.improved => green,
        EvalVerdict.regressed => errorRed,
        EvalVerdict.stillPass => blue,
        EvalVerdict.stillFail => amber,
      };

  IconData _verdictIcon(EvalVerdict v) => switch (v) {
        EvalVerdict.improved => Icons.trending_up,
        EvalVerdict.regressed => Icons.trending_down,
        EvalVerdict.stillPass => Icons.check_circle_outline,
        EvalVerdict.stillFail => Icons.remove_circle_outline,
      };

  Widget _mono(String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(8),
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(6)),
        child: SelectableText(text.trim().isEmpty ? '(kosong)' : text, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.4)),
      );

  Widget _expandable({required Widget title, required List<Widget> children}) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 6),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: title,
          children: children,
        ),
      );

  /// Hasil satu putaran eval: lulus x/y, lalu per kasus (ketuk untuk melihat jawaban model).
  Widget _evalRunView(EvalRun run) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
        'Lulus ${run.passedCount} dari ${run.total} kasus${run.ms > 0 ? ' · ${(run.ms / 1000).toStringAsFixed(1)} dtk' : ''}',
        key: const ValueKey('copilot-eval-summary'),
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: run.passedCount == run.total ? green : amber),
      ),
      for (final c in run.cases)
        _expandable(
          title: Row(children: [
            Icon(c.passed ? Icons.check_circle_outline : Icons.cancel_outlined, size: 16, color: c.passed ? green : errorRed),
            const SizedBox(width: 8),
            Expanded(child: Text(c.name.isEmpty ? '(tanpa nama)' : c.name, style: const TextStyle(fontSize: 12))),
          ]),
          children: [
            if (!c.passed) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(c.failureReason, style: const TextStyle(color: amber, fontSize: 11))),
            _mono(c.output),
          ],
        ),
    ]);
  }

  /// Perbandingan sebelum/sesudah: ringkasan, saran hati-hati, lalu tiap kasus dengan jawaban kedua sisi.
  Widget _comparisonView(EvalComparison cmp, {required String beforeLabel, required String afterLabel}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
        cmp.summary,
        key: const ValueKey('copilot-compare-summary'),
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: cmp.hasRegression ? errorRed : (cmp.improved > 0 ? green : muted)),
      ),
      if (cmp.advice.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(cmp.advice, style: const TextStyle(color: muted, fontSize: 11, height: 1.4))),
      if (cmp.mismatch)
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Text('Jumlah kasus berbeda antara dua putaran (eval/cases.json berubah); hanya kasus bersama yang dibandingkan.', style: TextStyle(color: amber, fontSize: 11)),
        ),
      for (final r in cmp.rows)
        _expandable(
          title: Row(children: [
            Icon(_verdictIcon(r.verdict), size: 16, color: _verdictColor(r.verdict)),
            const SizedBox(width: 8),
            Expanded(child: Text(r.name, style: const TextStyle(fontSize: 12))),
            Text(verdictLabel(r.verdict), style: TextStyle(fontSize: 11, color: _verdictColor(r.verdict), fontWeight: FontWeight.w600)),
          ]),
          children: [
            Text('$beforeLabel (${r.before.passed ? 'lulus' : 'gagal'})', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            _mono(r.before.output),
            Text('$afterLabel (${r.after.passed ? 'lulus' : 'gagal'})', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            _mono(r.after.output),
            if (!r.after.passed) Text(r.after.failureReason, style: const TextStyle(color: amber, fontSize: 11)),
          ],
        ),
    ]);
  }

  Widget _changeCard(CopilotChange c) {
    final reviewed = _reviewed.contains(c.path);
    final canApply = c.valid && !c.unchanged;
    final cmp = _compare[c.path];
    return Card(
      key: ValueKey('copilot-change-${c.path}'),
      color: panel2,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(c.path, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
            if (_stat(c) != null) Text(_stat(c)!, style: const TextStyle(fontSize: 11, color: muted)),
          ]),
          if (c.reason.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Alasan: ${c.reason}', style: const TextStyle(fontSize: 11, color: muted))),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              c.valid ? (c.unchanged ? 'Isi sama dengan berkas sekarang; tidak ada yang diterapkan.' : 'Patch valid') : (c.error ?? 'Usulan kosong'),
              style: TextStyle(color: c.valid && !c.unchanged ? green : amber, fontSize: 11),
            ),
          ),
          if (c.valid) ...[
            const SizedBox(height: 8),
            DiffView(before: c.oldText, after: c.newText ?? ''),
          ],
          if (canApply) ...[
            const SizedBox(height: 10),
            if (cmp != null) ...[
              const Text('Eval sebelum → sesudah', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
              const SizedBox(height: 2),
              _comparisonView(cmp, beforeLabel: 'Sebelum', afterLabel: 'Sesudah (usulan)'),
            ] else
              const Text('Belum diuji. "Uji usulan" menjalankan kasus di eval/cases.json dengan dan tanpa patch ini, tanpa menyimpan apa pun.', style: TextStyle(color: muted, fontSize: 11, height: 1.4)),
            CheckboxListTile(
              key: ValueKey('copilot-review-${c.path}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: reviewed,
              title: const Text('Saya sudah meninjau diff dan hasil eval usulan ini', style: TextStyle(fontSize: 11)),
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                        if (v == true) {
                          _reviewed.add(c.path);
                        } else {
                          _reviewed.remove(c.path);
                        }
                      }),
            ),
            Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 4, children: [
              OutlinedButton.icon(
                key: ValueKey('copilot-test-${c.path}'),
                onPressed: _busy ? null : () => _previewChange(c),
                icon: const Icon(Icons.science_outlined, size: 16),
                label: const Text('Uji usulan'),
              ),
              TextButton(key: ValueKey('copilot-reject-${c.path}'), onPressed: _busy ? null : () => _reject(c), child: const Text('Tolak')),
              FilledButton(key: ValueKey('copilot-apply-${c.path}'), onPressed: _busy || !reviewed ? null : () => _applyOne(c), child: const Text('Terapkan')),
            ]),
          ] else
            Align(alignment: Alignment.centerRight, child: TextButton(onPressed: _busy ? null : () => _reject(c), child: const Text('Buang'))),
        ]),
      ),
    );
  }

  String _hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _historyCard() {
    final items = _history.items.reversed.toList(); // terbaru di atas
    return _card(
      'Riwayat patch (batalkan)',
      'Patch yang sudah Anda terima. Pembatalan selalu dari yang terbaru. Ditolak otomatis bila berkas sudah Anda edit lagi, supaya suntingan Anda tidak tertimpa.',
      icon: Icons.history,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < items.length; i++)
          _expandable(
            title: Row(children: [
              Icon(i == 0 ? Icons.undo : Icons.circle_outlined, size: 14, color: i == 0 ? purple : muted),
              const SizedBox(width: 8),
              Expanded(child: Text(items[i].path, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
              Text(_hhmm(items[i].appliedAt), style: const TextStyle(fontSize: 11, color: muted)),
            ]),
            children: [
              if (items[i].reason.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('Alasan: ${items[i].reason}', style: const TextStyle(fontSize: 11, color: muted))),
              DiffView(before: items[i].restoreText, after: items[i].appliedText, maxHeight: 220, afterLabel: 'Diterapkan'),
            ],
          ),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          FilledButton.tonalIcon(
            key: const ValueKey('copilot-undo-last'),
            onPressed: _busy || !_history.canUndo ? null : _undoLast,
            icon: const Icon(Icons.undo, size: 16),
            label: const Text('Batalkan terakhir'),
          ),
          OutlinedButton(key: const ValueKey('copilot-undo-all'), onPressed: _busy || _history.length < 2 ? null : _undoAll, child: const Text('Batalkan semua')),
          TextButton(key: const ValueKey('copilot-drop-last'), onPressed: _busy || !_history.canUndo ? null : _dropLast, child: const Text('Lepas dari riwayat')),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final toApply = applicable(_changes, _reviewed);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_busy)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 4),
            Text(_busyLabel, key: const ValueKey('copilot-busy'), style: const TextStyle(fontSize: 11, color: muted)),
          ]),
        ),
      _card(
        'Copilot konfigurasi',
        'Saran dibuat oleh model lokal aktif. Copilot tidak menulis otomatis: setiap patch ditinjau sebagai diff, bisa diuji dengan eval, lalu diterima atau ditolak per berkas.',
        icon: Icons.auto_awesome_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _complaint, maxLines: 3, decoration: const InputDecoration(labelText: 'Keluhan / target perbaikan', hintText: 'Jawaban terlalu panjang dan sering mengulang…')),
          TextField(controller: _sample, maxLines: 3, decoration: const InputDecoration(labelText: 'Contoh output (opsional)')),
          if (_focus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: InputChip(
                  key: const ValueKey('copilot-focus'),
                  avatar: const Icon(Icons.description_outlined, size: 16),
                  label: Text('Fokus: $_focus', style: const TextStyle(fontSize: 11)),
                  onDeleted: _busy ? null : () => setState(() => _focus = ''),
                ),
              ),
            ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(key: const ValueKey('copilot-suggest'), onPressed: _busy ? null : _suggest, icon: const Icon(Icons.lightbulb_outline), label: const Text('Minta saran')),
          ),
        ]),
      ),
      _card(
        'Uji kualitas (eval)',
        'Menjalankan kasus di eval/cases.json dengan temperature 0 dan seed tetap. Eval hanya memeriksa kata wajib/terlarang, jadi hasilnya petunjuk, bukan bukti kualitas. Jumlah kasus yang kecil membuat selisih mudah terjadi karena kebetulan.',
        icon: Icons.fact_check_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('copilot-eval-baseline'),
              onPressed: _busy ? null : _runBaseline,
              icon: const Icon(Icons.play_arrow_outlined, size: 18),
              label: Text(_baseline == null ? 'Jalankan eval sekarang' : 'Ulangi eval'),
            ),
          ),
          if (_baseline != null) ...[const SizedBox(height: 8), _evalRunView(_baseline!)],
        ]),
      ),
      if (_changes.isNotEmpty)
        _card(
          'Usulan perubahan (${_changes.length})',
          _reason.isEmpty ? 'Tinjau diff tiap berkas.' : _reason,
          icon: Icons.difference_outlined,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final c in _changes) _changeCard(c),
            const SizedBox(height: 4),
            Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 4, children: [
              TextButton(key: const ValueKey('copilot-reject-all'), onPressed: _busy ? null : _rejectAll, child: const Text('Tolak semua')),
              FilledButton(
                key: const ValueKey('copilot-apply-reviewed'),
                onPressed: _busy || toApply.isEmpty ? null : _applyReviewed,
                child: Text('Terapkan yang ditinjau (${toApply.length})'),
              ),
            ]),
          ]),
        ),
      if (_history.canUndo) _historyCard(),
      if (_history.canUndo)
        _card(
          'Eval sesudah penerapan',
          _beforeApply == null
              ? 'Tidak ada eval sebelum penerapan untuk dibandingkan. Lain kali jalankan eval atau "Uji usulan" sebelum menerapkan.'
              : 'Membandingkan eval project sekarang dengan eval terakhir sebelum patch pertama diterima.',
          icon: Icons.compare_arrows,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('copilot-eval-after'),
                onPressed: _busy ? null : _evalAfterApply,
                icon: const Icon(Icons.play_arrow_outlined, size: 18),
                label: const Text('Jalankan eval sesudah'),
              ),
            ),
            if (_postApply != null) ...[
              const SizedBox(height: 8),
              _comparisonView(_postApply!, beforeLabel: 'Sebelum penerapan', afterLabel: 'Sesudah penerapan'),
            ],
          ]),
        ),
      if (_status.isNotEmpty)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(9)),
          child: SelectableText(_status, key: const ValueKey('copilot-status'), style: const TextStyle(fontSize: 11, height: 1.4)),
        ),
      const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('Berkas kunci API, kasus eval, serta model, LoRA, ops, dan training tidak bisa diubah Copilot. Belum diuji di perangkat dengan model nyata.', style: TextStyle(fontSize: 11, color: muted)),
      ),
    ]);
  }
}
