import 'package:flutter/material.dart';

import 'syntax_highlight.dart';
import 'theme.dart';

/// Alur kerja di Edit AI: pilih file → edit → periksa → simpan.
const kEditorFlowSteps = ['Pilih', 'Edit', 'Periksa', 'Simpan'];

/// Langkah aktif (0..3). Fungsi murni agar mudah diuji.
/// - belum ada file → 0
/// - ada file tanpa perubahan → 1
/// - ada perubahan dan masih ada galat → 2
/// - ada perubahan dan tidak ada galat → 3
int editorFlowStep({required bool hasFile, required bool dirty, required int errors}) {
  if (!hasFile) return 0;
  if (!dirty) return 1;
  return errors > 0 ? 2 : 3;
}

/// Petunjuk satu kalimat untuk langkah aktif.
String editorFlowHint(int step, {int errors = 0, int warnings = 0}) => switch (step) {
      0 => 'Pilih file project yang ingin diedit.',
      1 => 'Ubah isi berkas di editor. Titik kuning di tab = belum disimpan.',
      2 => '$errors galat sebaiknya diperbaiki dulu sebelum disimpan.',
      _ => warnings > 0
          ? 'Tidak ada galat ($warnings peringatan). Tekan Simpan untuk menerapkan.'
          : 'Tidak ada galat. Tekan Simpan untuk menerapkan perubahan.',
    };

/// Potongan breadcrumb dari path project, mis. `chat/params.json` → [Project, chat, params.json].
List<String> breadcrumbParts(String? path) =>
    path == null || path.isEmpty ? const ['Project'] : ['Project', ...path.split('/')];

IconData fileIconFor(String path) {
  final name = path.split('/').last;
  if (name.endsWith('.jsonl')) return Icons.view_list_outlined;
  if (name.endsWith('.json')) return Icons.data_object_outlined;
  if (name == 'Modelfile') return Icons.settings_suggest_outlined;
  if (name.endsWith('.jinja')) return Icons.code_rounded;
  return Icons.description_outlined;
}

String languageLabel(SyntaxLanguage l) => switch (l) {
      SyntaxLanguage.json => 'JSON',
      SyntaxLanguage.modelfile => 'Modelfile',
      SyntaxLanguage.jinja => 'Jinja',
      SyntaxLanguage.none => 'Teks biasa',
    };

/// Strip alur 4 langkah + petunjuk dan satu tombol aksi yang relevan untuk langkah itu.
class EditorFlowBar extends StatelessWidget {
  const EditorFlowBar({
    super.key,
    required this.step,
    required this.errors,
    required this.warnings,
    required this.onPickFile,
    required this.onShowProblems,
    required this.onSave,
  });

  final int step;
  final int errors;
  final int warnings;
  final VoidCallback onPickFile;
  final VoidCallback onShowProblems;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final s = step.clamp(0, kEditorFlowSteps.length - 1);
    final accent = Theme.of(context).colorScheme.primary;
    final (label, icon, action) = switch (s) {
      0 => ('Pilih file', Icons.folder_copy_outlined, onPickFile),
      2 => ('Lihat masalah', Icons.error_outline, onShowProblems),
      3 => ('Simpan', Icons.save_outlined, onSave),
      _ => (null, null, null),
    };
    return Semantics(
      label: 'Alur Edit AI: langkah ${s + 1} dari ${kEditorFlowSteps.length}, ${kEditorFlowSteps[s]}',
      child: Container(
        color: ink,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            for (var i = 0; i < kEditorFlowSteps.length; i++) ...[
              _chip(i, s, accent),
              if (i < kEditorFlowSteps.length - 1)
                Expanded(child: Container(height: 1.5, margin: const EdgeInsets.symmetric(horizontal: 6), color: i < s ? green : line)),
            ],
          ]),
          const SizedBox(height: 7),
          Row(children: [
            Expanded(
              child: Text(editorFlowHint(s, errors: errors, warnings: warnings),
                  style: TextStyle(fontSize: 11, height: 1.35, color: s == 2 ? amber : muted)),
            ),
            if (action != null) ...[
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: action,
                icon: Icon(icon, size: 15),
                label: Text(label!, style: const TextStyle(fontSize: 11)),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ]),
        ]),
      ),
    );
  }

  Widget _chip(int i, int s, Color accent) {
    final done = i < s;
    final active = i == s;
    final color = done ? green : (active ? accent : muted);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 18,
        height: 18,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done ? green : (active ? accent : Colors.transparent),
          border: Border.all(color: color, width: 1.4),
        ),
        child: done
            ? const Icon(Icons.check, size: 12, color: Colors.black)
            : Text('${i + 1}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: active ? Colors.white : muted)),
      ),
      const SizedBox(width: 5),
      Text(kEditorFlowSteps[i], style: TextStyle(fontSize: 11, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: color)),
    ]);
  }
}
