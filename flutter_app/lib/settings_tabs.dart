import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bridge.dart';
import 'dialogs.dart';
import 'theme.dart';

/// Panel pengaturan yang tampil sebagai TAB di workspace Edit AI (menggantikan dialog terpisah).

/// Bungkus umum: latar editor, isi bisa digulir, lebar dibatasi agar nyaman dibaca.
class _TabScaffold extends StatelessWidget {
  const _TabScaffold({required this.title, required this.subtitle, required this.children});
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: ink,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: muted, fontSize: 12)),
                const SizedBox(height: 14),
                ...children,
              ]),
            ),
          ),
        ),
      );
}

Widget _card(List<Widget> children) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );

/// Mesin lokal dan RAG di chat.
class EngineSettingsPanel extends StatefulWidget {
  const EngineSettingsPanel({super.key});

  @override
  State<EngineSettingsPanel> createState() => _EngineSettingsPanelState();
}

class _EngineSettingsPanelState extends State<EngineSettingsPanel> {
  EngineSettings? _engine;
  bool? _ragInChat; // null = sedang dimuat
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final e = await Bridge.loadEngine();
      final rag = await Bridge.ragInChat();
      if (!mounted) return;
      setState(() {
        _engine = e;
        _ragInChat = rag;
        _error = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Pengaturan tidak bisa dimuat: $e';
          _ragInChat ??= false;
        });
      }
    }
  }

  Future<void> _setRag(bool value) async {
    setState(() => _ragInChat = value);
    try {
      await Bridge.setRagInChat(value);
    } catch (_) {
      if (mounted) setState(() => _ragInChat = !value);
    }
  }

  Widget _row(IconData icon, String label, String value, {Color color = muted}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: muted, fontSize: 11)),
              Text(value, style: const TextStyle(fontSize: 13)),
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final e = _engine;
    final hasModel = e != null && e.modelPath.isNotEmpty;
    final name = hasModel ? e.modelPath.split('/').last : 'Belum ada model aktif';
    return _TabScaffold(
      title: 'Mesin & RAG',
      subtitle: 'Mesin lokal (llama.cpp). Tidak ada Base URL, API key, atau model online.',
      children: [
        if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error, style: const TextStyle(color: errorRed, fontSize: 12))),
        _card([
          _row(Icons.memory_outlined, 'Model aktif', e == null ? 'Memuat…' : name),
          if (e != null)
            _row(
              e.nativeAvailable ? Icons.check_circle_outline : Icons.warning_amber_rounded,
              'Runtime native',
              e.nativeAvailable ? 'Tersedia' : 'Belum tersedia di build ini',
              color: e.nativeAvailable ? green : Colors.orangeAccent,
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('RAG di chat', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              'Mati secara bawaan selama pengujian awal. Nyalakan setelah chat tanpa RAG berjalan baik.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
            value: _ragInChat ?? false,
            onChanged: _ragInChat == null ? null : _setRag,
          ),
        ]),
        const Text(
          'Chat hanya memakai model GGUF di perangkat ini. Unduh atau impor model lewat MODEL di pohon file.',
          style: TextStyle(color: muted, fontSize: 11, height: 1.4),
        ),
      ],
    );
  }
}

/// Tool calling dan guardrail.
class FeaturesPanel extends StatefulWidget {
  const FeaturesPanel({super.key, required this.onLog, required this.onOpenPrivacy});
  final void Function(String level, String message) onLog;

  /// Buka tab Privasi (edit privasi per model).
  final VoidCallback onOpenPrivacy;

  @override
  State<FeaturesPanel> createState() => _FeaturesPanelState();
}

class _FeaturesPanelState extends State<FeaturesPanel> {
  final _words = TextEditingController();
  final _regex = TextEditingController();
  bool _tools = false;
  bool _loaded = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _words.dispose();
    _regex.dispose();
    super.dispose();
  }

  List<String> _lines(String s) => s.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  }

  Future<void> _load() async {
    try {
      final f = await Bridge.loadFeatures();
      if (!mounted) return;
      setState(() {
        _tools = f.tools;
        _words.text = f.words.join('\n');
        _regex.text = f.regex.join('\n');
        _loaded = true;
        _error = '';
      });
    } catch (e) {
      widget.onLog('ERROR', 'Gagal memuat fitur: $e');
      if (mounted) setState(() => _error = 'Fitur tidak bisa dimuat: $e');
    }
  }

  Future<void> _setTools(bool v) async {
    setState(() => _tools = v);
    try {
      await Bridge.setTools(v);
      widget.onLog('INFO', 'Tool calling ${v ? 'aktif' : 'nonaktif'}');
    } catch (e) {
      if (mounted) setState(() => _tools = !v);
      widget.onLog('ERROR', 'Gagal mengubah tool calling: $e');
      _snack('Gagal menyimpan fitur');
    }
  }

  Future<void> _saveGuardrails() async {
    try {
      await Bridge.saveGuardrails(_lines(_words.text), _lines(_regex.text));
      widget.onLog('INFO', 'Guardrail disimpan');
      _snack('Guardrail disimpan');
    } catch (e) {
      final msg = e is PlatformException ? (e.message ?? e.code) : '$e';
      widget.onLog('ERROR', 'Guardrail gagal: $msg');
      _snack('Guardrail tidak valid');
    }
  }

  @override
  Widget build(BuildContext context) => _TabScaffold(
        title: 'Fitur & guardrail',
        subtitle: 'Tool calling dan filter kata/regex pada input dan jawaban.',
        children: [
          if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error, style: const TextStyle(color: errorRed, fontSize: 12))),
          _card([
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tool calling', style: TextStyle(fontSize: 13)),
              subtitle: const Text('current_time dan calculate, dijalankan di HP', style: TextStyle(fontSize: 11, color: muted)),
              value: _tools,
              onChanged: _loaded ? _setTools : null,
            ),
          ]),
          _card([
            const Text('Guardrail', style: TextStyle(color: purple)),
            const SizedBox(height: 8),
            TextField(
              controller: _words,
              enabled: _loaded,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(labelText: 'Kata terlarang (satu per baris)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _regex,
              enabled: _loaded,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(labelText: 'Pola regex (satu per baris)'),
            ),
            const SizedBox(height: 6),
            const Text('Teks yang cocok diblokir pada input pengguna dan pada jawaban model.', style: TextStyle(color: muted, fontSize: 10)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                onPressed: _loaded ? _saveGuardrails : null,
                icon: const Icon(Icons.save_outlined, size: 16),
                label: const Text('Simpan guardrail'),
              ),
              OutlinedButton.icon(
                onPressed: widget.onOpenPrivacy,
                icon: const Icon(Icons.shield_outlined, size: 16),
                label: const Text('Privasi per model'),
              ),
              OutlinedButton.icon(
                onPressed: () => showFeaturesJsonDialog(context, widget.onLog),
                icon: const Icon(Icons.code, size: 16),
                label: const Text('Editor JSON mode chat'),
              ),
            ]),
          ]),
        ],
      );
}

/// Pilihan warna aksen.
class ThemePanel extends StatelessWidget {
  const ThemePanel({super.key, required this.current, required this.onChanged});
  final NeuronThemePreset current;
  final ValueChanged<NeuronThemePreset> onChanged;

  @override
  Widget build(BuildContext context) => _TabScaffold(
        title: 'Tema',
        subtitle: 'Ganti warna aksen untuk tampilan workspace.',
        children: [
          _card([
            for (final preset in NeuronThemePreset.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(backgroundColor: themeAccent(preset), radius: 12),
                title: Text(themeLabel(preset)),
                trailing: preset == current ? const Icon(Icons.check, color: blue) : null,
                onTap: () => onChanged(preset),
              ),
          ]),
        ],
      );
}
