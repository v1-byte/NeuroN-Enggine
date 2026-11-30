import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bridge.dart';
import 'theme.dart';

/// Preset gaya jawaban per model. Disimpan sebagai penimpas parameter per model (Bridge.modelParamsSave).
enum AccuracyPreset { akurat, seimbang, kreatif }

String accuracyLabel(AccuracyPreset p) => switch (p) {
      AccuracyPreset.akurat => 'Akurat',
      AccuracyPreset.seimbang => 'Bawaan',
      AccuracyPreset.kreatif => 'Kreatif',
    };

String accuracyHint(AccuracyPreset p) => switch (p) {
      AccuracyPreset.akurat => 'Jawaban lebih konsisten dan faktual. Cocok untuk fakta, hitungan, dan kode.',
      AccuracyPreset.seimbang => 'Hapus penimpas; ikut pengaturan proyek.',
      AccuracyPreset.kreatif => 'Jawaban lebih bervariasi. Cocok untuk ide dan tulisan bebas, tetapi lebih mudah meleset.',
    };

/// Nilai penimpas tiap preset. Kosong = tanpa penimpas.
Map<String, num> accuracyValues(AccuracyPreset p) => switch (p) {
      AccuracyPreset.akurat => {
          'temperature': 0.3,
          'topP': 0.9,
          'topK': 30,
          'minP': 0.05,
          'repeatPenalty': 1.05,
          'maxTokens': 1024,
        },
      AccuracyPreset.seimbang => <String, num>{},
      AccuracyPreset.kreatif => {
          'temperature': 1.0,
          'topP': 0.95,
          'topK': 60,
          'minP': 0.03,
          'repeatPenalty': 1.1,
          'maxTokens': 1024,
        },
    };

/// Preset yang cocok dengan [overrides], atau null bila nilainya diatur sendiri (kustom).
AccuracyPreset? detectAccuracy(Map<String, dynamic> overrides) {
  for (final p in AccuracyPreset.values) {
    final want = accuracyValues(p);
    if (want.length != overrides.length) continue;
    var same = true;
    want.forEach((k, v) {
      final got = overrides[k];
      if (got is! num || (got - v).abs() > 0.0001) same = false;
    });
    if (same) return p;
  }
  return null;
}

/// Tombol kecil di Chat: menampilkan dan mengganti preset untuk model [path].
class AccuracyButton extends StatefulWidget {
  const AccuracyButton({super.key, required this.path, this.locked = false, required this.onLog});

  final String path;
  final bool locked;
  final void Function(String level, String message) onLog;

  @override
  State<AccuracyButton> createState() => _AccuracyButtonState();
}

class _AccuracyButtonState extends State<AccuracyButton> {
  AccuracyPreset? _preset = AccuracyPreset.seimbang;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AccuracyButton old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _load();
  }

  Future<void> _load() async {
    try {
      final r = await Bridge.modelParamsGet(widget.path);
      final o = r['overrides'];
      final map = o is Map ? Map<String, dynamic>.from(o) : <String, dynamic>{};
      if (mounted) {
        setState(() {
          _preset = detectAccuracy(map);
          _loaded = true;
        });
      }
    } catch (e) {
      widget.onLog('WARN', 'Parameter model tidak terbaca: $e');
    }
  }

  Future<void> _apply(AccuracyPreset p) async {
    try {
      await Bridge.modelParamsSave(widget.path, jsonEncode(accuracyValues(p)));
      if (!mounted) return;
      setState(() => _preset = p);
      widget.onLog('INFO', 'Gaya jawaban: ${accuracyLabel(p)}');
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
            content: Text('Gaya jawaban: ${accuracyLabel(p)}. Berlaku di pesan berikutnya.'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2)));
    } catch (e) {
      final msg = e is PlatformException ? (e.message ?? e.code) : '$e';
      widget.onLog('ERROR', 'Gagal menyimpan gaya jawaban: $msg');
    }
  }

  Future<void> _open() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Gaya jawaban', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Berlaku untuk model yang sedang dipakai.', style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 12),
            for (final p in AccuracyPreset.values)
              InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: () {
                  Navigator.pop(ctx);
                  _apply(p);
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p == _preset ? const Color(0x223D8BFF) : panel2,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: p == _preset ? blue : line),
                  ),
                  child: Row(children: [
                    Icon(p == _preset ? Icons.radio_button_checked : Icons.radio_button_off,
                        size: 20, color: p == _preset ? blue : muted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(accuracyLabel(p), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(accuracyHint(p), style: const TextStyle(color: muted, fontSize: 11)),
                      ]),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return Tooltip(
      message: 'Gaya jawaban',
      child: OutlinedButton.icon(
        onPressed: widget.locked ? null : _open,
        icon: const Icon(Icons.verified_outlined, size: 16),
        label: Text(_preset == null ? 'Kustom' : accuracyLabel(_preset!), style: const TextStyle(fontSize: 10)),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          minimumSize: const Size(0, 34),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
    );
  }
}
