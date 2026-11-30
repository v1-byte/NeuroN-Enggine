import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'benchmark_logic.dart';
import 'bridge.dart';
import 'errors.dart';
import 'model_selector.dart';
import 'theme.dart';

const _bench = MethodChannel('neuron/bench');

/// Panggilan A/B ke BenchBridge.kt (abPrepare / abRun / abQuality). Model uji dimuat lewat proyek uji sementara;
/// proyek yang tersimpan tidak diubah. Panggil [restore] di akhir supaya chat memuat ulang model aktif.
class AbApi {
  static Future<Map<String, dynamic>> info() async =>
      Map<String, dynamic>.from(await _bench.invokeMapMethod<String, dynamic>('info') ?? const <String, dynamic>{});

  static Future<List<String>> qualityList() async =>
      List<String>.from(await _bench.invokeListMethod<dynamic>('qualityList') ?? const []);

  static Future<Map<String, dynamic>> prepare(String path) async => Map<String, dynamic>.from(
      await _bench.invokeMapMethod<String, dynamic>('abPrepare', {'path': path}) ?? const <String, dynamic>{});

  static Future<BenchSampleD> run(String path, int pp, int tg) async => BenchSampleD.fromMap(
      await _bench.invokeMapMethod<String, dynamic>('abRun', {'path': path, 'pp': pp, 'tg': tg}) ?? const <String, dynamic>{});

  static Future<QualityRow> quality(String path, int index) async => QualityRow.fromMap(
      await _bench.invokeMapMethod<String, dynamic>('abQuality', {'path': path, 'index': index}) ?? const <String, dynamic>{});

  static Future<void> cancel() async => _bench.invokeMethod<dynamic>('cancel');
  static Future<void> restore() async => _bench.invokeMethod<dynamic>('accelRestore');
}

/// Hasil satu kunjungan ke satu model: sisi A/B-nya dan putaran mentah (untuk digabung bila model dikunjungi lebih dari sekali).
class _Visit {
  const _Visit(this.side, this.samples);
  final AbSide side;
  final List<BenchSampleD> samples;
}

/// Bandingkan 2 sampai [kAbMaxModels] model GGUF terpasang pada perangkat yang sama: kecepatan (median), waktu muat, RAM,
/// dan kualitas mini. Model dijalankan satu per satu (bukan bersamaan) supaya RAM cukup dan hasil tidak saling mengganggu.
/// Urutan seimbang (bawaan) mengunjungi tiap model dua kali, maju lalu mundur (ABBA untuk dua model), supaya bias panas
/// yang menaik terbagi rata ke semua model.
class BenchmarkAbPage extends StatefulWidget {
  const BenchmarkAbPage({super.key, required this.onLog});
  final void Function(String level, String message) onLog;

  @override
  State<BenchmarkAbPage> createState() => _BenchmarkAbPageState();
}

class _BenchmarkAbPageState extends State<BenchmarkAbPage> {
  List<Map<String, dynamic>> _models = const [];
  Map<String, dynamic> _info = const {};
  List<String?> _picks = const [null, null];
  AbOrder _order = AbOrder.balanced;
  AbOrder _resultOrder = AbOrder.balanced; // urutan yang dipakai hasil yang sedang tampil
  BenchPreset _preset = BenchPreset.standar;
  bool _withQuality = false;
  bool _cooldown = true;
  bool _busy = false;
  bool _cancel = false;
  String _status = '';
  List<AbSide> _sides = const [];
  List<String> _progress = const [];
  List<AbRun> _history = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    if (_busy) {
      _cancel = true; // keluar paksa saat uji berjalan: hentikan native, jangan biarkan jalan di belakang layar
      AbApi.cancel();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final models = (await Bridge.localModels(hash: false)).where((m) => '${m['path'] ?? ''}'.isNotEmpty).toList();
      final info = await AbApi.info();
      final history = await loadAbHistory();
      if (!mounted) return;
      final active = models.where((m) => m['active'] == true).map((m) => '${m['path']}').toList();
      final first = active.isNotEmpty ? active.first : (models.isNotEmpty ? '${models.first['path']}' : null);
      final others = models.map((m) => '${m['path']}').where((p) => p != first).toList();
      setState(() {
        _models = models;
        _info = info;
        _history = history;
        _picks = [first, others.isNotEmpty ? others.first : null];
      });
    } catch (e) {
      if (mounted) setState(() => _status = friendlyError(e));
    }
  }

  bool get _ready => _info['nativeAvailable'] == true && _models.length >= 2;

  String _name(String path) {
    for (final m in _models) {
      if ('${m['path']}' == path) return '${m['name'] ?? path.split('/').last}';
    }
    return path.split('/').last;
  }

  Future<void> _wait(int seconds, String next) async {
    for (var left = seconds; left > 0 && !_cancel && mounted; left--) {
      setState(() => _status = 'Jeda pendinginan ${left}s sebelum model $next…');
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  Future<_Visit?> _runVisit(String label, String path, BenchSetup s, List<String> qNames, int step, int total) async {
    final name = _name(path);
    final tag = 'Kunjungan $step/$total · Model $label';
    setState(() => _status = '$tag ($name): memuat dari kondisi dingin…');
    final prep = await AbApi.prepare(path);
    if (_cancel) return null;
    if (s.warmup) {
      setState(() => _status = '$tag: pemanasan…');
      await AbApi.run(path, s.pp < 64 ? s.pp : 64, 8);
    }
    final samples = <BenchSampleD>[];
    for (var i = 0; i < s.reps && !_cancel; i++) {
      setState(() => _status = '$tag: putaran ${i + 1}/${s.reps} (pp${s.pp} / tg${s.tg})…');
      final r = await AbApi.run(path, s.pp, s.tg);
      if (!_cancel) samples.add(r);
    }
    if (samples.isEmpty) return null;

    final peakOk = prep['peakResetOk'] == true;
    final peak = samples.fold<int>(0, (m, x) => x.peakRssBytes > m ? x.peakRssBytes : m);
    final usePeak = peakOk && peak > 0;
    final gpuApplied = (prep['gpuLayersApplied'] as num?)?.toInt() ?? 0;
    final rec = summarize(
      samples: samples,
      ts: DateTime.now().toIso8601String(),
      model: prep['model'] as String? ?? name,
      pp: s.pp,
      tg: s.tg,
      device: _info['device'] as String? ?? '',
      modelBytes: (prep['modelBytes'] as num?)?.toInt() ?? 0,
      backend: backendLabel(_info['backend'] as String? ?? '', gpuApplied),
      threads: (_info['threads'] as num?)?.toInt() ?? 0,
      gpuLayers: gpuApplied,
      batch: (_info['batch'] as num?)?.toInt() ?? 0,
      flashAttn: _info['flashAttn'] == true,
      kvType: _info['kvType'] as String? ?? 'f16',
      nCtx: (prep['nCtx'] as num?)?.toInt() ?? 0,
    );

    final q = <QualityRow>[];
    for (var i = 0; i < qNames.length && !_cancel; i++) {
      setState(() => _status = '$tag: kualitas ${i + 1}/${qNames.length} — ${qNames[i]}');
      q.add(await AbApi.quality(path, i));
    }
    return _Visit(
      AbSide(
        record: rec,
        loadMs: (prep['loadMs'] as num?)?.toInt() ?? 0,
        ramBytes: usePeak ? peak : samples.last.rssBytes,
        ramIsPeak: usePeak,
        quality: q.length == qNames.length ? q : const [], // skor sebagian menyesatkan: dibuang
        gpuLayersApplied: gpuApplied,
      ),
      samples,
    );
  }

  Future<void> _run() async {
    if (_busy) return;
    if (_picks.any((p) => p == null)) {
      setState(() => _status = 'Pilih model untuk semua posisi.');
      return;
    }
    final paths = [for (final p in _picks) p!];
    if (paths.toSet().length != paths.length) {
      setState(() => _status = 'Pilih model yang berbeda untuk tiap posisi.');
      return;
    }
    final order = _order;
    setState(() {
      _busy = true;
      _cancel = false;
      _sides = const [];
      _progress = const [];
      _status = 'Menyiapkan…';
    });
    try {
      _info = await AbApi.info();
      final qNames = _withQuality ? await AbApi.qualityList() : const <String>[];
      final s = benchSetup(_preset);
      final schedule = abSchedule(paths.length, order);
      final visits = List.generate(paths.length, (_) => <AbSide>[]);
      final samples = List.generate(paths.length, (_) => <List<BenchSampleD>>[]);
      var done = 0;
      for (var step = 0; step < schedule.length && !_cancel; step++) {
        final m = schedule[step];
        // Uji kualitas hanya di kunjungan pertama ke tiap model: hasilnya tidak bergantung pada panas.
        final r = await _runVisit(abLetter(m), paths[m], s, visits[m].isEmpty ? qNames : const <String>[], step + 1, schedule.length);
        if (r == null || _cancel) break; // kunjungan yang terpotong tidak dihitung: urutan seimbang butuh semua kunjungan utuh
        visits[m].add(r.side);
        samples[m].add(r.samples);
        done++;
        if (mounted) {
          setState(() => _progress = [..._progress, '${step + 1}. ${abLetter(m)} ${_name(paths[m])}: ${r.side.record.tgTps.toStringAsFixed(1)} tok/s generate']);
        }
        if (step < schedule.length - 1 && _cooldown && !_cancel) await _wait(15, abLetter(schedule[step + 1]));
      }
      final complete = done == schedule.length;
      if (mounted) {
        setState(() => _status = complete ? 'Selesai.' : (_cancel ? 'Dibatalkan sebelum semua kunjungan selesai; hasil sebagian tidak dibandingkan.' : 'Belum lengkap.'));
      }
      if (complete) {
        final merged = [for (var m = 0; m < paths.length; m++) mergeAbVisits(visits[m], samples[m])];
        if (mounted) {
          setState(() {
            _sides = merged;
            _resultOrder = order;
          });
        }
        final next = addAbRun(_history, AbRun(ts: DateTime.now().toIso8601String(), sides: merged, order: order));
        await saveAbHistory(next);
        if (mounted) setState(() => _history = next);
        widget.onLog('INFO', 'A/B ${merged.map((x) => x.name).join(' vs ')} (${abScheduleLabel(schedule)}): ${abMultiSummary(merged)}');
      }
    } catch (e) {
      widget.onLog('ERROR', 'Benchmark A/B: ${friendlyError(e)}');
      if (mounted) setState(() => _status = friendlyError(e));
    } finally {
      try {
        await AbApi.restore(); // lepas model uji; chat berikutnya memuat model aktif proyek
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    setState(() {
      _cancel = true;
      _status = 'Menghentikan…';
    });
    await AbApi.cancel();
  }

  void _reverse() => setState(() {
        _picks = _picks.reversed.toList();
        _sides = const [];
      });

  void _setPick(int i, String? v) => setState(() {
        _picks = List<String?>.of(_picks)..[i] = v;
        _sides = const [];
      });

  void _addModel() => setState(() {
        final free = [for (final m in _models) '${m['path']}'].where((p) => !_picks.contains(p)).toList();
        _picks = [..._picks, free.isNotEmpty ? free.first : null];
        _sides = const [];
      });

  void _removeModel(int i) => setState(() {
        _picks = List<String?>.of(_picks)..removeAt(i);
        _sides = const [];
      });

  Widget _card(String title, Widget child) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.compare_arrows, size: 18, color: purple),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold))),
          ]),
          const SizedBox(height: 10),
          child,
        ]),
      );

  Widget _picker(int index) {
    final value = _picks[index];
    final removable = _picks.length > 2 && !_busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Model ${abLetter(index)}', style: const TextStyle(color: muted, fontSize: 11)),
        Row(children: [
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(top: 4, bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(10), border: Border.all(color: line)),
              child: DropdownButton<String>(
                value: _models.any((m) => '${m['path']}' == value) ? value : null,
                isExpanded: true,
                underline: const SizedBox.shrink(),
                dropdownColor: panel2,
                hint: const Text('Pilih model'),
                items: [
                  for (final m in _models)
                    DropdownMenuItem<String>(
                      value: '${m['path']}',
                      child: Text('${m['name'] ?? m['path']} · ${ModelSelector.sizeLabel(m['size'])}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                    ),
                ],
                onChanged: _busy ? null : (v) => _setPick(index, v),
              ),
            ),
          ),
          if (removable) IconButton(tooltip: 'Hapus model ${abLetter(index)}', onPressed: () => _removeModel(index), icon: const Icon(Icons.close, size: 18)),
        ]),
      ],
    );
  }

  Widget _setupCard() {
    if (_models.length < 2) {
      return _card(
        'Bandingkan model',
        Text(
          _info['nativeAvailable'] == false
              ? 'Library native belum termuat: benchmark butuh APK arm64 yang dibuild dengan -PwithNative.'
              : 'Butuh minimal dua model GGUF terpasang. Unduh satu lagi di Model Hub.',
          style: const TextStyle(color: amber, fontSize: 12),
        ),
      );
    }
    final canAdd = _picks.length < kAbMaxModels && _picks.length < _models.length;
    return _card(
      'Bandingkan model',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < _picks.length; i++) _picker(i),
        Wrap(spacing: 8, runSpacing: 4, children: [
          if (canAdd) TextButton.icon(onPressed: _busy ? null : _addModel, icon: const Icon(Icons.add, size: 18), label: Text('Tambah model (maks $kAbMaxModels)')),
          TextButton.icon(onPressed: _busy ? null : _reverse, icon: const Icon(Icons.swap_vert, size: 18), label: const Text('Balik urutan')),
        ]),
        const SizedBox(height: 4),
        const Text('Urutan uji', style: TextStyle(color: muted, fontSize: 11)),
        const SizedBox(height: 4),
        Wrap(spacing: 8, children: [
          for (final o in AbOrder.values)
            ChoiceChip(
              label: Text(abOrderLabel(o, _picks.length)),
              selected: _order == o,
              onSelected: _busy ? null : (_) => setState(() => _order = o),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(abOrderHint(_order, _picks.length), style: const TextStyle(color: muted, fontSize: 11)),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final p in const [BenchPreset.cepat, BenchPreset.standar])
            ChoiceChip(
              label: Text(benchPresetLabel(p)),
              selected: _preset == p,
              onSelected: _busy ? null : (_) => setState(() => _preset = p),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(benchPresetHint(_preset), style: const TextStyle(color: muted, fontSize: 11)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Sertakan uji kualitas (12 kasus)', style: TextStyle(fontSize: 13)),
          subtitle: const Text('Lebih lama, tetapi menunjukkan model mana yang menjawab lebih benar. Dijalankan sekali per model.', style: TextStyle(color: muted, fontSize: 11)),
          value: _withQuality,
          onChanged: _busy ? null : (v) => setState(() => _withQuality = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Jeda pendinginan 15 detik', style: TextStyle(fontSize: 13)),
          subtitle: const Text('Antar kunjungan, supaya model berikutnya tidak langsung diuji pada HP yang baru bekerja keras.', style: TextStyle(color: muted, fontSize: 11)),
          value: _cooldown,
          onChanged: _busy ? null : (v) => setState(() => _cooldown = v),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.icon(onPressed: _busy || !_ready ? null : _run, icon: const Icon(Icons.play_arrow), label: const Text('Mulai A/B')),
          if (_busy) TextButton.icon(onPressed: _stop, icon: const Icon(Icons.stop_circle_outlined), label: const Text('Berhenti')),
        ]),
        if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_status, style: const TextStyle(color: muted, fontSize: 12))),
        for (final line in _progress) Padding(padding: const EdgeInsets.only(top: 2), child: Text(line, style: const TextStyle(color: muted, fontSize: 11))),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Biarkan layar menyala dan jangan buka aplikasi lain. Chat tidak bisa dipakai selama uji.', style: TextStyle(color: muted, fontSize: 11)),
          ),
      ]),
    );
  }

  Widget _cell(String text, {bool bold = false, bool win = false, TextAlign align = TextAlign.right}) => Text(
        text,
        textAlign: align,
        style: TextStyle(fontSize: 12, fontWeight: bold || win ? FontWeight.bold : FontWeight.normal, color: win ? green : null),
      );

  Widget _resultCard() {
    final n = _sides.length;
    final rows = compareAbMulti(_sides);
    final drift = abDriftSummary(_sides);
    final balanced = _resultOrder == AbOrder.balanced;
    return _card(
      'Hasil A/B',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < n; i++) Text('${abLetter(i)}: ${_sides[i].name}', style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        Text('Urutan: ${abOrderLabel(_resultOrder, n)}', style: const TextStyle(color: muted, fontSize: 11)),
        const SizedBox(height: 8),
        Table(
          columnWidths: {0: const FlexColumnWidth(2.2), for (var i = 1; i <= n; i++) i: const FlexColumnWidth(1.3)},
          children: [
            TableRow(children: [_cell('Metrik', bold: true, align: TextAlign.left), for (var i = 0; i < n; i++) _cell(abLetter(i), bold: true)]),
            for (final m in rows)
              TableRow(children: [
                Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: _cell(m.label, align: TextAlign.left)),
                for (var i = 0; i < n; i++) _cell(m.texts[i], win: m.lead == AbLead.leader && m.leaders.contains(i)),
              ]),
          ],
        ),
        const SizedBox(height: 4),
        const Text('Hijau = unggul di atas derau ukur (beberapa model bisa hijau bila selisihnya masih dalam derau); tanpa warna = setara atau tidak terukur.', style: TextStyle(color: muted, fontSize: 11)),
        const SizedBox(height: 10),
        Text(abMultiSummary(_sides), style: const TextStyle(fontSize: 13)),
        if (drift != null) ...[
          const SizedBox(height: 8),
          Text(drift, style: const TextStyle(fontSize: 12)),
        ],
        const SizedBox(height: 10),
        Text(
          (balanced
                  ? 'Catatan: urutan seimbang menguji tiap model dua kali (maju lalu mundur) dan menggabungkan putarannya, sehingga pengaruh panas yang menaik terbagi rata. '
                      'Ini meredam bias linear, bukan melenyapkannya: throttling mendadak atau HP yang sudah panas sejak awal tetap memengaruhi angka. '
                  : 'Catatan: model yang diuji lebih awal diuji pada HP yang lebih dingin. Pilih urutan seimbang, atau balik urutan lalu ulangi; bila hasilnya konsisten, perbedaannya nyata. ') +
              'Semua model memakai template bawaan GGUF, tanpa LoRA/Modelfile proyek. Uji kualitas adalah mini-suite 12 kasus (selisih 1 kasus dianggap seri), bukan benchmark akademik. '
                  'RAM "perkiraan" berarti puncak RAM tidak bisa direset di perangkat ini, jadi angkanya RAM proses saat uji selesai.',
          style: const TextStyle(color: muted, fontSize: 11),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: abMultiToMarkdown(_sides, device: _info['device'] as String? ?? '', order: _resultOrder)));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ringkasan A/B disalin.')));
            },
            icon: const Icon(Icons.copy_outlined, size: 16),
            label: const Text('Salin Markdown'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: abMultiToShareJson(_sides, order: _resultOrder)));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('JSON A/B disalin.')));
            },
            icon: const Icon(Icons.data_object, size: 16),
            label: const Text('Salin JSON'),
          ),
        ]),
      ]),
    );
  }

  Future<void> _clearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Hapus riwayat A/B?'),
        content: const Text('Semua hasil A/B yang tersimpan di perangkat ini akan dihapus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    await clearAbHistory();
    if (mounted) setState(() => _history = const []);
  }

  Widget _historyCard() => _card(
        'Riwayat A/B',
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final r in _history.take(8))
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _busy
                  ? null
                  : () => setState(() {
                        _sides = r.sides;
                        _resultOrder = r.order;
                        _progress = const [];
                      }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r.ts.length >= 16 ? r.ts.substring(0, 16).replaceFirst('T', ' ') : r.ts} · pp${r.a.record.pp}/tg${r.a.record.tg} · ${abScheduleLabel(abSchedule(r.sides.length, r.order))}', style: const TextStyle(color: muted, fontSize: 11)),
                  Text(r.sides.map((x) => x.name).join(' vs '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                  Text('${r.sides.map((x) => x.record.tgTps.toStringAsFixed(1)).join(' vs ')} tok/s${r.sides.every((x) => x.hasQuality) ? ' · kualitas ${r.sides.map((x) => '${x.qualityPass}/${x.qualityTotal}').join(' vs ')}' : ''}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
          if (_history.length > 8) Text('+${_history.length - 8} lainnya tersimpan', style: const TextStyle(color: muted, fontSize: 11)),
          const Text('Ketuk satu entri untuk menampilkannya lagi di atas.', style: TextStyle(color: muted, fontSize: 11)),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(onPressed: _busy ? null : _clearHistory, icon: const Icon(Icons.delete_outline, size: 16), label: const Text('Hapus')),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _busy) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Uji sedang berjalan. Tekan Berhenti dulu.')));
        }
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _setupCard(),
        if (_sides.length >= 2) _resultCard(),
        if (_history.isNotEmpty) _historyCard(),
      ]),
    );
  }
}
