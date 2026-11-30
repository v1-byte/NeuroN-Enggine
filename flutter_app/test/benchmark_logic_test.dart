import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:neuron_engine/benchmark_logic.dart';

BenchRecord _rec({String ts = 't1', String model = 'a.gguf', int pp = 512, int tg = 128, double tgTps = 10, double ppTps = 100}) =>
    BenchRecord(ts: ts, model: model, pp: pp, tg: tg, reps: 3, ppTps: ppTps, tgTps: tgTps);

void main() {
  test('sampel menghitung token per detik dan aman bila waktu 0', () {
    const s = BenchSampleD(ppMs: 2000, tgMs: 4000, ppTokens: 512, tgTokens: 128);
    expect(s.ppTps, closeTo(256, 1e-9));
    expect(s.tgTps, closeTo(32, 1e-9));
    expect(const BenchSampleD(ppMs: 0, tgMs: 0, ppTokens: 5, tgTokens: 5).tgTps, 0);
  });

  test('statOf: median ganjil/genap, rata-rata, simpangan baku', () {
    expect(statOf([]).median, 0);
    expect(statOf([5]).stdev, 0);
    expect(statOf([3, 1, 2]).median, 2);
    expect(statOf([4, 1, 2, 3]).median, 2.5);
    final s = statOf([2, 4, 4, 4, 5, 5, 7, 9]);
    expect(s.mean, 5);
    expect(s.stdev, closeTo(2, 1e-6));
    expect(s.min, 2);
    expect(s.max, 9);
  });

  test('summarize memakai median sehingga satu putaran lambat tidak merusak hasil', () {
    const fast = BenchSampleD(ppMs: 1000, tgMs: 1000, ppTokens: 100, tgTokens: 20);
    const slow = BenchSampleD(ppMs: 5000, tgMs: 5000, ppTokens: 100, tgTokens: 20);
    final r = summarize(samples: [fast, fast, slow], ts: 't', model: 'm', pp: 100, tg: 20);
    expect(r.tgTps, closeTo(20, 1e-9));
    expect(r.ppTps, closeTo(100, 1e-9));
    expect(r.reps, 3);
  });

  test('penilaian kecepatan memakai ambang tok/s', () {
    expect(speedRating(25), 'Sangat lancar');
    expect(speedRating(10), 'Lancar');
    expect(speedRating(5), startsWith('Cukup'));
    expect(speedRating(2), 'Lambat');
    expect(speedRating(0.5), 'Sangat lambat');
    expect(speedRating(0), '-');
  });

  test('pickBestThreads: tercepat menang, tetapi thread lebih sedikit dipilih bila selisih ≤3%', () {
    expect(pickBestThreads({}), isNull);
    expect(pickBestThreads({4: 0}), isNull);
    expect(pickBestThreads({2: 5.0, 4: 9.0, 6: 12.0, 8: 11.0}), 6);
    expect(pickBestThreads({4: 12.0, 6: 12.3, 8: 12.2}), 4); // semua dalam 3% -> paling sedikit
    expect(pickBestThreads({4: 10.0, 8: 12.0}), 8);
  });

  test('backendLabel mengenali OpenCL, Vulkan, atau keduanya', () {
    expect(backendLabel('x | VULKAN=off | OPENCL=on', 99), 'OpenCL');
    expect(backendLabel('x | VULKAN=on | OPENCL=on', 99), 'GPU');
    expect(backendLabel('x | VULKAN=off | OPENCL=on', 0), 'CPU');
    expect(backendLabel('x | VULKAN=off | OPENCL=off', 99), 'CPU');
  });

  test('pickBestAccel: GPU harus unggul minimal 10% dari CPU, kalau tidak CPU', () {
    expect(pickBestAccel({}), isNull);
    expect(pickBestAccel({'cpu': 0}), isNull);
    expect(pickBestAccel({'cpu': 10.0}), 'cpu');
    expect(pickBestAccel({'cpu': 10.0, 'opencl': 10.5}), 'cpu'); // +5% saja
    expect(pickBestAccel({'cpu': 10.0, 'opencl': 12.0}), 'opencl');
    expect(pickBestAccel({'cpu': 10.0, 'vulkan': 8.0, 'opencl': 15.0}), 'opencl');
    expect(pickBestAccel({'cpu': 10.0, 'vulkan': 8.0}), 'cpu');
    expect(pickBestAccel({'opencl': 9.0}), 'opencl'); // CPU tidak terukur: tidak ada pembanding
  });

  test('AccelResult.fromMap membaca sampel, layer yang benar-benar dipakai, dan peringatan', () {
    final r = AccelResult.fromMap({'ppMs': 1000, 'tgMs': 2000, 'ppTokens': 128, 'tgTokens': 32, 'gpuLayersApplied': 0, 'warnings': ['GPU gagal']});
    expect(r.sample.tgTps, closeTo(16.0, 1e-9));
    expect(r.gpuLayersApplied, 0);
    expect(r.warnings, ['GPU gagal']);
    expect(AccelResult.fromMap(const {}).warnings, isEmpty);
  });

  test('estimateFirstTokenSeconds = prefill + 1 token', () {
    expect(estimateFirstTokenSeconds(ppTps: 100, tgTps: 10, tokens: 200), closeTo(2.1, 1e-9));
    expect(estimateFirstTokenSeconds(ppTps: 0, tgTps: 10, tokens: 200), 0);
  });

  test('riwayat dibatasi dan record sebelumnya dicari pada model + pengaturan sama', () {
    var h = <BenchRecord>[];
    for (var i = 0; i < 60; i++) {
      h = addRecord(h, _rec(ts: 't$i'));
    }
    expect(h.length, kBenchHistoryMax);
    expect(h.first.ts, 't59');
    final list = [_rec(ts: 'b', model: 'x', tg: 64), _rec(ts: 'a', model: 'a.gguf')];
    expect(previousComparable(list, _rec(ts: 'new', model: 'a.gguf'))?.ts, 'a');
    expect(previousComparable(list, _rec(ts: 'new', model: 'a.gguf', tg: 99)), isNull);
  });

  test('deltaPercent', () {
    expect(deltaPercent(12, 10), '+20%');
    expect(deltaPercent(8, 10), '-20%');
    expect(deltaPercent(10.01, 10), '±0%');
    expect(deltaPercent(5, 0), '');
  });

  test('JSON bolak-balik dan toleran terhadap field hilang', () {
    final r = _rec().withQuality(9, 12);
    final back = BenchRecord.fromJson(r.toJson());
    expect(back.model, 'a.gguf');
    expect(back.qualityPass, 9);
    expect(back.hasQuality, isTrue);
    final old = BenchRecord.fromJson({'ts': 'x'});
    expect(old.hasQuality, isFalse);
    expect(old.reps, 1);
  });

  test('Markdown memuat metrik; CSV meng-escape koma dan tanda kutip', () {
    const r = BenchRecord(ts: 't', model: 'm,"x".gguf', device: 'Pixel', pp: 512, tg: 128, reps: 3, ppTps: 150.26, ppSd: 2, tgTps: 12.5, tgSd: 0.5, threads: 6);
    final md = toMarkdown(r.withQuality(8, 12));
    expect(md, contains('150.3'));
    expect(md, contains('8/12'));
    expect(md, contains('Pixel'));
    final csv = toCsv([r]).split('\n');
    expect(csv.length, 2);
    expect(csv[1], contains('"m,""x"".gguf"'));
  });

  test('backendLabel hanya Vulkan bila aktif di build dan GPU layer > 0', () {
    expect(backendLabel('x | VULKAN=on', 10), 'Vulkan');
    expect(backendLabel('x | VULKAN=on', 0), 'CPU');
    expect(backendLabel('x | VULKAN=off', 10), 'CPU');
  });

  test('skor kualitas per kategori', () {
    final m = qualityByCategory(const [
      QualityRow(name: 'Matematika: a', passed: true),
      QualityRow(name: 'Matematika: b', passed: false),
      QualityRow(name: 'Kode: c', passed: true),
    ]);
    expect(m['Matematika'], (1, 2));
    expect(m['Kode'], (1, 1));
    expect(m.keys.toList(), ['Matematika', 'Kode']);
  });

  test('fitLabel dan formatBytes', () {
    expect(fitLabel('COMFORTABLE'), contains('nyaman'));
    expect(fitLabel('???'), 'Tidak diketahui');
    expect(formatBytes(1536 * 1024 * 1024), '1.5 GB');
    expect(formatBytes(300 * 1024 * 1024), '300 MB');
  });

  test('RAM puncak: summarize mengambil maksimum, JSON/CSV/Markdown memuatnya, riwayat lama tetap terbaca', () {
    const a = BenchSampleD(ppMs: 1000, tgMs: 1000, ppTokens: 100, tgTokens: 20, peakRssBytes: 1000 * 1024 * 1024);
    const b = BenchSampleD(ppMs: 1000, tgMs: 1000, ppTokens: 100, tgTokens: 20, peakRssBytes: 1500 * 1024 * 1024);
    final r = summarize(samples: [a, b], ts: 't', model: 'm', pp: 100, tg: 20);
    expect(r.peakRamBytes, 1500 * 1024 * 1024);
    expect(BenchRecord.fromJson(r.toJson()).peakRamBytes, r.peakRamBytes);
    expect(BenchRecord.fromJson({'ts': 'x'}).peakRamBytes, 0);
    expect(toMarkdown(r), contains('RAM puncak'));
    expect(toCsv([r]).split('\n')[1], endsWith(',1500'));
    final j = jsonDecode(toShareJson(r)) as Map<String, dynamic>;
    expect(j['schema'], 'neuron-bench/1');
    expect(j['peakRamBytes'], 1500 * 1024 * 1024);
    expect(j.containsKey('quality'), isFalse);
  });

  group('A/B', () {
    BenchRecord rec(String model, {double tg = 10, double tgSd = 0, double pp = 100, double ppSd = 0, int bytes = 500 * 1024 * 1024}) =>
        BenchRecord(ts: 't', model: model, pp: 512, tg: 128, reps: 3, ppTps: pp, ppSd: ppSd, tgTps: tg, tgSd: tgSd, modelBytes: bytes);

    test('compareHigherBetter: seri di dalam margin atau derau, pemenang di luarnya, unknown bila tak terukur', () {
      expect(compareHigherBetter(10, 10.3), AbWinner.tie); // 3% < 5%
      expect(compareHigherBetter(10, 20), AbWinner.b);
      expect(compareHigherBetter(20, 10), AbWinner.a);
      expect(compareHigherBetter(10, 14, aSd: 3, bSd: 2), AbWinner.tie); // selisih 4 <= 3+2
      expect(compareHigherBetter(10, 14, aSd: 1, bSd: 1), AbWinner.b);
      expect(compareHigherBetter(0, 10), AbWinner.unknown);
    });

    test('compareLowerBetter dan compareQuality', () {
      expect(compareLowerBetter(1000, 2000), AbWinner.a);
      expect(compareLowerBetter(2000, 1000), AbWinner.b);
      expect(compareLowerBetter(1000, 1030), AbWinner.tie);
      expect(compareLowerBetter(0, 1000), AbWinner.unknown);
      expect(compareQuality(9, 8), AbWinner.tie); // selisih satu kasus = derau
      expect(compareQuality(10, 7), AbWinner.a);
      expect(compareQuality(4, 9), AbWinner.b);
    });

    test('compareAb: baris, pemenang, label RAM mengikuti validitas puncak, kualitas hanya bila ada', () {
      final a = AbSide(record: rec('a.gguf', tg: 30, bytes: 400 * 1024 * 1024), loadMs: 2000, ramBytes: 900 * 1024 * 1024, ramIsPeak: true);
      final b = AbSide(record: rec('b.gguf', tg: 12, bytes: 1500 * 1024 * 1024), loadMs: 6000, ramBytes: 2200 * 1024 * 1024, ramIsPeak: true);
      final rows = compareAb(a, b);
      expect(rows.first.label, startsWith('Generate'));
      expect(rows.first.winner, AbWinner.a);
      expect(rows.first.note, '2.50×');
      expect(rows.firstWhere((r) => r.label == 'Waktu muat').winner, AbWinner.a);
      expect(rows.firstWhere((r) => r.label == 'RAM puncak').winner, AbWinner.a);
      expect(rows.any((r) => r.label.startsWith('Kualitas')), isFalse);

      final approx = compareAb(AbSide(record: rec('a'), ramBytes: 1), AbSide(record: rec('b'), ramBytes: 2, ramIsPeak: true));
      expect(approx.any((r) => r.label.contains('perkiraan')), isTrue);

      QualityRow q(bool ok) => QualityRow(name: 'K: x', passed: ok);
      final qa = AbSide(record: rec('a'), quality: [for (var i = 0; i < 12; i++) q(true)]);
      final qb = AbSide(record: rec('b'), quality: [for (var i = 0; i < 12; i++) q(i < 6)]);
      final qr = compareAb(qa, qb).firstWhere((r) => r.label.startsWith('Kualitas'));
      expect(qr.aText, '12/12');
      expect(qr.bText, '6/12');
      expect(qr.winner, AbWinner.a);
      expect(compareAb(qa, AbSide(record: rec('b'))).firstWhere((r) => r.label.startsWith('Kualitas')).winner, AbWinner.unknown);
    });

    test('abSummary tidak menobatkan satu pemenang keseluruhan dan jujur bila seri; abToMarkdown memuat tabel', () {
      final fast = AbSide(record: rec('cepat.gguf', tg: 30), loadMs: 1000, ramBytes: 1000 * 1024 * 1024, ramIsPeak: true);
      final slow = AbSide(record: rec('lambat.gguf', tg: 10), loadMs: 1000, ramBytes: 3000 * 1024 * 1024, ramIsPeak: true);
      final text = abSummary(fast, slow);
      expect(text, contains('A lebih cepat'));
      expect(text, contains('RAM lebih sedikit'));
      expect(text.toLowerCase(), isNot(contains('terbaik')));
      expect(abSummary(fast, fast), contains('setara'));
      final md = abToMarkdown(fast, slow, device: 'Pixel');
      expect(md, contains('| Metrik | A | B | Unggul |'));
      expect(md, contains('Pixel'));
      expect(md, contains('cepat.gguf'));
    });
  });

  group('Riwayat dan ekspor A/B', () {
    AbSide side(String model, double tg, {bool quality = false}) => AbSide(
          record: BenchRecord(ts: 't', model: model, device: 'Pixel', pp: 512, tg: 128, reps: 3, ppTps: 100, tgTps: tg, tgSd: 0.5, modelBytes: 400 * 1024 * 1024, backend: 'CPU', threads: 6, nCtx: 4096),
          loadMs: 1500,
          ramBytes: 900 * 1024 * 1024,
          ramIsPeak: true,
          quality: quality ? const [QualityRow(name: 'Matematika: a', passed: true, output: 'rahasia 123', missing: [], ms: 10, tokens: 5), QualityRow(name: 'Kode: b', passed: false, missing: ['def'])] : const [],
          gpuLayersApplied: 0,
        );

    test('AbRun bolak-balik lewat JSON; teks jawaban model tidak ikut disimpan; data kosong tidak melempar', () {
      final run = AbRun(ts: '2026-11-29T10:00:00', sides: [side('a.gguf', 30, quality: true), side('b.gguf', 12)]);
      final text = jsonEncode(run.toJson());
      expect(text, isNot(contains('rahasia 123')));
      final back = AbRun.fromJson(jsonDecode(text) as Map<String, dynamic>);
      expect(back.ts, run.ts);
      expect(back.a.name, 'a.gguf');
      expect(back.a.record.tgTps, 30);
      expect(back.a.loadMs, 1500);
      expect(back.a.ramIsPeak, isTrue);
      expect(back.a.qualityPass, 1);
      expect(back.a.qualityTotal, 2);
      expect(back.a.quality.last.missing, ['def']);
      expect(back.b.hasQuality, isFalse);
      expect(AbRun.fromJson(const {}).a.name, '');
    });

    test('addAbRun: terbaru di depan dan dibatasi', () {
      var list = <AbRun>[];
      for (var i = 0; i < kAbHistoryMax + 5; i++) {
        list = addAbRun(list, AbRun(ts: 't$i', sides: [side('a', 1), side('b', 2)]));
      }
      expect(list.length, kAbHistoryMax);
      expect(list.first.ts, 't${kAbHistoryMax + 4}');
    });

    test('abToShareJson memuat skema, angka, pemenang; tanpa teks jawaban', () {
      final j = jsonDecode(abToShareJson(side('a.gguf', 30, quality: true), side('b.gguf', 12))) as Map<String, dynamic>;
      expect(j['schema'], 'neuron-bench-ab/1');
      expect(j['device'], 'Pixel');
      expect((j['a'] as Map)['model'], 'a.gguf');
      expect((j['a'] as Map)['tgTps'], 30);
      expect((j['a'] as Map)['quality'], {'pass': 1, 'total': 2});
      expect((j['b'] as Map).containsKey('quality'), isFalse);
      expect((j['winners'] as Map)['Generate (tok/s)'], 'a');
      expect(jsonEncode(j), isNot(contains('rahasia')));
    });

    test('simpan/muat riwayat; data rusak atau entri tanpa nama model diabaikan', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await loadAbHistory(), isEmpty);
      await saveAbHistory([AbRun(ts: 't', sides: [side('a.gguf', 30), side('b.gguf', 12)])]);
      final back = await loadAbHistory();
      expect(back.single.b.name, 'b.gguf');
      await clearAbHistory();
      expect(await loadAbHistory(), isEmpty);

      SharedPreferences.setMockInitialValues({'bench_ab_history_v1': '{rusak'});
      expect(await loadAbHistory(), isEmpty);
      SharedPreferences.setMockInitialValues({'bench_ab_history_v1': '[{"ts":"x"}]'});
      expect(await loadAbHistory(), isEmpty); // tanpa nama model
    });
  });

  group('A/B banyak model dan urutan seimbang', () {
    BenchRecord rec(String model, {double tg = 10, double tgSd = 0, int bytes = 500 * 1024 * 1024}) =>
        BenchRecord(ts: 't', model: model, pp: 512, tg: 128, reps: 3, ppTps: 100, tgTps: tg, tgSd: tgSd, modelBytes: bytes);

    AbSide mk(String model, double tg, {int loadMs = 2000, int ramMb = 900, int? pass, bool peak = true}) => AbSide(
          record: rec(model, tg: tg),
          loadMs: loadMs,
          ramBytes: ramMb * 1024 * 1024,
          ramIsPeak: peak,
          quality: pass == null ? const [] : [for (var i = 0; i < 12; i++) QualityRow(name: 'K: $i', passed: i < pass)],
        );

    // Satu kunjungan: sisi dengan generate [tok] tok/s dan satu putaran mentah yang sesuai.
    AbSide visit(String model, int tok, {int loadMs = 1000, int ramMb = 900, bool peak = true}) =>
        AbSide(record: rec(model, tg: tok.toDouble()), loadMs: loadMs, ramBytes: ramMb * 1024 * 1024, ramIsPeak: peak);
    List<BenchSampleD> smp(int tok) => [BenchSampleD(ppMs: 1000, tgMs: 1000, ppTokens: 100, tgTokens: tok)];

    test('abSchedule: berurutan, maju-mundur (ABBA), dan posisi rata-rata sama untuk semua model', () {
      expect(abSchedule(2, AbOrder.sequential), [0, 1]);
      expect(abSchedule(2, AbOrder.balanced), [0, 1, 1, 0]);
      expect(abSchedule(3, AbOrder.balanced), [0, 1, 2, 2, 1, 0]);
      expect(abSchedule(0, AbOrder.balanced), isEmpty);
      expect(abScheduleLabel(abSchedule(2, AbOrder.balanced)), 'ABBA');
      expect(abScheduleLabel(abSchedule(3, AbOrder.balanced)), 'ABCCBA');
      expect(abOrderLabel(AbOrder.balanced, 2), 'Seimbang ABBA');
      expect(abOrderLabel(AbOrder.sequential, 3), 'Berurutan ABC');
      for (var n = 2; n <= kAbMaxModels; n++) {
        final sched = abSchedule(n, AbOrder.balanced);
        final sums = [
          for (var m = 0; m < n; m++) [for (var k = 0; k < sched.length; k++) if (sched[k] == m) k].reduce((a, b) => a + b),
        ];
        expect(sums.toSet().length, 1, reason: 'n=$n: jumlah posisi tiap model harus sama');
        expect(sched.where((m) => m == 0).length, 2);
      }
    });

    test('bias panas linear: urutan berurutan memberi pemenang palsu, urutan seimbang menjadikannya seri', () {
      // Dua model identik; HP melambat 2 tok/s tiap kunjungan: posisi 0..3 -> 20, 18, 16, 14.
      final seqA = mergeAbVisits([visit('a', 20)], [smp(20)]);
      final seqB = mergeAbVisits([visit('b', 18)], [smp(18)]);
      expect(compareAbMulti([seqA, seqB]).first.lead, AbLead.leader, reason: 'tanpa penyeimbangan, A tampak lebih cepat hanya karena diuji lebih dulu');

      final balA = mergeAbVisits([visit('a', 20), visit('a', 14)], [smp(20), smp(14)]); // posisi 0 dan 3
      final balB = mergeAbVisits([visit('b', 18), visit('b', 16)], [smp(18), smp(16)]); // posisi 1 dan 2
      expect(balA.record.tgTps, closeTo(17, 1e-9));
      expect(balB.record.tgTps, closeTo(17, 1e-9));
      expect(compareAbMulti([balA, balB]).first.lead, AbLead.tie);
    });

    test('mergeAbVisits: median dan sd dari putaran gabungan, muat = median, RAM = maksimum, kualitas dari kunjungan yang menjalankannya', () {
      final q = [for (var i = 0; i < 12; i++) QualityRow(name: 'K: $i', passed: i < 9)];
      final first = AbSide(record: rec('a', tg: 20), loadMs: 1000, ramBytes: 800 * 1024 * 1024, ramIsPeak: true, quality: q);
      final second = AbSide(record: rec('a', tg: 14), loadMs: 3000, ramBytes: 950 * 1024 * 1024, ramIsPeak: false);
      final m = mergeAbVisits([first, second], [smp(20), smp(14)]);
      expect(m.record.reps, 2);
      expect(m.record.tgTps, closeTo(17, 1e-9));
      expect(m.record.tgSd, closeTo(3, 1e-9)); // sd populasi dari [14, 20]: sebaran akibat panas masuk ke derau
      expect(m.loadMs, 2000);
      expect(m.ramBytes, 950 * 1024 * 1024);
      expect(m.ramIsPeak, isFalse); // satu kunjungan tanpa puncak valid -> seluruhnya "perkiraan"
      expect(m.qualityPass, 9);
      expect(m.visits.map((v) => v.tgTps).toList(), [20, 14]);
      expect(abDriftPercent(m), closeTo(-30, 1e-9));
      expect(abDriftPercent(mergeAbVisits([first], [smp(20)])), isNull);
    });

    test('abDriftSummary: melambat, ringan, lebih cepat, dan null tanpa kunjungan ganda', () {
      AbSide drift(double a, double b) => AbSide(record: rec('x', tg: 10), visits: [AbVisit(ppTps: 100, tgTps: a), AbVisit(ppTps: 100, tgTps: b)]);
      expect(abDriftSummary([mk('a', 10), mk('b', 10)]), isNull);
      final slow = abDriftSummary([drift(20, 14), drift(18, 14)])!;
      expect(slow, contains('melambat'));
      expect(slow, contains('26%')); // rata-rata dari -30% dan -22%
      expect(abDriftSummary([drift(20, 19.5), drift(18, 17.5)])!, contains('ringan'));
      expect(abDriftSummary([drift(10, 12), drift(10, 12)])!, contains('lebih cepat'));
    });

    test('compareAbMulti tiga model: pemimpin termasuk yang seri dengan terbaik; semua seri tidak ditandai; satu terukur = unknown', () {
      final sides = [mk('a', 30, pass: 12), mk('b', 29, pass: 11), mk('c', 10, ramMb: 2200, pass: 4)];
      final rows = compareAbMulti(sides);
      final g = rows.firstWhere((r) => r.label.startsWith('Generate'));
      expect(g.lead, AbLead.leader);
      expect(g.leaders, {0, 1}); // 30 vs 29 masih dalam derau
      expect(g.note, '3.00×');
      expect(g.texts, ['30.0', '29.0', '10.0']);
      expect(rows.firstWhere((r) => r.label == 'RAM puncak').leaders, {0, 1});
      expect(rows.firstWhere((r) => r.label.startsWith('Kualitas')).leaders, {0, 1}); // 12 vs 11: selisih satu kasus = seri

      final allTie = compareAbMulti([mk('a', 10), mk('b', 10.2), mk('c', 9.9)]).first;
      expect(allTie.lead, AbLead.tie);
      expect(allTie.leaders, isEmpty);

      expect(compareAbMulti([mk('a', 0), mk('b', 10)]).first.lead, AbLead.unknown);
      expect(compareAbMulti([mk('a', 10, peak: false), mk('b', 10)]).any((r) => r.label == 'RAM proses (perkiraan)'), isTrue);
    });

    test('compareAbMulti untuk dua model sejalan dengan compareAb', () {
      for (final tgB in [12.0, 30.0, 30.5, 55.0]) {
        final a = mk('a', 30);
        final b = mk('b', tgB);
        final old = compareAb(a, b).first.winner;
        final now = compareAbMulti([a, b]).first;
        switch (old) {
          case AbWinner.a:
            expect(now.leaders, {0});
          case AbWinner.b:
            expect(now.leaders, {1});
          case AbWinner.tie:
            expect(now.lead, AbLead.tie);
          case AbWinner.unknown:
            expect(now.lead, AbLead.unknown);
        }
      }
    });

    test('baris laju antar kunjungan hanya muncul bila ada kunjungan ganda', () {
      expect(compareAbMulti([mk('a', 10), mk('b', 10)]).any((r) => r.lead == AbLead.info), isFalse);
      final a = AbSide(record: rec('a', tg: 17), visits: const [AbVisit(ppTps: 100, tgTps: 20), AbVisit(ppTps: 100, tgTps: 14)]);
      final b = AbSide(record: rec('b', tg: 17), visits: const [AbVisit(ppTps: 100, tgTps: 18), AbVisit(ppTps: 100, tgTps: 16)]);
      final row = compareAbMulti([a, b]).firstWhere((r) => r.lead == AbLead.info);
      expect(row.texts, ['-30%', '-11%']);
    });

    test('abMultiSummary: tidak menobatkan satu pemenang keseluruhan dan menyebut yang setara', () {
      final text = abMultiSummary([mk('a', 30), mk('b', 29), mk('c', 10, ramMb: 2200)]);
      expect(text, contains('A dan B setara sebagai yang tercepat menjawab'));
      expect(text, contains('C 10.0'));
      expect(text, contains('A dan B memakai RAM paling sedikit'));
      expect(text.toLowerCase(), isNot(contains('terbaik')));
      expect(abMultiSummary([mk('a', 30), mk('b', 10)]), contains('A paling cepat menjawab'));
      expect(abMultiSummary([mk('a', 10), mk('b', 10)]), contains('setara'));
    });

    test('abMultiToMarkdown: kolom dinamis, urutan, dan catatan panas', () {
      final sides = [mk('a.gguf', 30), mk('b.gguf', 29), mk('c.gguf', 10)];
      final md = abMultiToMarkdown(sides, device: 'Pixel', order: AbOrder.balanced);
      expect(md, contains('- C: c.gguf'));
      expect(md, contains('| Metrik | A | B | C | Unggul |'));
      expect(md, contains('|---|---|---|---|---|'));
      expect(md, contains('| Generate (tok/s) | 30.0 | 29.0 | 10.0 | A+B 3.00× |'));
      expect(md, contains('Seimbang ABCCBA'));
      expect(md, contains('Pixel'));
      final two = abMultiToMarkdown([mk('a.gguf', 30), mk('b.gguf', 12)]);
      expect(two, contains('| Metrik | A | B | Unggul |'));
      expect(two, contains('Berurutan AB'));
      final withDrift = abMultiToMarkdown([
        AbSide(record: rec('a', tg: 17), visits: const [AbVisit(ppTps: 100, tgTps: 20), AbVisit(ppTps: 100, tgTps: 14)]),
        AbSide(record: rec('b', tg: 17), visits: const [AbVisit(ppTps: 100, tgTps: 18), AbVisit(ppTps: 100, tgTps: 16)]),
      ], order: AbOrder.balanced);
      expect(withDrift, contains('melambat'));
    });

    test('abMultiToShareJson: skema /2, urutan, model, pemenang; tanpa teks jawaban', () {
      final q = [const QualityRow(name: 'K: a', passed: true, output: 'rahasia 123')];
      final sides = [
        AbSide(record: rec('a.gguf', tg: 30), quality: q, loadMs: 1000, visits: const [AbVisit(ppTps: 100, tgTps: 31), AbVisit(ppTps: 100, tgTps: 29)]),
        mk('b.gguf', 29),
        mk('c.gguf', 10),
      ];
      final j = jsonDecode(abMultiToShareJson(sides, order: AbOrder.balanced)) as Map<String, dynamic>;
      expect(j['schema'], 'neuron-bench-ab/2');
      expect(j['order'], {'mode': 'balanced', 'schedule': 'ABCCBA'});
      final models = j['models'] as List;
      expect(models.length, 3);
      expect((models[0] as Map)['letter'], 'A');
      expect((models[0] as Map)['quality'], {'pass': 1, 'total': 1});
      expect(((models[0] as Map)['visits'] as List).length, 2);
      expect((j['winners'] as Map)['Generate (tok/s)'], 'a,b');
      expect(jsonEncode(j), isNot(contains('rahasia')));
    });

    test('AbRun: tiga sisi + urutan bolak-balik lewat JSON; entri lama (a/b) terbaca sebagai dua model berurutan', () {
      final run = AbRun(ts: 't', order: AbOrder.balanced, sides: [mk('a', 30), mk('b', 20), mk('c', 10)]);
      final back = AbRun.fromJson(jsonDecode(jsonEncode(run.toJson())) as Map<String, dynamic>);
      expect(back.sides.map((s) => s.name).toList(), ['a', 'b', 'c']);
      expect(back.order, AbOrder.balanced);

      final legacy = AbRun.fromJson({'ts': 'lama', 'a': mk('a', 30).toJson(), 'b': mk('b', 12).toJson()});
      expect(legacy.sides.length, 2);
      expect(legacy.order, AbOrder.sequential);
      expect(legacy.b.name, 'b');
      expect(AbRun.fromJson(const {}).sides.length, 2);
    });

    test('riwayat: tiga model tersimpan dan terbaca; entri bersisi kosong disaring', () async {
      SharedPreferences.setMockInitialValues({});
      await saveAbHistory([AbRun(ts: 't', order: AbOrder.balanced, sides: [mk('a', 30), mk('b', 20), mk('c', 10)])]);
      final back = await loadAbHistory();
      expect(back.single.sides.length, 3);
      expect(back.single.order, AbOrder.balanced);
      SharedPreferences.setMockInitialValues({'bench_ab_history_v1': '[{"ts":"x","sides":[{"record":{"model":"a"}}]}]'});
      expect(await loadAbHistory(), isEmpty); // sisi kedua kosong setelah dilengkapi
    });
  });
}
