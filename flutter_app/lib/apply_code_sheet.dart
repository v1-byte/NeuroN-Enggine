import 'dart:convert';

import 'package:flutter/material.dart';

import 'apply_code.dart';
import 'line_diff.dart';
import 'theme.dart';
import 'vscode_theme.dart';

/// Lembar pratinjau: pilih cara menerapkan, lihat diff, lalu Terapkan atau Batal.
/// Mengembalikan mode yang dipilih, atau null bila dibatalkan. Tidak mengubah berkas sendiri.
Future<ApplyMode?> showApplyCodeSheet(
  BuildContext context, {
  required String path,
  required String text,
  required int selStart,
  required int selEnd,
  required String code,
}) {
  return showModalBottomSheet<ApplyMode>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: vsSideBarBg,
    builder: (_) => ApplyCodeSheet(path: path, text: text, selStart: selStart, selEnd: selEnd, code: code),
  );
}

class ApplyCodeSheet extends StatefulWidget {
  const ApplyCodeSheet({
    super.key,
    required this.path,
    required this.text,
    required this.selStart,
    required this.selEnd,
    required this.code,
  });

  final String path;
  final String text;
  final int selStart;
  final int selEnd;
  final String code;

  @override
  State<ApplyCodeSheet> createState() => _ApplyCodeSheetState();
}

class _ApplyCodeSheetState extends State<ApplyCodeSheet> {
  static const _maxRows = 500;
  late ApplyMode _mode;
  late DiffResult _diff;
  late String _next;

  bool get _hasSel => hasSelection(widget.selStart, widget.selEnd);
  bool get _isJson => widget.path.toLowerCase().endsWith('.json');

  @override
  void initState() {
    super.initState();
    _mode = _hasSel ? ApplyMode.replaceSelection : ApplyMode.replaceFile;
    _recompute();
  }

  void _recompute() {
    _next = applyCode(_mode, widget.text, widget.selStart, widget.selEnd, widget.code);
    _diff = diffLines(widget.text, _next);
  }

  bool get _jsonBroken {
    if (!_isJson) return false;
    try {
      jsonDecode(_next);
      return false;
    } catch (_) {
      return true;
    }
  }

  Color? _bg(DiffKind k) => switch (k) {
        DiffKind.add => green.withOpacity(.16),
        DiffKind.del => errorRed.withOpacity(.16),
        _ => null,
      };

  String _prefix(DiffKind k) => switch (k) {
        DiffKind.add => '+ ',
        DiffKind.del => '- ',
        DiffKind.skip => '',
        DiffKind.same => '  ',
      };

  @override
  Widget build(BuildContext context) {
    final rows = _diff.view();
    final shown = rows.length > _maxRows ? rows.sublist(0, _maxRows) : rows;
    final modes = [
      ApplyMode.replaceFile,
      if (_hasSel) ApplyMode.replaceSelection,
      ApplyMode.insertAtCursor,
    ];
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * .88,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Terapkan ke ${widget.path.split('/').last}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final m in modes)
                ChoiceChip(
                  label: Text(applyModeLabel(m), style: const TextStyle(fontSize: 11.5)),
                  selected: _mode == m,
                  onSelected: (_) => setState(() {
                    _mode = m;
                    _recompute();
                  }),
                ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Text('+${_diff.added}', style: const TextStyle(color: green, fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(width: 10),
              Text('−${_diff.removed}', style: const TextStyle(color: errorRed, fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(width: 10),
              const Expanded(child: Text('Pratinjau perubahan. Berkas belum diubah.', style: TextStyle(color: vsIconIdle, fontSize: 11))),
            ]),
            if (_jsonBroken)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(border: Border.all(color: amber), borderRadius: BorderRadius.circular(8)),
                child: const Text('Hasilnya bukan JSON yang valid. Anda tetap bisa menerapkan, lalu memperbaikinya lewat panel Masalah.',
                    style: TextStyle(color: amber, fontSize: 11.5)),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                decoration: BoxDecoration(color: vsEditorBg, border: Border.all(color: vsBorder), borderRadius: BorderRadius.circular(8)),
                child: _diff.unchanged
                    ? const Center(child: Text('Tidak ada perubahan.', style: TextStyle(color: vsIconIdle, fontSize: 12)))
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: shown.length + (rows.length > _maxRows ? 1 : 0),
                        itemBuilder: (_, i) {
                          if (i >= shown.length) {
                            return Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text('… ${rows.length - _maxRows} baris lagi tidak ditampilkan …',
                                  style: const TextStyle(color: vsIconIdle, fontSize: 11)),
                            );
                          }
                          final r = shown[i];
                          return Container(
                            color: _bg(r.kind),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                            child: Text(
                              '${_prefix(r.kind)}${r.text}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                height: 1.4,
                                color: r.kind == DiffKind.skip ? vsIconIdle : const Color(0xFFD7DEFF),
                                fontStyle: r.kind == DiffKind.skip ? FontStyle.italic : FontStyle.normal,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Batal'))),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _diff.unchanged ? null : () => Navigator.pop(context, _mode),
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('Terapkan'),
                  style: FilledButton.styleFrom(backgroundColor: vsAccent),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
