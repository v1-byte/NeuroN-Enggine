import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'persona_logic.dart';
import 'theme.dart';

/// Tombol kecil di header Chat (hanya emoji persona aktif) yang membuka daftar persona:
/// pilih, buat, edit, duplikat, hapus, salin/impor JSON. Penyimpanan dan state aktif dipegang pemanggil.
class PersonaButton extends StatelessWidget {
  const PersonaButton({
    super.key,
    required this.active,
    required this.custom,
    required this.onSelect,
    required this.onSave,
    required this.onDelete,
    this.locked = false,
  });

  final Persona active;
  final List<Persona> custom;
  final bool locked;
  final void Function(Persona p) onSelect;

  /// Simpan persona buatan/diedit; boleh melempar [FormatException] (misalnya batas jumlah) dan pesan ditampilkan.
  final void Function(Persona p) onSave;
  final void Function(String id) onDelete;

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _trySave(BuildContext context, Persona p) {
    try {
      onSave(p);
    } on FormatException catch (e) {
      _toast(context, e.message);
    }
  }

  Future<void> _edit(BuildContext context, Persona? initial) async {
    final result = await showDialog<Persona>(
      context: context,
      builder: (_) => _PersonaEditorDialog(initial: initial),
    );
    if (result != null && context.mounted) _trySave(context, result);
  }

  Future<void> _import(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!context.mounted) return;
    try {
      final p = personaFromShareJson(data?.text ?? '');
      onSave(p);
      _toast(context, 'Persona "${p.name}" diimpor.');
    } on FormatException catch (e) {
      _toast(context, e.message);
    }
  }

  Future<void> _open(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final list = allPersonas(custom);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.82),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Persona', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text(
                  'Peran dan gaya jawaban untuk pesan berikutnya. Instruksi persona menggantikan system prompt proyek; aturan akurasi dan guardrail aplikasi tetap berlaku.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final p in list) _tile(ctx, context, p),
                  ]),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _edit(context, null);
                    },
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Persona baru'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _import(context);
                    },
                    icon: const Icon(Icons.content_paste_go_outlined, size: 18),
                    label: const Text('Impor dari clipboard'),
                  ),
                ]),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _tile(BuildContext sheet, BuildContext outer, Persona p) {
    final selected = p.id == active.id;
    final summary = p.prompt.trim().isEmpty ? 'Pakai system prompt proyek.' : p.prompt.trim().replaceAll('\n', ' ');
    return InkWell(
      borderRadius: BorderRadius.circular(13),
      onTap: () {
        Navigator.pop(sheet);
        onSelect(p);
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0x223D8BFF) : panel2,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: selected ? blue : line),
        ),
        child: Row(children: [
          Text(p.emoji, style: const TextStyle(fontSize: 22)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 11)),
              if (p.temperature != null)
                Text('Suhu ${p.temperature!.toStringAsFixed(1)}', style: const TextStyle(color: muted, fontSize: 10)),
            ]),
          ),
          PopupMenuButton<String>(
            tooltip: 'Aksi persona',
            icon: const Icon(Icons.more_vert, size: 18, color: muted),
            onSelected: (v) async {
              Navigator.pop(sheet);
              switch (v) {
                case 'edit':
                  await _edit(outer, p);
                case 'dup':
                  if (outer.mounted) _trySave(outer, duplicatePersona(p));
                case 'copy':
                  await Clipboard.setData(ClipboardData(text: personaToShareJson(p)));
                  if (outer.mounted) _toast(outer, 'JSON persona disalin.');
                case 'del':
                  onDelete(p.id);
              }
            },
            itemBuilder: (_) => [
              if (!p.builtin) const PopupMenuItem(value: 'edit', child: Text('Edit')),
              const PopupMenuItem(value: 'dup', child: Text('Duplikat')),
              const PopupMenuItem(value: 'copy', child: Text('Salin JSON')),
              if (!p.builtin) const PopupMenuItem(value: 'del', child: Text('Hapus')),
            ],
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Persona: ${active.name}',
      child: OutlinedButton(
        onPressed: locked ? null : () => _open(context),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 34),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        child: Text(active.emoji, style: const TextStyle(fontSize: 16)),
      ),
    );
  }
}

class _PersonaEditorDialog extends StatefulWidget {
  const _PersonaEditorDialog({this.initial});
  final Persona? initial;

  @override
  State<_PersonaEditorDialog> createState() => _PersonaEditorDialogState();
}

class _PersonaEditorDialogState extends State<_PersonaEditorDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.initial?.name ?? '');
  late final TextEditingController _emoji = TextEditingController(text: widget.initial?.emoji ?? '🙂');
  late final TextEditingController _prompt = TextEditingController(text: widget.initial?.prompt ?? '');
  late bool _useTemp = widget.initial?.temperature != null;
  late double _temp = widget.initial?.temperature ?? 0.7;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _emoji.dispose();
    _prompt.dispose();
    super.dispose();
  }

  void _save() {
    final p = Persona(
      id: widget.initial?.id ?? newPersonaId(),
      name: _name.text.trim(),
      emoji: _emoji.text.trim().isEmpty ? '🙂' : _emoji.text.trim(),
      prompt: _prompt.text,
      temperature: _useTemp ? double.parse(_temp.toStringAsFixed(1)) : null,
    );
    final err = validatePersona(p);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: panel,
      title: Text(widget.initial == null ? 'Persona baru' : 'Edit persona'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            SizedBox(
              width: 64,
              child: TextField(controller: _emoji, maxLength: 4, decoration: const InputDecoration(labelText: 'Emoji', counterText: '')),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _name,
                maxLength: kPersonaNameMax,
                decoration: const InputDecoration(labelText: 'Nama', counterText: ''),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: _prompt,
            minLines: 4,
            maxLines: 8,
            maxLength: kPersonaPromptMax,
            decoration: const InputDecoration(
              labelText: 'Instruksi (peran dan gaya)',
              hintText: 'Contoh: Kamu adalah koki yang menjelaskan resep singkat dan praktis.',
              alignLabelWithHint: true,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Atur suhu sendiri', style: TextStyle(fontSize: 13)),
            subtitle: const Text('Rendah = konsisten, tinggi = kreatif.', style: TextStyle(color: muted, fontSize: 11)),
            value: _useTemp,
            onChanged: (v) => setState(() => _useTemp = v),
          ),
          if (_useTemp)
            Row(children: [
              Expanded(
                child: Slider(value: _temp, min: 0, max: 1.5, divisions: 15, label: _temp.toStringAsFixed(1), onChanged: (v) => setState(() => _temp = v)),
              ),
              SizedBox(width: 32, child: Text(_temp.toStringAsFixed(1), style: const TextStyle(fontSize: 12))),
            ]),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_error!, style: const TextStyle(color: errorRed, fontSize: 12))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(onPressed: _save, child: const Text('Simpan')),
      ],
    );
  }
}
