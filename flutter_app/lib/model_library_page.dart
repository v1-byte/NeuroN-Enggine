import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bridge.dart';
import 'model_privacy_logic.dart';
import 'model_selector.dart';
import 'privacy_editor.dart';
import 'theme.dart';

String _err(Object e) => e is PlatformException ? (e.message ?? e.code) : '$e';

/// "Model Saya": semua model GGUF terpasang dalam satu layar.
/// Satu ketukan **Gunakan di Chat** memilih model; **Privasi** membuka pengaturan privasi model itu.
class ModelLibraryPage extends StatefulWidget {
  const ModelLibraryPage({
    super.key,
    required this.onUse,
    required this.onEdit,
    required this.onOpenHub,
    required this.onLog,
    this.embedded = false,
  });

  /// true = tampil sebagai tab di editor Edit AI: tanpa AppBar dan tanpa menutup route.
  final bool embedded;

  /// Pilih model untuk Chat (induk yang mengaktifkan lalu membuka Chat).
  final Future<bool> Function(String path) onUse;
  final void Function(String path) onEdit;
  final VoidCallback onOpenHub;
  final void Function(String level, String message) onLog;

  @override
  State<ModelLibraryPage> createState() => _ModelLibraryPageState();
}

class _ModelLibraryPageState extends State<ModelLibraryPage> {
  List<Map<String, dynamic>> _models = const [];
  final Map<String, PrivacyMode?> _modes = {};
  bool _loading = true;
  bool _busy = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await Bridge.localModels(hash: false);
      for (final m in list) {
        final p = '${m['path'] ?? ''}';
        _modes[p] = await loadPrivacyMode(p);
      }
      if (mounted) setState(() => _models = list);
    } catch (e) {
      widget.onLog('WARN', 'Daftar model gagal dimuat: ${_err(e)}');
    }
    if (mounted) setState(() => _loading = false);
  }

  /// Tutup halaman bila dibuka sebagai route sendiri; sebagai tab di editor tidak ada yang ditutup.
  void _leave() {
    if (!widget.embedded) Navigator.pop(context);
  }

  Future<void> _use(String path) async {
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await widget.onUse(path);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (ok) {
      _leave();
    } else {
      await _load();
    }
  }

  Future<void> _delete(Map<String, dynamic> m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus model?'),
        content: Text('${ModelSelector.modelName(m)} akan dihapus dari perangkat.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Bridge.deleteLocalModel('${m['path']}');
      widget.onLog('INFO', 'Model dihapus: ${m['name']}');
    } catch (e) {
      widget.onLog('ERROR', 'Gagal menghapus model: ${_err(e)}');
    }
    await _load();
  }

  void _deleteActiveHint() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Model aktif tidak bisa dihapus. Gunakan model lain di Chat dulu, lalu hapus.')),
    );
  }

  Future<void> _openPrivacy(Map<String, dynamic> m) async {
    await showModelPrivacySheet(context, m, widget.onLog);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final shown = _models.where((m) => q.isEmpty || ModelSelector.modelName(m).toLowerCase().contains(q)).toList();
    return Scaffold(
      backgroundColor: widget.embedded ? ink : null,
      appBar: widget.embedded
          ? null
          : AppBar(
              backgroundColor: ink,
              title: const Text('Model Saya', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              actions: [
                IconButton(tooltip: 'Muat ulang', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          _leave();
          widget.onOpenHub();
        },
        icon: const Icon(Icons.add),
        label: const Text('Tambah model'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _models.isEmpty
              ? _empty()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                  children: [
                    Text('${_models.length} model terpasang · Gunakan, Edit, atau Hapus',
                        style: const TextStyle(color: muted, fontSize: 12)),
                    const SizedBox(height: 10),
                    if (_models.length > 4)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TextField(
                          onChanged: (v) => setState(() => _query = v),
                          decoration: const InputDecoration(
                              hintText: 'Cari model…', prefixIcon: Icon(Icons.search, size: 18)),
                        ),
                      ),
                    for (final m in shown) _card(m),
                  ],
                ),
    );
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.memory_outlined, size: 44, color: muted),
            const SizedBox(height: 12),
            const Text('Belum ada model terpasang', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('Unduh dari Model Hub atau impor file GGUF dari perangkat.',
                textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () {
                _leave();
                widget.onOpenHub();
              },
              icon: const Icon(Icons.download, size: 16),
              label: const Text('Buka Model Hub'),
            ),
          ]),
        ),
      );

  Widget _card(Map<String, dynamic> m) {
    final path = '${m['path'] ?? ''}';
    final active = m['active'] == true;
    final quant = quantFromName('${m['name'] ?? ''}');
    final mode = _modes[path];
    final meta = [ModelSelector.sizeLabel(m['size']), if (quant.isNotEmpty) quant].join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: active ? const Color(0x223D8BFF) : panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: active ? blue : line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(11)),
            child: Icon(Icons.memory_outlined, color: active ? blue : muted, size: 20),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ModelSelector.modelName(m),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(meta, style: const TextStyle(color: muted, fontSize: 11)),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          if (active) _chip('Aktif di Chat', green, Icons.check_circle),
          _chip(mode == null ? 'Privasi: bawaan' : 'Privasi: ${privacyModeLabel(mode)}',
              mode == PrivacyMode.terbuka ? amber : muted, Icons.shield_outlined),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy || path.isEmpty ? null : () => _use(path),
            icon: Icon(active ? Icons.chat_bubble : Icons.play_arrow_rounded, size: 18),
            label: Text(active ? 'Buka Chat' : 'Gunakan di Chat'),
            style: FilledButton.styleFrom(backgroundColor: blue, minimumSize: const Size(0, 42)),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy || path.isEmpty
                  ? null
                  : () {
                      _leave();
                      widget.onEdit(path);
                    },
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('Edit'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 6)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _openPrivacy(m),
              icon: const Icon(Icons.shield_outlined, size: 16),
              label: const Text('Privasi'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 6)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy || path.isEmpty ? null : () => active ? _deleteActiveHint() : _delete(m),
              icon: const Icon(Icons.delete_outline, size: 16),
              label: const Text('Hapus'),
              style: OutlinedButton.styleFrom(
                foregroundColor: errorRed,
                side: BorderSide(color: active ? line : errorRed),
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _chip(String text, Color color, IconData icon) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: color.withOpacity(.14), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w600)),
        ]),
      );
}

/// Pengaturan privasi satu model: tiga mode + editor penuh (daftar/JSON) pada mode Kustom.
Future<void> showModelPrivacySheet(
  BuildContext context,
  Map<String, dynamic> model,
  void Function(String level, String message) log,
) {
  final path = '${model['path'] ?? ''}';
  final active = model['active'] == true;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: panel,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _PrivacySheet(path: path, name: ModelSelector.modelName(model), active: active, log: log),
  );
}

class _PrivacySheet extends StatefulWidget {
  const _PrivacySheet({required this.path, required this.name, required this.active, required this.log});
  final String path;
  final String name;
  final bool active;
  final void Function(String level, String message) log;

  @override
  State<_PrivacySheet> createState() => _PrivacySheetState();
}

class _PrivacySheetState extends State<_PrivacySheet> {
  PrivacyMode _mode = PrivacyMode.kustom;
  bool _busy = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    loadPrivacyMode(widget.path).then((m) {
      if (mounted && m != null) setState(() => _mode = m);
    });
  }

  Future<void> _choose(PrivacyMode m) async {
    if (_busy || m == _mode) return;
    if (m == PrivacyMode.terbuka) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Buka privasi penuh?'),
          content: const Text('Semua kata terlarang dan regex untuk model ini dikosongkan. '
              'Anda bisa mengembalikannya kapan saja lewat mode Kustom atau "Ambil dari repo asal".'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Buka penuh')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      await applyPrivacyMode(widget.path, m, isActive: widget.active);
      _mode = m;
      _status = widget.active || m == PrivacyMode.kustom
          ? 'Mode ${privacyModeLabel(m)} disimpan.'
          : 'Mode ${privacyModeLabel(m)} disimpan. Berlaku di Chat saat model ini dipilih.';
      widget.log('INFO', 'Privasi ${widget.name}: ${privacyModeLabel(m)}');
    } catch (e) {
      _status = 'Gagal: ${_err(e)}';
      widget.log('ERROR', _status);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .9),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Privasi · ${widget.name}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Atur aturan privasi khusus untuk model ini.', style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 12),
            for (final m in PrivacyMode.values)
              InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: _busy ? null : () => _choose(m),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: m == _mode ? const Color(0x223D8BFF) : panel2,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: m == _mode ? blue : line),
                  ),
                  child: Row(children: [
                    Icon(m == _mode ? Icons.radio_button_checked : Icons.radio_button_off, size: 20, color: m == _mode ? blue : muted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(privacyModeLabel(m), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(privacyModeHint(m), style: const TextStyle(color: muted, fontSize: 11)),
                      ]),
                    ),
                  ]),
                ),
              ),
            if (_status.isNotEmpty)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_status, style: const TextStyle(fontSize: 12))),
            if (_mode != PrivacyMode.terbuka) ...[
              const Divider(height: 24),
              const Text('Edit aturan', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              PrivacyEditorPanel(
                path: widget.path,
                isActive: widget.active,
                onLog: widget.log,
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
