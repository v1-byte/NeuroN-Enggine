import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Logika murni halaman Benchmark (tanpa UI) supaya bisa dites: ringkasan statistik, penilaian, auto-tune
/// thread, riwayat, dan ekspor. Angka kecepatan datang dari engine native (neuron_llama.cpp: nativeBench).

/// Satu putaran uji. Waktu dalam milidetik.
class BenchSampleD {
  const BenchSampleD({
    required this.ppMs,
    required this.tgMs,
    required this.ppTokens,
    required this.tgTokens,
    this.rssBytes = 0,
    this.peakRssBytes = 0,
  });
  final double ppMs;
  final double tgMs;
  final int ppTokens;
  final int tgTokens;
  final int rssBytes; // RSS proses saat putaran selesai (0 = tidak terbaca)
  final int peakRssBytes; // puncak RSS proses sejak dimulai (VmHWM), termasuk saat model dimuat

  double get ppTps => ppMs > 0 ? ppTokens * 1000.0 / ppMs : 0;
  double get tgTps => tgMs > 0 ? tgTokens * 1000.0 / tgMs : 0;

  factory BenchSampleD.fromMap(Map<dynamic, dynamic> m) => BenchSampleD(
        ppMs: (m['ppMs'] as num?)?.toDouble() ?? 0,
        tgMs: (m['tgMs'] as num?)?.toDouble() ?? 0,
        ppTokens: (m['ppTokens'] as num?)?.toInt() ?? 0,
        tgTokens: (m['tgTokens'] as num?)?.toInt() ?? 0,
        rssBytes: (m['rssBytes'] as num?)?.toInt() ?? 0,
        peakRssBytes: (m['peakRssBytes'] as num?)?.toInt() ?? 0,
      );
}

class BenchStat {
  const BenchStat({required this.median, required this.mean, required this.stdev, required this.min, required this.max});
  final double median;
  final double mean;
  final double stdev;
  final double min;
  final double max;
  static const zero = BenchStat(median: 0, mean: 0, stdev: 0, min: 0, max: 0);
}

/// Median, rata-rata, simpangan baku populasi, min, dan maks. Daftar kosong = semua nol.
BenchStat statOf(List<double> v) {
  if (v.isEmpty) return BenchStat.zero;
  final s = List<double>.of(v)..sort();
  final n = s.length;
  final median = n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
  final mean = s.reduce((a, b) => a + b) / n;
  var acc = 0.0;
  for (final x in s) {
    acc += (x - mean) * (x - mean);
  }
  return BenchStat(median: median, mean: mean, stdev: n > 1 ? _sqrt(acc / n) : 0, min: s.first, max: s.last);
}

double _sqrt(double x) {
  if (x <= 0) return 0;
  var g = x;
  for (var i = 0; i < 40; i++) {
    g = (g + x / g) / 2;
  }
  return g;
}

/// Pengaturan uji. pp = token prompt, tg = token generate, reps = jumlah putaran dihitung.
enum BenchPreset { cepat, standar, berat }

class BenchSetup {
  const BenchSetup({required this.pp, required this.tg, required this.reps, required this.warmup});
  final int pp;
  final int tg;
  final int reps;
  final bool warmup;
}

BenchSetup benchSetup(BenchPreset p) => switch (p) {
      BenchPreset.cepat => const BenchSetup(pp: 128, tg: 32, reps: 1, warmup: false),
      BenchPreset.standar => const BenchSetup(pp: 512, tg: 128, reps: 3, warmup: true),
      BenchPreset.berat => const BenchSetup(pp: 1024, tg: 256, reps: 3, warmup: true),
    };

String benchPresetLabel(BenchPreset p) => switch (p) {
      BenchPreset.cepat => 'Cepat',
      BenchPreset.standar => 'Standar',
      BenchPreset.berat => 'Berat',
    };

String benchPresetHint(BenchPreset p) {
  final s = benchSetup(p);
  return '${s.pp} token prompt, ${s.tg} token generate, ${s.reps}× putaran${s.warmup ? ' + pemanasan' : ''}';
}

/// Penilaian kecepatan generate (token/detik) untuk pemakaian chat. Ambang kasar: ±5 tok/s kira-kira kecepatan baca manusia.
String speedRating(double tgTps) {
  if (tgTps >= 20) return 'Sangat lancar';
  if (tgTps >= 10) return 'Lancar';
  if (tgTps >= 5) return 'Cukup (setara kecepatan baca)';
  if (tgTps >= 2) return 'Lambat';
  if (tgTps > 0) return 'Sangat lambat';
  return '-';
}

/// Perkiraan lama menunggu jawaban pertama untuk prompt [tokens] token (prefill + 1 token generate).
double estimateFirstTokenSeconds({required double ppTps, required double tgTps, required int tokens}) {
  if (ppTps <= 0) return 0;
  return tokens / ppTps + (tgTps > 0 ? 1 / tgTps : 0);
}

/// Pilih jumlah thread dari hasil auto-tune {thread: token/detik}. Yang tercepat menang, tetapi bila ada thread
/// lebih sedikit dalam [tolerance] (3%) dari yang tercepat, pilih yang lebih sedikit (hemat baterai/panas, UI tetap lancar).
int? pickBestThreads(Map<int, double> tgByThreads, {double tolerance = 0.03}) {
  final valid = tgByThreads.entries.where((e) => e.value > 0).toList();
  if (valid.isEmpty) return null;
  final best = valid.map((e) => e.value).reduce((a, b) => a > b ? a : b);
  final close = valid.where((e) => e.value >= best * (1 - tolerance)).map((e) => e.key).toList()..sort();
  return close.first;
}

String formatBytes(num bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

String fitLabel(String verdict) => switch (verdict) {
      'COMFORTABLE' => 'Muat dengan nyaman',
      'TIGHT' => 'Mepet — tutup aplikasi lain atau kecilkan konteks',
      'WONT_FIT' => 'Kemungkinan tidak muat di RAM bebas',
      _ => 'Tidak diketahui',
    };

/// Satu hasil benchmark yang disimpan di riwayat.
class BenchRecord {
  const BenchRecord({
    required this.ts,
    required this.model,
    this.device = '',
    this.modelBytes = 0,
    this.backend = 'CPU',
    this.threads = 0,
    this.gpuLayers = 0,
    this.batch = 0,
    this.flashAttn = false,
    this.kvType = 'f16',
    this.nCtx = 0,
    required this.pp,
    required this.tg,
    required this.reps,
    required this.ppTps,
    this.ppSd = 0,
    required this.tgTps,
    this.tgSd = 0,
    this.qualityPass = -1,
    this.qualityTotal = 0,
    this.peakRamBytes = 0,
  });

  final String ts; // ISO-8601
  final String model;
  final String device;
  final int modelBytes;
  final String backend;
  final int threads;
  final int gpuLayers;
  final int batch;
  final bool flashAttn;
  final String kvType;
  final int nCtx;
  final int pp;
  final int tg;
  final int reps;
  final double ppTps;
  final double ppSd;
  final double tgTps;
  final double tgSd;
  final int qualityPass; // -1 = belum diuji
  final int qualityTotal;
  final int peakRamBytes; // puncak RSS proses selama uji; 0 = tidak diukur

  bool get hasQuality => qualityPass >= 0 && qualityTotal > 0;

  BenchRecord withQuality(int pass, int total) => BenchRecord(
        ts: ts, model: model, device: device, modelBytes: modelBytes, backend: backend, threads: threads,
        gpuLayers: gpuLayers, batch: batch, flashAttn: flashAttn, kvType: kvType, nCtx: nCtx, pp: pp, tg: tg,
        reps: reps, ppTps: ppTps, ppSd: ppSd, tgTps: tgTps, tgSd: tgSd, qualityPass: pass, qualityTotal: total,
        peakRamBytes: peakRamBytes,
      );

  Map<String, dynamic> toJson() => {
        'ts': ts, 'model': model, 'device': device, 'modelBytes': modelBytes, 'backend': backend,
        'threads': threads, 'gpuLayers': gpuLayers, 'batch': batch, 'flashAttn': flashAttn, 'kvType': kvType,
        'nCtx': nCtx, 'pp': pp, 'tg': tg, 'reps': reps, 'ppTps': ppTps, 'ppSd': ppSd, 'tgTps': tgTps, 'tgSd': tgSd,
        'qualityPass': qualityPass, 'qualityTotal': qualityTotal, 'peakRamBytes': peakRamBytes,
      };

  factory BenchRecord.fromJson(Map<String, dynamic> j) => BenchRecord(
        ts: j['ts'] as String? ?? '',
        model: j['model'] as String? ?? '',
        device: j['device'] as String? ?? '',
        modelBytes: (j['modelBytes'] as num?)?.toInt() ?? 0,
        backend: j['backend'] as String? ?? 'CPU',
        threads: (j['threads'] as num?)?.toInt() ?? 0,
        gpuLayers: (j['gpuLayers'] as num?)?.toInt() ?? 0,
        batch: (j['batch'] as num?)?.toInt() ?? 0,
        flashAttn: j['flashAttn'] == true,
        kvType: j['kvType'] as String? ?? 'f16',
        nCtx: (j['nCtx'] as num?)?.toInt() ?? 0,
        pp: (j['pp'] as num?)?.toInt() ?? 0,
        tg: (j['tg'] as num?)?.toInt() ?? 0,
        reps: (j['reps'] as num?)?.toInt() ?? 1,
        ppTps: (j['ppTps'] as num?)?.toDouble() ?? 0,
        ppSd: (j['ppSd'] as num?)?.toDouble() ?? 0,
        tgTps: (j['tgTps'] as num?)?.toDouble() ?? 0,
        tgSd: (j['tgSd'] as num?)?.toDouble() ?? 0,
        qualityPass: (j['qualityPass'] as num?)?.toInt() ?? -1,
        qualityTotal: (j['qualityTotal'] as num?)?.toInt() ?? 0,
        peakRamBytes: (j['peakRamBytes'] as num?)?.toInt() ?? 0,
      );
}

/// Ringkas beberapa putaran menjadi satu record (median tiap metrik).
BenchRecord summarize({
  required List<BenchSampleD> samples,
  required String ts,
  required String model,
  required int pp,
  required int tg,
  String device = '',
  int modelBytes = 0,
  String backend = 'CPU',
  int threads = 0,
  int gpuLayers = 0,
  int batch = 0,
  bool flashAttn = false,
  String kvType = 'f16',
  int nCtx = 0,
}) {
  final p = statOf(samples.map((s) => s.ppTps).toList());
  final g = statOf(samples.map((s) => s.tgTps).toList());
  return BenchRecord(
    ts: ts, model: model, device: device, modelBytes: modelBytes, backend: backend, threads: threads,
    gpuLayers: gpuLayers, batch: batch, flashAttn: flashAttn, kvType: kvType, nCtx: nCtx, pp: pp, tg: tg,
    reps: samples.length, ppTps: p.median, ppSd: p.stdev, tgTps: g.median, tgSd: g.stdev,
    peakRamBytes: samples.fold<int>(0, (m, x) => x.peakRssBytes > m ? x.peakRssBytes : m),
  );
}

/// "CPU" atau "Vulkan" dari string info sistem native (lihat nativeSystemInfo: "... | VULKAN=on|off").
String backendLabel(String systemInfo, int gpuLayers) {
  if (gpuLayers <= 0) return 'CPU';
  final vk = systemInfo.contains('VULKAN=on');
  final cl = systemInfo.contains('OPENCL=on');
  if (vk && cl) return 'GPU';
  if (cl) return 'OpenCL';
  if (vk) return 'Vulkan';
  return 'CPU';
}

/// Hasil satu kandidat di uji akselerasi. [gpuLayersApplied] = 0 pada kandidat GPU berarti driver gagal dan
/// engine jatuh ke CPU, jadi angkanya bukan kecepatan GPU.
class AccelResult {
  const AccelResult({required this.sample, required this.gpuLayersApplied, this.warnings = const []});
  final BenchSampleD sample;
  final int gpuLayersApplied;
  final List<String> warnings;

  factory AccelResult.fromMap(Map<dynamic, dynamic> m) => AccelResult(
        sample: BenchSampleD.fromMap(m),
        gpuLayersApplied: (m['gpuLayersApplied'] as num?)?.toInt() ?? 0,
        warnings: List<String>.from((m['warnings'] as List?) ?? const []),
      );
}

/// Pilih akselerator dari hasil {id: token/detik generate}. GPU/NPU hanya menang bila lebih cepat dari CPU
/// minimal [margin] (10%): selisih kecil tidak sepadan dengan panas, baterai, dan risiko driver.
String? pickBestAccel(Map<String, double> tgById, {double margin = 0.10}) {
  final valid = tgById.entries.where((e) => e.value > 0).toList();
  if (valid.isEmpty) return null;
  final fastest = valid.reduce((a, b) => b.value > a.value ? b : a);
  final cpu = tgById['cpu'] ?? 0;
  if (fastest.key == 'cpu') return 'cpu';
  if (cpu > 0 && fastest.value < cpu * (1 + margin)) return 'cpu';
  return fastest.key;
}

const kBenchHistoryMax = 50;

/// Tambahkan [r] di depan; riwayat dipangkas ke [max] terbaru.
List<BenchRecord> addRecord(List<BenchRecord> history, BenchRecord r, {int max = kBenchHistoryMax}) {
  final out = <BenchRecord>[r, ...history];
  return out.length > max ? out.sublist(0, max) : out;
}

/// Record sebelumnya dengan model + pengaturan uji yang sama (untuk membandingkan), atau null.
BenchRecord? previousComparable(List<BenchRecord> history, BenchRecord r) {
  for (final h in history) {
    if (h.ts == r.ts) continue;
    if (h.model == r.model && h.pp == r.pp && h.tg == r.tg) return h;
  }
  return null;
}

/// "+12%" / "-8%" / "±0%" dibanding [before]; kosong bila [before] tidak valid.
String deltaPercent(double now, double before) {
  if (before <= 0) return '';
  final d = (now - before) / before * 100;
  if (d.abs() < 0.5) return '±0%';
  return '${d > 0 ? '+' : ''}${d.toStringAsFixed(0)}%';
}

String _f1(double v) => v.toStringAsFixed(1);

/// Ringkasan siap tempel (Markdown) untuk dibagikan.
String toMarkdown(BenchRecord r) {
  final b = StringBuffer()
    ..writeln('### NeuroN Engine benchmark')
    ..writeln('- Model: ${r.model}${r.modelBytes > 0 ? ' (${formatBytes(r.modelBytes)})' : ''}')
    ..writeln('- Perangkat: ${r.device.isEmpty ? '-' : r.device}')
    ..writeln('- Backend: ${r.backend}, thread ${r.threads}, GPU layer ${r.gpuLayers}, batch ${r.batch}, KV ${r.kvType}, flash-attn ${r.flashAttn ? 'on' : 'off'}, konteks ${r.nCtx}')
    ..writeln('- Uji: pp${r.pp} / tg${r.tg}, ${r.reps}× putaran (median)')
    ..writeln()
    ..writeln('| Metrik | Hasil |')
    ..writeln('|---|---|')
    ..writeln('| Prefill (pp${r.pp}) | ${_f1(r.ppTps)} ± ${_f1(r.ppSd)} tok/s |')
    ..writeln('| Generate (tg${r.tg}) | ${_f1(r.tgTps)} ± ${_f1(r.tgSd)} tok/s |')
    ..writeln('| Penilaian | ${speedRating(r.tgTps)} |');
  if (r.peakRamBytes > 0) b.writeln('| RAM puncak proses | ${formatBytes(r.peakRamBytes)} |');
  if (r.hasQuality) b.writeln('| Kualitas (mini-suite) | ${r.qualityPass}/${r.qualityTotal} |');
  return b.toString().trimRight();
}

/// JSON ringkas untuk dibagikan/dibandingkan (skema "neuron-bench/1"). Hanya angka uji dan spesifikasi perangkat;
/// TIDAK memuat riwayat chat, prompt, atau data pribadi. Tidak ada yang dikirim otomatis: pengguna menyalin sendiri.
String toShareJson(BenchRecord r) => const JsonEncoder.withIndent('  ').convert({
      'schema': 'neuron-bench/1',
      'ts': r.ts,
      'device': r.device,
      'model': r.model,
      'modelBytes': r.modelBytes,
      'backend': r.backend,
      'threads': r.threads,
      'gpuLayers': r.gpuLayers,
      'batch': r.batch,
      'flashAttn': r.flashAttn,
      'kvType': r.kvType,
      'nCtx': r.nCtx,
      'test': {'pp': r.pp, 'tg': r.tg, 'reps': r.reps},
      'ppTps': double.parse(r.ppTps.toStringAsFixed(2)),
      'tgTps': double.parse(r.tgTps.toStringAsFixed(2)),
      if (r.peakRamBytes > 0) 'peakRamBytes': r.peakRamBytes,
      if (r.hasQuality) 'quality': {'pass': r.qualityPass, 'total': r.qualityTotal},
    });

String _csvCell(String s) => s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;

String toCsv(List<BenchRecord> rows) {
  const head = 'waktu,model,perangkat,backend,thread,gpu_layer,batch,kv,flash_attn,konteks,pp,tg,putaran,pp_tps,pp_sd,tg_tps,tg_sd,kualitas_lulus,kualitas_total,ram_puncak_mb';
  final lines = <String>[head];
  for (final r in rows) {
    lines.add([
      r.ts, r.model, r.device, r.backend, '${r.threads}', '${r.gpuLayers}', '${r.batch}', r.kvType, '${r.flashAttn}',
      '${r.nCtx}', '${r.pp}', '${r.tg}', '${r.reps}', r.ppTps.toStringAsFixed(2), r.ppSd.toStringAsFixed(2),
      r.tgTps.toStringAsFixed(2), r.tgSd.toStringAsFixed(2), '${r.qualityPass}', '${r.qualityTotal}',
      (r.peakRamBytes / (1024 * 1024)).toStringAsFixed(0),
    ].map(_csvCell).join(','));
  }
  return lines.join('\n');
}

// ---------- Benchmark A/B (bandingkan dua model di perangkat yang sama) ----------

/// Hasil satu sisi A/B. [ramBytes] = puncak RAM proses bila [ramIsPeak], selain itu RSS saat uji selesai (perkiraan).
class AbSide {
  const AbSide({
    required this.record,
    this.loadMs = 0,
    this.ramBytes = 0,
    this.ramIsPeak = false,
    this.quality = const [],
    this.gpuLayersApplied = 0,
    this.visits = const [],
  });
  final BenchRecord record;
  final int loadMs;
  final int ramBytes;
  final bool ramIsPeak;
  final List<QualityRow> quality;
  final int gpuLayersApplied;
  final List<AbVisit> visits; // satu entri per kunjungan ke model ini (urutan seimbang: 2 atau lebih); kosong = data lama

  String get name => record.model;
  bool get hasQuality => quality.isNotEmpty;
  int get qualityPass => quality.where((q) => q.passed).length;
  int get qualityTotal => quality.length;
}

enum AbWinner { a, b, tie, unknown }

/// Satu baris perbandingan. [aText]/[bText] sudah diformat; [winner] sudah memperhitungkan derau.
class AbMetric {
  const AbMetric({required this.label, required this.aText, required this.bText, required this.winner, this.note = ''});
  final String label;
  final String aText;
  final String bText;
  final AbWinner winner;
  final String note;
}

/// Pemenang untuk metrik yang makin besar makin baik (tok/s, skor). Seri bila selisih relatif <= [margin]
/// atau selisih mutlak <= jumlah simpangan baku ([aSd] + [bSd]), karena itu masih dalam derau pengukuran.
AbWinner compareHigherBetter(double a, double b, {double aSd = 0, double bSd = 0, double margin = 0.05}) {
  if (a <= 0 || b <= 0) return AbWinner.unknown;
  final hi = a > b ? a : b;
  final diff = (a - b).abs();
  if (diff / hi <= margin || diff <= aSd + bSd) return AbWinner.tie;
  return a > b ? AbWinner.a : AbWinner.b;
}

/// Pemenang untuk metrik yang makin kecil makin baik (RAM, waktu muat). Nilai <= 0 dianggap tidak terukur.
AbWinner compareLowerBetter(double a, double b, {double margin = 0.05}) {
  if (a <= 0 || b <= 0) return AbWinner.unknown;
  final hi = a > b ? a : b;
  if ((a - b).abs() / hi <= margin) return AbWinner.tie;
  return a < b ? AbWinner.a : AbWinner.b;
}

/// Skor kualitas (jumlah lulus) memakai ambang seri satu kasus: dengan 12 kasus, selisih 1 masih derau.
AbWinner compareQuality(int passA, int passB) {
  if ((passA - passB).abs() <= 1) return AbWinner.tie;
  return passA > passB ? AbWinner.a : AbWinner.b;
}

String _ratio(double a, double b) {
  if (a <= 0 || b <= 0) return '';
  final hi = a > b ? a : b;
  final lo = a > b ? b : a;
  return '${(hi / lo).toStringAsFixed(2)}×';
}

/// Baris perbandingan lengkap. Metrik yang tidak terukur di salah satu sisi tetap tampil dengan pemenang `unknown`.
List<AbMetric> compareAb(AbSide a, AbSide b) {
  final ra = a.record;
  final rb = b.record;
  final rows = <AbMetric>[
    AbMetric(
      label: 'Generate (tok/s)',
      aText: _f1(ra.tgTps),
      bText: _f1(rb.tgTps),
      winner: compareHigherBetter(ra.tgTps, rb.tgTps, aSd: ra.tgSd, bSd: rb.tgSd),
      note: _ratio(ra.tgTps, rb.tgTps),
    ),
    AbMetric(
      label: 'Prefill (tok/s)',
      aText: _f1(ra.ppTps),
      bText: _f1(rb.ppTps),
      winner: compareHigherBetter(ra.ppTps, rb.ppTps, aSd: ra.ppSd, bSd: rb.ppSd),
      note: _ratio(ra.ppTps, rb.ppTps),
    ),
    AbMetric(
      label: 'Waktu muat',
      aText: a.loadMs > 0 ? '${(a.loadMs / 1000).toStringAsFixed(1)} dtk' : '-',
      bText: b.loadMs > 0 ? '${(b.loadMs / 1000).toStringAsFixed(1)} dtk' : '-',
      winner: compareLowerBetter(a.loadMs.toDouble(), b.loadMs.toDouble(), margin: 0.1),
    ),
    AbMetric(
      label: a.ramIsPeak && b.ramIsPeak ? 'RAM puncak' : 'RAM proses (perkiraan)',
      aText: a.ramBytes > 0 ? formatBytes(a.ramBytes) : '-',
      bText: b.ramBytes > 0 ? formatBytes(b.ramBytes) : '-',
      winner: compareLowerBetter(a.ramBytes.toDouble(), b.ramBytes.toDouble()),
    ),
    AbMetric(
      label: 'Ukuran berkas',
      aText: ra.modelBytes > 0 ? formatBytes(ra.modelBytes) : '-',
      bText: rb.modelBytes > 0 ? formatBytes(rb.modelBytes) : '-',
      winner: compareLowerBetter(ra.modelBytes.toDouble(), rb.modelBytes.toDouble()),
    ),
  ];
  if (a.hasQuality || b.hasQuality) {
    final both = a.hasQuality && b.hasQuality;
    rows.add(AbMetric(
      label: 'Kualitas (lulus)',
      aText: a.hasQuality ? '${a.qualityPass}/${a.qualityTotal}' : '-',
      bText: b.hasQuality ? '${b.qualityPass}/${b.qualityTotal}' : '-',
      winner: both ? compareQuality(a.qualityPass, b.qualityPass) : AbWinner.unknown,
    ));
  }
  return rows;
}

String _winnerName(AbWinner w) => switch (w) { AbWinner.a => 'A', AbWinner.b => 'B', AbWinner.tie => 'seri', AbWinner.unknown => '-' };

/// Ringkasan satu kalimat-dua kalimat. TIDAK menyebut satu pemenang keseluruhan: kecepatan, kualitas, dan RAM saling tukar.
String abSummary(AbSide a, AbSide b) {
  final rows = compareAb(a, b);
  AbMetric row(String label) => rows.firstWhere((r) => r.label.startsWith(label), orElse: () => const AbMetric(label: '', aText: '', bText: '', winner: AbWinner.unknown));
  final parts = <String>[];
  final g = row('Generate');
  if (g.winner == AbWinner.a || g.winner == AbWinner.b) {
    parts.add('${_winnerName(g.winner)} lebih cepat menjawab (${g.note.isEmpty ? '' : '${g.note}, '}${g.aText} vs ${g.bText} tok/s).');
  } else if (g.winner == AbWinner.tie) {
    parts.add('Kecepatan menjawab setara (selisih dalam derau ukur).');
  }
  final q = row('Kualitas');
  if (q.winner == AbWinner.a || q.winner == AbWinner.b) {
    parts.add('Kualitas mini-suite: ${_winnerName(q.winner)} lebih tinggi (${q.aText} vs ${q.bText}).');
  } else if (q.winner == AbWinner.tie) {
    parts.add('Kualitas mini-suite setara (${q.aText} vs ${q.bText}).');
  }
  final r = row('RAM');
  if (r.winner == AbWinner.a || r.winner == AbWinner.b) {
    parts.add('${_winnerName(r.winner)} memakai RAM lebih sedikit (${r.aText} vs ${r.bText}).');
  }
  if (parts.isEmpty) return 'Data belum cukup untuk membandingkan.';
  return parts.join(' ');
}

/// Ringkasan siap tempel (Markdown) untuk dibagikan.
String abToMarkdown(AbSide a, AbSide b, {String device = ''}) {
  final buf = StringBuffer()
    ..writeln('### NeuroN Engine A/B')
    ..writeln('- A: ${a.name}')
    ..writeln('- B: ${b.name}')
    ..writeln('- Perangkat: ${device.isEmpty ? (a.record.device.isEmpty ? '-' : a.record.device) : device}')
    ..writeln('- Uji: pp${a.record.pp} / tg${a.record.tg}, ${a.record.reps}× putaran (median); backend ${a.record.backend}, thread ${a.record.threads}')
    ..writeln()
    ..writeln('| Metrik | A | B | Unggul |')
    ..writeln('|---|---|---|---|');
  for (final m in compareAb(a, b)) {
    buf.writeln('| ${m.label} | ${m.aText} | ${m.bText} | ${_winnerName(m.winner)}${m.note.isEmpty ? '' : ' ${m.note}'} |');
  }
  buf
    ..writeln()
    ..write(abSummary(a, b));
  return buf.toString();
}

extension AbSideJson on AbSide {
  Map<String, dynamic> toJson() => {
        'record': record.toJson(),
        'loadMs': loadMs,
        'ramBytes': ramBytes,
        'ramIsPeak': ramIsPeak,
        'quality': quality.map((q) => q.toJson()).toList(),
        'gpuLayersApplied': gpuLayersApplied,
        'visits': visits.map((v) => v.toJson()).toList(),
      };
}

AbSide abSideFromJson(Map<String, dynamic> j) => AbSide(
      record: BenchRecord.fromJson(Map<String, dynamic>.from((j['record'] as Map?) ?? const {})),
      loadMs: (j['loadMs'] as num?)?.toInt() ?? 0,
      ramBytes: (j['ramBytes'] as num?)?.toInt() ?? 0,
      ramIsPeak: j['ramIsPeak'] == true,
      quality: ((j['quality'] as List?) ?? const []).whereType<Map>().map((e) => QualityRow.fromMap(e)).toList(),
      gpuLayersApplied: (j['gpuLayersApplied'] as num?)?.toInt() ?? 0,
      visits: ((j['visits'] as List?) ?? const []).whereType<Map>().map((e) => AbVisit.fromJson(Map<String, dynamic>.from(e))).toList(),
    );

/// Satu uji A/B yang selesai (semua sisi lengkap), untuk riwayat. [sides] berisi 2..[kAbMaxModels] model, urut A, B, C, ...
/// Entri lama (kunci `a` dan `b`, tanpa `sides`) tetap terbaca sebagai uji dua model berurutan.
class AbRun {
  const AbRun({required this.ts, required this.sides, this.order = AbOrder.sequential});
  final String ts; // ISO-8601
  final List<AbSide> sides;
  final AbOrder order;

  AbSide get a => sides[0];
  AbSide get b => sides[1];

  Map<String, dynamic> toJson() => {
        'ts': ts,
        'order': abOrderKey(order),
        'sides': sides.map((x) => x.toJson()).toList(),
      };

  factory AbRun.fromJson(Map<String, dynamic> j) {
    final list = <AbSide>[];
    final raw = j['sides'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) list.add(abSideFromJson(Map<String, dynamic>.from(e)));
      }
    } else {
      for (final k in const ['a', 'b']) {
        list.add(abSideFromJson(Map<String, dynamic>.from((j[k] as Map?) ?? const {})));
      }
    }
    while (list.length < 2) {
      list.add(abSideFromJson(const <String, dynamic>{})); // entri rusak: sisi kosong, disaring oleh loadAbHistory
    }
    return AbRun(
      ts: j['ts'] as String? ?? '',
      sides: list.take(kAbMaxModels).toList(),
      order: abOrderFromKey(j['order'] as String?),
    );
  }
}

// ---------- A/B lebih dari dua model dan urutan seimbang (ABBA) ----------

/// Batas model per uji. Tiap model dimuat ulang dari kondisi dingin pada setiap kunjungan (dua kali pada urutan seimbang).
const int kAbMaxModels = 5;

/// [sequential]: A B C (tiap model sekali). [balanced]: maju lalu mundur, A B B A untuk dua model, A B C C B A untuk tiga.
///
/// HP makin panas selama uji, jadi kunjungan belakangan cenderung lebih lambat. Pada urutan maju-mundur, setiap model
/// punya posisi rata-rata yang sama ((2n+1)/2), sehingga penurunan yang kira-kira linear terhadap waktu mengenai semua model
/// sama besar dan saling meniadakan dalam perbandingan. Penurunan yang tidak linear (throttling mendadak) hanya teredam.
enum AbOrder { sequential, balanced }

String abOrderKey(AbOrder o) => o == AbOrder.balanced ? 'balanced' : 'sequential';

AbOrder abOrderFromKey(String? k) => k == 'balanced' ? AbOrder.balanced : AbOrder.sequential;

/// "A", "B", ... untuk indeks model 0, 1, ...
String abLetter(int i) => String.fromCharCode(65 + i);

/// Urutan kunjungan sebagai indeks model. n=2 seimbang -> [0, 1, 1, 0]; n=3 -> [0, 1, 2, 2, 1, 0].
List<int> abSchedule(int n, AbOrder order) {
  if (n <= 0) return const [];
  final forward = <int>[for (var i = 0; i < n; i++) i];
  return order == AbOrder.balanced ? <int>[...forward, ...forward.reversed] : forward;
}

/// "ABBA", "ABCCBA", "AB".
String abScheduleLabel(List<int> schedule) => schedule.map(abLetter).join();

String abOrderLabel(AbOrder o, int n) =>
    '${o == AbOrder.balanced ? 'Seimbang' : 'Berurutan'} ${abScheduleLabel(abSchedule(n, o))}';

String abOrderHint(AbOrder o, int n) {
  final visits = abSchedule(n, o).length;
  if (o == AbOrder.balanced) {
    return '$visits kunjungan: tiap model diuji 2× (maju lalu mundur) dan hasilnya digabung, jadi bias panas yang menaik meredam. Sekitar 2× lebih lama.';
  }
  return '$visits kunjungan: tiap model sekali, berurutan. Model yang diuji lebih awal diuji pada HP yang lebih dingin.';
}

/// Ringkasan satu kunjungan ke satu model; disimpan untuk melihat seberapa jauh laju turun antar kunjungan.
class AbVisit {
  const AbVisit({required this.ppTps, required this.tgTps, this.loadMs = 0});
  final double ppTps;
  final double tgTps;
  final int loadMs;

  Map<String, dynamic> toJson() => {'ppTps': ppTps, 'tgTps': tgTps, 'loadMs': loadMs};

  factory AbVisit.fromJson(Map<String, dynamic> j) => AbVisit(
        ppTps: (j['ppTps'] as num?)?.toDouble() ?? 0,
        tgTps: (j['tgTps'] as num?)?.toDouble() ?? 0,
        loadMs: (j['loadMs'] as num?)?.toInt() ?? 0,
      );
}

/// Gabungkan beberapa kunjungan ke model yang sama menjadi satu sisi. [visits] dan [samples] sejajar (satu entri per kunjungan).
/// Putaran dari semua kunjungan dikumpulkan dulu baru dihitung median dan simpangan bakunya, jadi sebaran akibat panas
/// ikut masuk ke derau dan perbandingan menjadi lebih hati-hati (seri lebih mudah terjadi, bukan kemenangan palsu).
/// Waktu muat = median kunjungan, RAM = maksimum (label "puncak" hanya bila semua kunjungan punya puncak valid),
/// uji kualitas diambil dari kunjungan pertama yang menjalankannya (kualitas tidak bergantung pada panas).
AbSide mergeAbVisits(List<AbSide> visits, List<List<BenchSampleD>> samples) {
  assert(visits.isNotEmpty && visits.length == samples.length);
  final base = visits.first.record;
  final pooled = <BenchSampleD>[for (final s in samples) ...s];
  final rec = summarize(
    samples: pooled,
    ts: base.ts,
    model: base.model,
    pp: base.pp,
    tg: base.tg,
    device: base.device,
    modelBytes: base.modelBytes,
    backend: base.backend,
    threads: base.threads,
    gpuLayers: base.gpuLayers,
    batch: base.batch,
    flashAttn: base.flashAttn,
    kvType: base.kvType,
    nCtx: base.nCtx,
  );
  final loads = <double>[for (final v in visits) if (v.loadMs > 0) v.loadMs.toDouble()];
  var ram = 0;
  for (final v in visits) {
    if (v.ramBytes > ram) ram = v.ramBytes;
  }
  var quality = const <QualityRow>[];
  for (final v in visits) {
    if (v.quality.isNotEmpty) {
      quality = v.quality;
      break;
    }
  }
  return AbSide(
    record: rec,
    loadMs: loads.isEmpty ? 0 : statOf(loads).median.round(),
    ramBytes: ram,
    ramIsPeak: visits.every((v) => v.ramIsPeak),
    quality: quality,
    gpuLayersApplied: visits.first.gpuLayersApplied,
    visits: [for (final v in visits) AbVisit(ppTps: v.record.ppTps, tgTps: v.record.tgTps, loadMs: v.loadMs)],
  );
}

/// Perubahan laju generate dari kunjungan pertama ke terakhir, dalam persen (negatif = melambat). Null bila hanya satu kunjungan.
double? abDriftPercent(AbSide s) {
  if (s.visits.length < 2) return null;
  final first = s.visits.first.tgTps;
  final last = s.visits.last.tgTps;
  if (first <= 0 || last <= 0) return null;
  return (last - first) / first * 100;
}

/// Kalimat tentang pengaruh panas dari selisih antar kunjungan ke model yang sama; null bila tidak ada model yang dikunjungi 2×.
String? abDriftSummary(List<AbSide> sides) {
  final d = <double>[for (final s in sides) if (abDriftPercent(s) != null) abDriftPercent(s)!];
  if (d.isEmpty) return null;
  final mean = d.reduce((a, b) => a + b) / d.length;
  final pct = mean.abs().toStringAsFixed(0);
  if (mean <= -10) {
    return 'HP melambat rata-rata $pct% antara kunjungan pertama dan terakhir. Urutan seimbang meredam bias ini pada perbandingan antar model, '
        'tetapi angka tok/s absolutnya lebih rendah daripada saat HP dingin; ulangi setelah HP dingin bila butuh angka absolut.';
  }
  if (mean >= 10) {
    return 'Kunjungan terakhir justru rata-rata $pct% lebih cepat dari yang pertama. Kemungkinan kunjungan awal terganggu proses lain atau cache berkas masih dingin; '
        'ulangi sebelum mempercayai selisih kecil antar model.';
  }
  return 'Laju antar kunjungan ke model yang sama berbeda kecil (rata-rata ±$pct%): pengaruh panas tampak ringan.';
}

enum AbLead { leader, tie, unknown, info }

/// Satu baris perbandingan untuk N model. [texts] sejajar dengan model. [leaders] terisi hanya bila [lead] = leader:
/// model terbaik ditambah model lain yang tidak bisa dibedakan darinya (masih dalam derau). Bila semua seri, [lead] = tie
/// dan tidak ada yang ditandai. [info] = baris keterangan tanpa pemenang.
class AbMultiMetric {
  const AbMultiMetric({required this.label, required this.texts, this.lead = AbLead.unknown, this.leaders = const {}, this.note = ''});
  final String label;
  final List<String> texts;
  final AbLead lead;
  final Set<int> leaders;
  final String note;
}

class _Lead {
  const _Lead(this.lead, this.who);
  final AbLead lead;
  final Set<int> who;
}

/// [values]: null = tidak terukur. [pair] memutuskan apakah model terbaik dan model lain seri (memakai pembanding berpasangan di atas).
_Lead _pickLeaders(List<double?> values, {required bool higher, required AbWinner Function(int best, int other) pair}) {
  final valid = <int>[for (var i = 0; i < values.length; i++) if (values[i] != null) i];
  if (valid.length < 2) return const _Lead(AbLead.unknown, {});
  var best = valid.first;
  for (final i in valid.skip(1)) {
    final better = higher ? values[i]! > values[best]! : values[i]! < values[best]!;
    if (better) best = i;
  }
  final who = <int>{best};
  for (final i in valid) {
    if (i != best && pair(best, i) == AbWinner.tie) who.add(i);
  }
  if (who.length == valid.length) return const _Lead(AbLead.tie, {});
  return _Lead(AbLead.leader, who);
}

String _spread(List<double?> v) {
  final ok = <double>[for (final x in v) if (x != null) x];
  if (ok.length < 2) return '';
  final hi = ok.reduce((a, b) => a > b ? a : b);
  final lo = ok.reduce((a, b) => a < b ? a : b);
  return _ratio(hi, lo);
}

/// Perbandingan N model (2..[kAbMaxModels]). Aturan seri sama dengan [compareAb]; untuk N=2 hasilnya identik.
List<AbMultiMetric> compareAbMulti(List<AbSide> sides) {
  double? pos(double v) => v > 0 ? v : null;
  AbMultiMetric metric(String label, List<String> texts, _Lead l, {String note = ''}) =>
      AbMultiMetric(label: label, texts: texts, lead: l.lead, leaders: l.who, note: note);

  final tg = <double?>[for (final s in sides) pos(s.record.tgTps)];
  final pp = <double?>[for (final s in sides) pos(s.record.ppTps)];
  final load = <double?>[for (final s in sides) pos(s.loadMs.toDouble())];
  final ram = <double?>[for (final s in sides) pos(s.ramBytes.toDouble())];
  final size = <double?>[for (final s in sides) pos(s.record.modelBytes.toDouble())];
  final allPeak = sides.every((s) => s.ramIsPeak);

  final rows = <AbMultiMetric>[
    metric(
      'Generate (tok/s)',
      [for (final s in sides) _f1(s.record.tgTps)],
      _pickLeaders(tg, higher: true, pair: (x, y) => compareHigherBetter(sides[x].record.tgTps, sides[y].record.tgTps, aSd: sides[x].record.tgSd, bSd: sides[y].record.tgSd)),
      note: _spread(tg),
    ),
    metric(
      'Prefill (tok/s)',
      [for (final s in sides) _f1(s.record.ppTps)],
      _pickLeaders(pp, higher: true, pair: (x, y) => compareHigherBetter(sides[x].record.ppTps, sides[y].record.ppTps, aSd: sides[x].record.ppSd, bSd: sides[y].record.ppSd)),
      note: _spread(pp),
    ),
    metric(
      'Waktu muat',
      [for (final s in sides) s.loadMs > 0 ? '${(s.loadMs / 1000).toStringAsFixed(1)} dtk' : '-'],
      _pickLeaders(load, higher: false, pair: (x, y) => compareLowerBetter(load[x]!, load[y]!, margin: 0.1)),
    ),
    metric(
      allPeak ? 'RAM puncak' : 'RAM proses (perkiraan)',
      [for (final s in sides) s.ramBytes > 0 ? formatBytes(s.ramBytes) : '-'],
      _pickLeaders(ram, higher: false, pair: (x, y) => compareLowerBetter(ram[x]!, ram[y]!)),
    ),
    metric(
      'Ukuran berkas',
      [for (final s in sides) s.record.modelBytes > 0 ? formatBytes(s.record.modelBytes) : '-'],
      _pickLeaders(size, higher: false, pair: (x, y) => compareLowerBetter(size[x]!, size[y]!)),
    ),
  ];
  if (sides.any((s) => s.hasQuality)) {
    final q = <double?>[for (final s in sides) s.hasQuality ? s.qualityPass.toDouble() : null];
    rows.add(metric(
      'Kualitas (lulus)',
      [for (final s in sides) s.hasQuality ? '${s.qualityPass}/${s.qualityTotal}' : '-'],
      _pickLeaders(q, higher: true, pair: (x, y) => compareQuality(sides[x].qualityPass, sides[y].qualityPass)),
    ));
  }
  if (sides.any((s) => abDriftPercent(s) != null)) {
    rows.add(AbMultiMetric(
      label: 'Laju generate, kunjungan terakhir vs pertama',
      texts: [for (final s in sides) abDriftPercent(s) == null ? '-' : deltaPercent(s.visits.last.tgTps, s.visits.first.tgTps)],
      lead: AbLead.info,
    ));
  }
  return rows;
}

/// "A", "A dan B", "A, B, dan C".
String _letters(Iterable<int> idx) {
  final l = idx.toList()..sort();
  final s = [for (final i in l) abLetter(i)];
  if (s.length == 1) return s.first;
  if (s.length == 2) return '${s[0]} dan ${s[1]}';
  return '${s.sublist(0, s.length - 1).join(', ')}, dan ${s.last}';
}

/// Ringkasan N model. Seperti [abSummary], TIDAK menobatkan satu pemenang keseluruhan: kecepatan, kualitas, dan RAM saling tukar.
String abMultiSummary(List<AbSide> sides) {
  final rows = compareAbMulti(sides);
  AbMultiMetric? row(String prefix) {
    for (final r in rows) {
      if (r.label.startsWith(prefix)) return r;
    }
    return null;
  }

  String vals(AbMultiMetric m) => [for (var i = 0; i < m.texts.length; i++) '${abLetter(i)} ${m.texts[i]}'].join(' · ');
  final parts = <String>[];

  final g = row('Generate');
  if (g != null) {
    if (g.lead == AbLead.leader) {
      parts.add(g.leaders.length == 1
          ? '${_letters(g.leaders)} paling cepat menjawab (${vals(g)} tok/s).'
          : '${_letters(g.leaders)} setara sebagai yang tercepat menjawab (${vals(g)} tok/s).');
    } else if (g.lead == AbLead.tie) {
      parts.add('Kecepatan menjawab setara (selisih dalam derau ukur).');
    }
  }
  final q = row('Kualitas');
  if (q != null) {
    if (q.lead == AbLead.leader) {
      parts.add(q.leaders.length == 1
          ? 'Kualitas mini-suite: ${_letters(q.leaders)} tertinggi (${vals(q)}).'
          : 'Kualitas mini-suite: ${_letters(q.leaders)} setara sebagai yang tertinggi (${vals(q)}).');
    } else if (q.lead == AbLead.tie) {
      parts.add('Kualitas mini-suite setara (${vals(q)}).');
    }
  }
  final r = row('RAM');
  if (r != null && r.lead == AbLead.leader) {
    parts.add('${_letters(r.leaders)} memakai RAM paling sedikit (${vals(r)}).');
  }
  if (parts.isEmpty) return 'Data belum cukup untuk membandingkan.';
  return parts.join(' ');
}

String _leadCell(AbMultiMetric m) {
  final w = switch (m.lead) {
    AbLead.leader => (m.leaders.toList()..sort()).map(abLetter).join('+'),
    AbLead.tie => 'seri',
    AbLead.unknown => '-',
    AbLead.info => '',
  };
  return m.note.isEmpty ? w : '$w ${m.note}'.trim();
}

/// Ringkasan siap tempel (Markdown) untuk N model, termasuk urutan uji dan catatan pengaruh panas.
String abMultiToMarkdown(List<AbSide> sides, {String device = '', AbOrder order = AbOrder.sequential}) {
  final first = sides.first.record;
  final n = sides.length;
  final buf = StringBuffer()..writeln('### NeuroN Engine A/B');
  for (var i = 0; i < n; i++) {
    buf.writeln('- ${abLetter(i)}: ${sides[i].name}');
  }
  buf
    ..writeln('- Perangkat: ${device.isEmpty ? (first.device.isEmpty ? '-' : first.device) : device}')
    ..writeln('- Uji: pp${first.pp} / tg${first.tg}, ${first.reps}× putaran (median); backend ${first.backend}, thread ${first.threads}')
    ..writeln('- Urutan: ${abOrderLabel(order, n)}${order == AbOrder.balanced ? ' (tiap model 2×, hasil digabung)' : ''}')
    ..writeln()
    ..writeln('| Metrik | ${[for (var i = 0; i < n; i++) abLetter(i)].join(' | ')} | Unggul |')
    ..writeln('|---|${List.filled(n + 1, '---').join('|')}|');
  for (final m in compareAbMulti(sides)) {
    buf.writeln('| ${m.label} | ${m.texts.join(' | ')} | ${_leadCell(m)} |');
  }
  buf
    ..writeln()
    ..write(abMultiSummary(sides));
  final drift = abDriftSummary(sides);
  if (drift != null) buf.write('\n\n$drift');
  return buf.toString();
}

/// JSON ringkas untuk N model (skema "neuron-bench-ab/2"). Seperti /1: hanya angka uji dan spesifikasi perangkat,
/// tanpa chat, prompt, atau teks jawaban model, dan tidak ada yang dikirim otomatis.
String abMultiToShareJson(List<AbSide> sides, {AbOrder order = AbOrder.sequential}) {
  final first = sides.first;
  Map<String, dynamic> side(int i) {
    final x = sides[i];
    return {
      'letter': abLetter(i),
      'model': x.record.model,
      'modelBytes': x.record.modelBytes,
      'ppTps': double.parse(x.record.ppTps.toStringAsFixed(2)),
      'ppSd': double.parse(x.record.ppSd.toStringAsFixed(2)),
      'tgTps': double.parse(x.record.tgTps.toStringAsFixed(2)),
      'tgSd': double.parse(x.record.tgSd.toStringAsFixed(2)),
      'loadMs': x.loadMs,
      if (x.ramBytes > 0) 'ramBytes': x.ramBytes,
      if (x.ramBytes > 0) 'ramIsPeak': x.ramIsPeak,
      if (x.hasQuality) 'quality': {'pass': x.qualityPass, 'total': x.qualityTotal},
      if (x.visits.isNotEmpty) 'visits': [for (final v in x.visits) {'ppTps': double.parse(v.ppTps.toStringAsFixed(2)), 'tgTps': double.parse(v.tgTps.toStringAsFixed(2)), 'loadMs': v.loadMs}],
    };
  }

  String winner(AbMultiMetric m) => switch (m.lead) {
        AbLead.leader => (m.leaders.toList()..sort()).map((i) => abLetter(i).toLowerCase()).join(','),
        AbLead.tie => 'tie',
        AbLead.unknown => 'unknown',
        AbLead.info => 'info',
      };

  return const JsonEncoder.withIndent('  ').convert({
    'schema': 'neuron-bench-ab/2',
    'ts': first.record.ts,
    'device': first.record.device,
    'backend': first.record.backend,
    'threads': first.record.threads,
    'gpuLayers': first.gpuLayersApplied,
    'nCtx': first.record.nCtx,
    'test': {'pp': first.record.pp, 'tg': first.record.tg, 'reps': first.record.reps},
    'order': {'mode': abOrderKey(order), 'schedule': abScheduleLabel(abSchedule(sides.length, order))},
    'models': [for (var i = 0; i < sides.length; i++) side(i)],
    'winners': {for (final m in compareAbMulti(sides)) if (m.lead != AbLead.info) m.label: winner(m)},
  });
}

const int kAbHistoryMax = 20;

/// Tambahkan di depan (terbaru dulu), batasi [max] entri.
List<AbRun> addAbRun(List<AbRun> history, AbRun r, {int max = kAbHistoryMax}) => [r, ...history].take(max).toList();

String _winnerKey(AbWinner w) => switch (w) { AbWinner.a => 'a', AbWinner.b => 'b', AbWinner.tie => 'tie', AbWinner.unknown => 'unknown' };

/// JSON ringkas untuk dibagikan (skema "neuron-bench-ab/1"). Hanya angka uji dan spesifikasi perangkat;
/// TIDAK memuat chat, prompt, atau teks jawaban model. Tidak ada yang dikirim otomatis: pengguna menyalin sendiri.
String abToShareJson(AbSide a, AbSide b) {
  Map<String, dynamic> side(AbSide x) => {
        'model': x.record.model,
        'modelBytes': x.record.modelBytes,
        'ppTps': double.parse(x.record.ppTps.toStringAsFixed(2)),
        'ppSd': double.parse(x.record.ppSd.toStringAsFixed(2)),
        'tgTps': double.parse(x.record.tgTps.toStringAsFixed(2)),
        'tgSd': double.parse(x.record.tgSd.toStringAsFixed(2)),
        'loadMs': x.loadMs,
        if (x.ramBytes > 0) 'ramBytes': x.ramBytes,
        if (x.ramBytes > 0) 'ramIsPeak': x.ramIsPeak,
        if (x.hasQuality) 'quality': {'pass': x.qualityPass, 'total': x.qualityTotal},
      };
  return const JsonEncoder.withIndent('  ').convert({
    'schema': 'neuron-bench-ab/1',
    'ts': a.record.ts,
    'device': a.record.device,
    'backend': a.record.backend,
    'threads': a.record.threads,
    'gpuLayers': a.gpuLayersApplied,
    'nCtx': a.record.nCtx,
    'test': {'pp': a.record.pp, 'tg': a.record.tg, 'reps': a.record.reps},
    'a': side(a),
    'b': side(b),
    'winners': {for (final m in compareAb(a, b)) m.label: _winnerKey(m.winner)},
  });
}

const _kAbHistoryKey = 'bench_ab_history_v1';

Future<List<AbRun>> loadAbHistory() async {
  final p = await SharedPreferences.getInstance();
  final raw = p.getString(_kAbHistoryKey);
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => AbRun.fromJson(Map<String, dynamic>.from(e)))
        .where((r) => r.sides.every((x) => x.record.model.isNotEmpty))
        .take(kAbHistoryMax)
        .toList();
  } catch (_) {
    return const []; // riwayat rusak tidak boleh menghalangi uji baru
  }
}

Future<void> saveAbHistory(List<AbRun> rows) async {
  final p = await SharedPreferences.getInstance();
  await p.setString(_kAbHistoryKey, jsonEncode(rows.map((e) => e.toJson()).toList()));
}

Future<void> clearAbHistory() async {
  final p = await SharedPreferences.getInstance();
  await p.remove(_kAbHistoryKey);
}

const _kHistoryKey = 'bench_history_v1';

Future<List<BenchRecord>> loadBenchHistory() async {
  final p = await SharedPreferences.getInstance();
  final raw = p.getString(_kHistoryKey);
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return list.whereType<Map>().map((e) => BenchRecord.fromJson(Map<String, dynamic>.from(e))).toList();
  } catch (_) {
    return const []; // riwayat rusak tidak boleh menghalangi benchmark baru
  }
}

Future<void> saveBenchHistory(List<BenchRecord> rows) async {
  final p = await SharedPreferences.getInstance();
  await p.setString(_kHistoryKey, jsonEncode(rows.map((e) => e.toJson()).toList()));
}

Future<void> clearBenchHistory() async {
  final p = await SharedPreferences.getInstance();
  await p.remove(_kHistoryKey);
}

/// Hasil satu kasus uji kualitas dari native.
class QualityRow {
  const QualityRow({required this.name, required this.passed, this.output = '', this.missing = const [], this.ms = 0, this.tokens = 0});
  final String name;
  final bool passed;
  final String output;
  final List<String> missing;
  final int ms;
  final int tokens;

  factory QualityRow.fromMap(Map<dynamic, dynamic> m) => QualityRow(
        name: m['name'] as String? ?? '',
        passed: m['passed'] == true,
        output: m['output'] as String? ?? '',
        missing: List<String>.from((m['missing'] as List?) ?? const []),
        ms: (m['ms'] as num?)?.toInt() ?? 0,
        tokens: (m['tokens'] as num?)?.toInt() ?? 0,
      );

  /// Untuk riwayat A/B. Teks jawaban model (`output`) sengaja tidak disimpan: hanya hasil lulus/tidak.
  Map<String, dynamic> toJson() => {'name': name, 'passed': passed, 'missing': missing, 'ms': ms, 'tokens': tokens};
}

/// Skor per kategori ("Kategori: deskripsi") -> (lulus, total), urutan kemunculan pertama.
Map<String, (int, int)> qualityByCategory(List<QualityRow> rows) {
  final out = <String, (int, int)>{};
  for (final r in rows) {
    final i = r.name.indexOf(':');
    final k = (i > 0 ? r.name.substring(0, i) : r.name).trim();
    final key = k.isEmpty ? 'Lainnya' : k;
    final cur = out[key] ?? (0, 0);
    out[key] = (cur.$1 + (r.passed ? 1 : 0), cur.$2 + 1);
  }
  return out;
}
