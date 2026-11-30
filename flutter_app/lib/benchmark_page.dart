import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'benchmark_ab_page.dart';
import 'benchmark_logic.dart';
import 'errors.dart';
import 'theme.dart';

const _bench = MethodChannel('neuron/bench');

/// Panggilan ke BenchBridge.kt (android/app/src/main/kotlin/com/neuron/engine/BenchBridge.kt).
class BenchApi {
  static Future<Map<String, dynamic>> info() async =>
      Map<String, dynamic>.from(await _bench.invokeMapMethod<String, dynamic>('info') ?? const <String, dynamic>{});

  static Future<BenchSampleD> run(int pp, int tg) async =>
      BenchSampleD.fromMap(await _bench.invokeMapMethod<String, dynamic>('run', {'pp': pp, 'tg': tg}) ?? const <String, dynamic>{});

  static Future<void> setThreads(int n) async => _bench.invokeMethod<dynamic>('setThreads', {'threads': n});
  static Future<void> applyThreads(int n) async => _bench.invokeMethod<dynamic>('applyThreads', {'threads': n});

  static Future<List<String>> qualityList() async =>
      List<String>.from(await _bench.invokeListMethod<dynamic>('qualityList') ?? const []);

  static Future<QualityRow> qualityRun(int index) async =>
      QualityRow.fromMap(await _bench.invokeMapMethod<String, dynamic>('qualityRun', {'index': index}) ?? const <String, dynamic>{});

  static Future<void> cancel() async => _bench.invokeMethod<dynamic>('cancel');

  static Future<Map<String, dynamic>> accelInfo() async =>
      Map<String, dynamic>.from(await _bench.invokeMapMethod<String, dynamic>('accelInfo') ?? const <String, dynamic>{});

  static Future<AccelResult> accelRun(String backend, int gpuLayers) async => AccelResult.fromMap(
      await _bench.invokeMapMethod<String, dynamic>('accelRun', {'backend': backend, 'gpuLayers': gpuLayers}) ?? const <String, dynamic>{});

  static Future<void> accelRestore() async => _bench.invokeMethod<dynamic>('accelRestore');
  static Future<void> applyAccel(String backend, int gpuLayers) async =>
      _bench.invokeMethod<dynamic>('applyAccel', {'backend': backend, 'gpuLayers': gpuLayers});
}

/// Benchmark model aktif: kecepatan prefill/generate (median beberapa putaran), auto-tune thread, uji kualitas mini,
/// perkiraan muat di RAM, riwayat, dan ekspor. Semua berjalan di perangkat; tidak ada data yang dikirim keluar.
class BenchmarkPage extends StatefulWidget {
  const BenchmarkPage({super.key, required this.onLog, this.onOpenAb});
  final void Function(String level, String message) onLog;

  /// Dipanggil untuk membuka Benchmark A/B sebagai tab di Edit AI. Null = layar penuh terpisah.
  final VoidCallback? onOpenAb;

  @override
  State<BenchmarkPage> createState() => _BenchmarkPageState();
}

class _BenchmarkPageState extends State<BenchmarkPage> {
  Map<String, dynamic> _info = const {};
  List<BenchRecord> _history = const [];
  BenchPreset _preset = BenchPreset.standar;
  bool _busy = false;
  bool _cancel = false;
  String _status = '';
  BenchRecord? _last;
  Map<int, double> _tune = const {};
  int? _tuneBest;
  Map<String, double> _accel = const {};
  Map<String, String> _accelNotes = const {};
  Map<String, int> _accelLayers = const {};
  Map<String, String> _accelLabels = const {};
  String? _accelBest;
  List<QualityRow> _quality = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final info = await BenchApi.info();
      final hist = await loadBenchHistory();
      if (!mounted) return;
      setState(() {
        _info = info;
        _history = hist;
      });
    } catch (e) {
      if (mounted) setState(() => _status = friendlyError(e));
    }
  }

  int _int(String k) => (_info[k] as num?)?.toInt() ?? 0;
  String get _model => _info['model'] as String? ?? '';
  bool get _ready => _model.isNotEmpty && _info['nativeAvailable'] == true;

  Future<void> _guard(String name, Future<void> Function() body) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _cancel = false;
      _status = '$name: memuat model…';
    });
    try {
      await body();
    } catch (e) {
      widget.onLog('ERROR', 'Benchmark: ${friendlyError(e)}');
      if (mounted) setState(() => _status = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      _load();
    }
  }

  Future<void> _stop() async {
    setState(() {
      _cancel = true;
      _status = 'Menghentikan…';
    });
    await BenchApi.cancel();
  }

  Future<void> _runSpeed() => _guard('Benchmark', () async {
        final s = benchSetup(_preset);
        if (s.warmup) {
          setState(() => _status = 'Pemanasan…');
          await BenchApi.run(s.pp < 64 ? s.pp : 64, 8);
        }
        final samples = <BenchSampleD>[];
        for (var i = 0; i < s.reps && !_cancel; i++) {
          setState(() => _status = 'Putaran ${i + 1}/${s.reps}… (pp${s.pp} / tg${s.tg})');
          final r = await BenchApi.run(s.pp, s.tg);
          if (!_cancel) samples.add(r);
        }
        if (samples.isEmpty) {
          setState(() => _status = 'Dibatalkan.');
          return;
        }
        final info = await BenchApi.info(); // muat ulang: nilai hardware sesudah model benar-benar dimuat
        final rec = summarize(
          samples: samples,
          ts: DateTime.now().toIso8601String(),
          model: info['model'] as String? ?? _model,
          pp: s.pp,
          tg: s.tg,
          device: info['device'] as String? ?? '',
          modelBytes: (info['modelBytes'] as num?)?.toInt() ?? 0,
          backend: backendLabel(info['backend'] as String? ?? '', (info['gpuLayers'] as num?)?.toInt() ?? 0),
          threads: (info['threads'] as num?)?.toInt() ?? 0,
          gpuLayers: (info['gpuLayers'] as num?)?.toInt() ?? 0,
          batch: (info['batch'] as num?)?.toInt() ?? 0,
          flashAttn: info['flashAttn'] == true,
          kvType: info['kvType'] as String? ?? 'f16',
          nCtx: (info['nCtx'] as num?)?.toInt() ?? 0,
        );
        final next = addRecord(_history, rec);
        await saveBenchHistory(next);
        widget.onLog('INFO', 'Benchmark ${rec.model}: pp ${rec.ppTps.toStringAsFixed(1)} tok/s, tg ${rec.tgTps.toStringAsFixed(1)} tok/s');
        if (!mounted) return;
        setState(() {
          _history = next;
          _last = rec;
          _status = samples.length < s.reps ? 'Selesai sebagian (${samples.length}/${s.reps} putaran).' : 'Selesai.';
        });
      });

  Future<void> _autoTune() => _guard('Auto-tune', () async {
        final cands = List<int>.from((_info['threadCandidates'] as List?) ?? const []);
        final original = _int('threads');
        if (cands.length < 2) {
          setState(() => _status = 'Perangkat hanya punya sedikit core; tidak ada yang perlu dibandingkan.');
          return;
        }
        final result = <int, double>{};
        try {
          for (final t in cands) {
            if (_cancel) break;
            setState(() => _status = 'Auto-tune: mencoba $t thread (${result.length + 1}/${cands.length})…');
            await BenchApi.setThreads(t);
            final s = await BenchApi.run(128, 32);
            if (!_cancel) result[t] = s.tgTps;
          }
        } finally {
          if (original > 0) await BenchApi.setThreads(original); // kembalikan: hasil hanya diterapkan atas pilihan pengguna
        }
        if (!mounted) return;
        setState(() {
          _tune = result;
          _tuneBest = pickBestThreads(result);
          _status = result.isEmpty ? 'Dibatalkan.' : 'Auto-tune selesai.';
        });
      });

  Future<void> _applyTune() async {
    final t = _tuneBest;
    if (t == null) return;
    try {
      await BenchApi.applyThreads(t);
      widget.onLog('INFO', 'Thread diatur ke $t (model dimuat ulang pada chat berikutnya).');
      if (mounted) setState(() => _status = 'Thread diatur ke $t. Model dimuat ulang pada chat berikutnya.');
      _load();
    } catch (e) {
      if (mounted) setState(() => _status = friendlyError(e));
    }
  }

  Future<void> _accelTest() => _guard('Uji akselerasi', () async {
        final ai = await BenchApi.accelInfo();
        final cands = ((ai['candidates'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        if (cands.length < 2) {
          setState(() => _status = 'Build ini tidak mendeteksi GPU/NPU (hanya CPU). Bangun ulang native dengan -PwithOpenCL (Adreno) atau -PwithVulkan; lihat docs/NATIVE.md.');
          return;
        }
        final tg = <String, double>{};
        final notes = <String, String>{};
        final layersById = <String, int>{};
        final labelById = <String, String>{};
        try {
          for (var i = 0; i < cands.length; i++) {
            if (_cancel) break;
            final c = cands[i];
            final id = c['id'] as String;
            final layers = (c['gpuLayers'] as num?)?.toInt() ?? 0;
            labelById[id] = c['label'] as String? ?? id;
            layersById[id] = layers;
            setState(() => _status = 'Uji akselerasi: ${labelById[id]} (${i + 1}/${cands.length}) — memuat ulang model…');
            try {
              final r = await BenchApi.accelRun(id, layers);
              if (_cancel) break;
              if (id != 'cpu' && r.gpuLayersApplied == 0) {
                notes[id] = r.warnings.isNotEmpty ? r.warnings.first : 'GPU gagal dipakai; engine jatuh ke CPU.';
              } else {
                tg[id] = r.sample.tgTps;
              }
            } catch (e) {
              if (_cancel) break;
              notes[id] = friendlyError(e);
            }
          }
        } finally {
          await BenchApi.accelRestore(); // model uji dilepas; proyek tidak berubah sampai pengguna menekan Terapkan
        }
        if (!mounted) return;
        setState(() {
          _accel = tg;
          _accelNotes = notes;
          _accelLayers = layersById;
          _accelLabels = labelById;
          _accelBest = pickBestAccel(tg);
          _status = tg.isEmpty && notes.isEmpty ? 'Dibatalkan.' : 'Uji akselerasi selesai.';
        });
      });

  Future<void> _applyAccel() async {
    final id = _accelBest;
    if (id == null) return;
    final label = _accelLabels[id] ?? id;
    try {
      await BenchApi.applyAccel(id, _accelLayers[id] ?? 0);
      widget.onLog('INFO', 'Akselerasi diatur ke $label (model dimuat ulang pada chat berikutnya).');
      if (mounted) setState(() => _status = 'Akselerasi diatur ke $label. Model dimuat ulang pada chat berikutnya.');
      _load();
    } catch (e) {
      if (mounted) setState(() => _status = friendlyError(e));
    }
  }

  Future<void> _runQuality() => _guard('Uji kualitas', () async {
        final names = await BenchApi.qualityList();
        final rows = <QualityRow>[];
        for (var i = 0; i < names.length && !_cancel; i++) {
          setState(() => _status = 'Uji kualitas ${i + 1}/${names.length}: ${names[i]}');
          rows.add(await BenchApi.qualityRun(i));
          if (mounted) setState(() => _quality = List.of(rows));
        }
        if (rows.isEmpty) {
          setState(() => _status = 'Dibatalkan.');
          return;
        }
        final pass = rows.where((r) => r.passed).length;
        // Lampirkan skor ke benchmark terakhir model yang sama agar ikut tersimpan dan terekspor.
        if (_history.isNotEmpty && _history.first.model == _model) {
          final updated = [_history.first.withQuality(pass, rows.length), ..._history.skip(1)];
          await saveBenchHistory(updated);
          if (mounted) setState(() => _history = updated);
          if (_last != null && _last!.ts == updated.first.ts) _last = updated.first;
        }
        if (mounted) setState(() => _status = rows.length < names.length ? 'Selesai sebagian ($pass/${rows.length}).' : 'Selesai: $pass/${rows.length} lulus.');
      });

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$what disalin.')));
  }

  Future<void> _clearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Hapus riwayat benchmark?'),
        content: const Text('Semua hasil benchmark yang tersimpan di perangkat ini akan dihapus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    await clearBenchHistory();
    if (!mounted) return;
    setState(() {
      _history = const [];
      _last = null;
    });
  }

  Widget _card(String title, Widget child, {IconData icon = Icons.speed_outlined}) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, size: 18, color: purple), const SizedBox(width: 8), Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)))]),
          const SizedBox(height: 10),
          child,
        ]),
      );

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 120, child: Text(k, style: const TextStyle(color: muted, fontSize: 12))),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 12))),
        ]),
      );

  Widget _deviceCard() {
    final fit = Map<String, dynamic>.from((_info['fit'] as Map?) ?? const {});
    final verdict = fit['verdict'] as String? ?? '';
    final color = switch (verdict) { 'COMFORTABLE' => green, 'TIGHT' => amber, 'WONT_FIT' => errorRed, _ => muted };
    final backend = backendLabel(_info['backend'] as String? ?? '', _int('gpuLayers'));
    return _card(
      'Perangkat & model',
      _model.isEmpty
          ? const Text('Belum ada model aktif. Pilih model di Model Saya dulu.', style: TextStyle(color: muted))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _kv('Model', '$_model (${formatBytes(_int('modelBytes'))})'),
              _kv('Perangkat', '${_info['device'] ?? '-'} · ${_int('cores')} core · RAM ${formatBytes(_int('totalRam'))}, bebas ${formatBytes(_int('availRam'))}'),
              _kv('Pengaturan', '$backend · thread ${_int('threads')} · GPU layer ${_int('gpuLayers')} · batch ${_int('batch')} · KV ${_info['kvType'] ?? 'f16'} · konteks ${_int('nCtx')}'),
              if (verdict.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Icon(Icons.memory_outlined, size: 16, color: color),
                  const SizedBox(width: 6),
                  Expanded(child: Text('${fitLabel(verdict)} — perlu ± ${formatBytes((fit['needBytes'] as num?) ?? 0)} (KV ${formatBytes((fit['kvBytes'] as num?) ?? 0)})', style: TextStyle(color: color, fontSize: 12))),
                ]),
                const Padding(padding: EdgeInsets.only(top: 4), child: Text('Perkiraan kasar, bukan jaminan.', style: TextStyle(color: muted, fontSize: 11))),
              ],
              if (_info['nativeAvailable'] != true)
                const Padding(padding: EdgeInsets.only(top: 8), child: Text('Library native belum termuat: benchmark butuh APK arm64 yang dibuild dengan -PwithNative.', style: TextStyle(color: amber, fontSize: 12))),
            ]),
    );
  }

  Widget _runCard() => _card(
        'Jalankan',
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, children: [
            for (final p in BenchPreset.values)
              ChoiceChip(label: Text(benchPresetLabel(p)), selected: _preset == p, onSelected: _busy ? null : (_) => setState(() => _preset = p)),
          ]),
          Padding(padding: const EdgeInsets.only(top: 6, bottom: 10), child: Text(benchPresetHint(_preset), style: const TextStyle(color: muted, fontSize: 12))),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: _busy || !_ready ? null : _runSpeed, icon: const Icon(Icons.play_arrow), label: const Text('Benchmark kecepatan')),
            OutlinedButton.icon(onPressed: _busy || !_ready ? null : _autoTune, icon: const Icon(Icons.auto_fix_high_outlined), label: const Text('Auto-tune thread')),
            OutlinedButton.icon(onPressed: _busy || !_ready ? null : _accelTest, icon: const Icon(Icons.bolt_outlined), label: const Text('Uji akselerasi')),
            OutlinedButton.icon(onPressed: _busy || !_ready ? null : _runQuality, icon: const Icon(Icons.fact_check_outlined), label: const Text('Uji kualitas')),
            if (_busy) TextButton.icon(onPressed: _stop, icon: const Icon(Icons.stop_circle_outlined), label: const Text('Berhenti')),
          ]),
          if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_status, style: const TextStyle(color: muted, fontSize: 12))),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Biarkan layar menyala dan jangan buka aplikasi lain agar hasil akurat. HP yang panas menurunkan kecepatan.', style: TextStyle(color: muted, fontSize: 11))),
        ]),
        icon: Icons.play_circle_outline,
      );

  Widget _resultCard(BenchRecord r) {
    final prev = previousComparable(_history, r);
    final firstTok = estimateFirstTokenSeconds(ppTps: r.ppTps, tgTps: r.tgTps, tokens: 500);
    Widget metric(String label, double v, double sd, String delta) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: muted, fontSize: 11)),
            Text('${v.toStringAsFixed(1)} tok/s', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            Text('± ${sd.toStringAsFixed(1)}${delta.isEmpty ? '' : '  ($delta)'}', style: const TextStyle(color: muted, fontSize: 11)),
          ]),
        );
    return _card(
      'Hasil terakhir',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          metric('Prefill (baca prompt)', r.ppTps, r.ppSd, prev == null ? '' : deltaPercent(r.ppTps, prev.ppTps)),
          metric('Generate (jawaban)', r.tgTps, r.tgSd, prev == null ? '' : deltaPercent(r.tgTps, prev.tgTps)),
        ]),
        const SizedBox(height: 10),
        _kv('Penilaian', speedRating(r.tgTps)),
        if (r.peakRamBytes > 0) _kv('RAM puncak proses', formatBytes(r.peakRamBytes)),
        if (firstTok > 0) _kv('Prompt 500 token', 'jawaban pertama muncul ± ${firstTok.toStringAsFixed(1)} detik'),
        _kv('Uji', 'pp${r.pp} / tg${r.tg}, ${r.reps}× putaran (median)'),
        if (prev != null) _kv('Pembanding', 'hasil sebelumnya pada model dan uji yang sama'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(onPressed: () => _copy(toMarkdown(r), 'Ringkasan'), icon: const Icon(Icons.copy_outlined, size: 16), label: const Text('Salin Markdown')),
          OutlinedButton.icon(onPressed: () => _copy(toShareJson(r), 'JSON'), icon: const Icon(Icons.data_object, size: 16), label: const Text('Salin JSON')),
        ]),
      ]),
      icon: Icons.insights_outlined,
    );
  }

  Widget _tuneCard() {
    final best = _tuneBest;
    final maxV = _tune.values.isEmpty ? 1.0 : _tune.values.reduce((a, b) => a > b ? a : b);
    final keys = _tune.keys.toList()..sort();
    return _card(
      'Auto-tune thread',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final t in keys)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(width: 64, child: Text('$t thread', style: const TextStyle(fontSize: 12))),
              Expanded(child: LinearProgressIndicator(value: maxV > 0 ? _tune[t]! / maxV : 0, minHeight: 8, color: t == best ? green : purple, backgroundColor: panel2)),
              SizedBox(width: 72, child: Text('${_tune[t]!.toStringAsFixed(1)} tok/s', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
            ]),
          ),
        const SizedBox(height: 8),
        if (best != null) ...[
          Text('Terbaik: $best thread. Bila selisihnya ≤3%, dipilih yang lebih sedikit agar hemat baterai dan UI tetap lancar.', style: const TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _busy || best == _int('threads') ? null : _applyTune, icon: const Icon(Icons.check), label: Text(best == _int('threads') ? 'Sudah dipakai' : 'Terapkan $best thread')),
        ],
      ]),
      icon: Icons.auto_fix_high_outlined,
    );
  }

  Widget _accelCard() {
    final best = _accelBest;
    final maxV = _accel.values.isEmpty ? 1.0 : _accel.values.reduce((a, b) => a > b ? a : b);
    final ids = _accel.keys.toList();
    final current = _int('gpuLayers') > 0 ? (_info['gpuBackend'] as String? ?? 'auto') : 'cpu';
    return _card(
      'Uji akselerasi (CPU vs GPU/NPU)',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final id in ids)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(width: 92, child: Text(_accelLabels[id] ?? id, style: const TextStyle(fontSize: 12))),
              Expanded(child: LinearProgressIndicator(value: maxV > 0 ? _accel[id]! / maxV : 0, minHeight: 8, color: id == best ? green : purple, backgroundColor: panel2)),
              SizedBox(width: 72, child: Text('${_accel[id]!.toStringAsFixed(1)} tok/s', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
            ]),
          ),
        for (final e in _accelNotes.entries)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('${_accelLabels[e.key] ?? e.key}: ${e.value}', style: const TextStyle(color: amber, fontSize: 12)),
          ),
        const SizedBox(height: 8),
        if (best != null) ...[
          Text(
            best == 'cpu'
                ? 'CPU terbaik untuk model ini. GPU/NPU hanya dipilih bila lebih cepat minimal 10%; selisih kecil tidak sepadan dengan panas dan baterai.'
                : 'Terbaik: ${_accelLabels[best] ?? best}. Hasil token/detik generate (tg32) pada model aktif; prefill (prompt panjang/RAG) bisa berbeda.',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy || best == current ? null : _applyAccel,
            icon: const Icon(Icons.check),
            label: Text(best == current ? 'Sudah dipakai' : 'Terapkan ${_accelLabels[best] ?? best}'),
          ),
        ],
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('OpenCL (Adreno) paling cepat pada kuantisasi Q4_0; kuantisasi lain bisa lebih lambat dari CPU. Selalu bandingkan, jangan berasumsi.', style: TextStyle(color: muted, fontSize: 11)),
        ),
      ]),
      icon: Icons.bolt_outlined,
    );
  }

  Widget _qualityCard() {
    final pass = _quality.where((r) => r.passed).length;
    final cats = qualityByCategory(_quality);
    return _card(
      'Kualitas (mini-suite): $pass/${_quality.length}',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final e in cats.entries) Chip(label: Text('${e.key} ${e.value.$1}/${e.value.$2}', style: const TextStyle(fontSize: 11)), backgroundColor: e.value.$1 == e.value.$2 ? green.withOpacity(0.2) : panel2),
        ]),
        const SizedBox(height: 6),
        for (final r in _quality)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(r.passed ? Icons.check_circle : Icons.cancel, size: 18, color: r.passed ? green : errorRed),
            title: Text(r.name, style: const TextStyle(fontSize: 12)),
            subtitle: Text('${r.ms} ms · ${r.tokens} token', style: const TextStyle(color: muted, fontSize: 11)),
            children: [
              Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(r.output.isEmpty ? '(kosong)' : r.output, style: const TextStyle(fontSize: 12)))),
              if (r.missing.isNotEmpty) Align(alignment: Alignment.centerLeft, child: Text('Tidak ditemukan: ${r.missing.join(', ')}', style: const TextStyle(color: amber, fontSize: 11))),
            ],
          ),
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Penilaian berdasarkan kata kunci pada jawaban. Cocok untuk membandingkan kuantisasi/LoRA pada model yang sama, bukan pengganti benchmark akademik.', style: TextStyle(color: muted, fontSize: 11))),
      ]),
      icon: Icons.fact_check_outlined,
    );
  }

  Widget _historyCard() => _card(
        'Riwayat (${_history.length})',
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final r in _history.take(10))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.model, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                    Text('${r.ts.length >= 16 ? r.ts.substring(0, 16).replaceFirst('T', ' ') : r.ts} · ${r.backend} · ${r.threads} thread · pp${r.pp}/tg${r.tg}', style: const TextStyle(color: muted, fontSize: 11)),
                  ]),
                ),
                Text('${r.ppTps.toStringAsFixed(0)} / ${r.tgTps.toStringAsFixed(1)}${r.hasQuality ? ' · ${r.qualityPass}/${r.qualityTotal}' : ''}', style: const TextStyle(fontSize: 12)),
              ]),
            ),
          if (_history.length > 10) Text('+${_history.length - 10} lainnya (ikut diekspor)', style: const TextStyle(color: muted, fontSize: 11)),
          const SizedBox(height: 4),
          const Text('Format: prefill tok/s / generate tok/s · kualitas', style: TextStyle(color: muted, fontSize: 11)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            OutlinedButton.icon(onPressed: () => _copy(toCsv(_history), 'CSV'), icon: const Icon(Icons.table_chart_outlined, size: 16), label: const Text('Salin CSV')),
            TextButton.icon(onPressed: _busy ? null : _clearHistory, icon: const Icon(Icons.delete_outline, size: 16), label: const Text('Hapus')),
          ]),
        ]),
        icon: Icons.history,
      );

  void _openAb() {
    final open = widget.onOpenAb;
    if (open != null) {
      open();
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Benchmark A/B')),
        body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(14), child: BenchmarkAbPage(onLog: widget.onLog))),
      ),
    ));
  }

  Widget _abCard() => _card(
        'Bandingkan model (A/B)',
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Uji 2 sampai 5 model GGUF terpasang dengan pengaturan sama di HP ini: kecepatan, waktu muat, RAM, dan kualitas. Urutan seimbang (ABBA) meredam bias panas.', style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _busy ? null : _openAb, icon: const Icon(Icons.compare_arrows), label: const Text('Buka A/B')),
        ]),
        icon: Icons.compare_arrows,
      );

  @override
  Widget build(BuildContext context) {
    final shown = _last ?? (_history.isNotEmpty && _history.first.model == _model ? _history.first : null);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(padding: EdgeInsets.only(bottom: 10), child: Text('Benchmark', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
      _deviceCard(),
      _runCard(),
      _abCard(),
      if (shown != null) _resultCard(shown),
      if (_tune.isNotEmpty) _tuneCard(),
      if (_accel.isNotEmpty || _accelNotes.isNotEmpty) _accelCard(),
      if (_quality.isNotEmpty) _qualityCard(),
      if (_history.isNotEmpty) _historyCard(),
    ]);
  }
}
