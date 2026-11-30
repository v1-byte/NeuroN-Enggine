import 'dart:async';

import 'package:flutter/material.dart';

import 'bridge.dart';
import 'theme.dart';

/// Menandai karakter tak terlihat supaya spasi/baris baru yang salah di template mudah ketahuan:
/// baris baru jadi `⏎` + baris baru, tab jadi `→`. Murni, dites di template_preview_test.dart.
String showWhitespace(String s) => s.replaceAll('\t', '→').replaceAll('\n', '⏎\n');

/// Fungsi pemanggil render; dipisah agar panel bisa dites tanpa platform channel.
typedef TemplateRenderer = Future<Map<String, dynamic>> Function(
    String source, String system, String scenario, bool addGenerationPrompt);

Future<Map<String, dynamic>> _bridgeRender(String source, String system, String scenario, bool gen) =>
    Bridge.templatePreview(source, system: system, scenario: scenario, addGenerationPrompt: gen);

/// Pratinjau langsung `model/chat_template.jinja`: merender percakapan contoh dengan mesin Jinja yang sama
/// dengan chat, setiap kali teks template berubah (ditunda supaya tidak berat saat mengetik).
class TemplatePreviewPanel extends StatefulWidget {
  const TemplatePreviewPanel({super.key, required this.source, this.renderer = _bridgeRender, this.debounce = const Duration(milliseconds: 450)});

  final String source;
  final TemplateRenderer renderer;
  final Duration debounce;

  @override
  State<TemplatePreviewPanel> createState() => _TemplatePreviewPanelState();
}

class _TemplatePreviewPanelState extends State<TemplatePreviewPanel> {
  final _system = TextEditingController(text: 'Kamu asisten yang membantu.');
  String _scenario = 'single';
  bool _gen = true;
  bool _marks = true;
  bool _loading = false;
  String? _error;
  String _text = '';
  Timer? _timer;
  int _req = 0;

  @override
  void initState() {
    super.initState();
    _schedule(immediate: true);
  }

  @override
  void didUpdateWidget(TemplatePreviewPanel old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _system.dispose();
    super.dispose();
  }

  void _schedule({bool immediate = false}) {
    _timer?.cancel();
    if (immediate) {
      _render();
    } else {
      _timer = Timer(widget.debounce, _render);
    }
  }

  Future<void> _render() async {
    final id = ++_req;
    if (mounted) setState(() => _loading = true);
    String? error;
    String text = '';
    try {
      final r = await widget.renderer(widget.source, _system.text, _scenario, _gen);
      if (r['ok'] == true) {
        text = (r['text'] as String?) ?? '';
      } else {
        error = (r['error'] as String?) ?? 'Template tidak dapat dirender';
      }
    } catch (e) {
      error = 'Pratinjau gagal: $e';
    }
    if (!mounted || id != _req) return; // hasil basi dari ketikan sebelumnya
    setState(() {
      _loading = false;
      _error = error;
      _text = text;
    });
  }

  @override
  Widget build(BuildContext context) {
    final shown = _marks ? showWhitespace(_text) : _text;
    return Container(
      color: panel,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(children: [
            const Text('PRATINJAU TEMPLATE', style: TextStyle(color: muted, fontSize: 9, letterSpacing: 1.1)),
            const SizedBox(width: 8),
            if (_loading) const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.6)),
            const Spacer(),
            Text('${_text.length} karakter', style: const TextStyle(color: muted, fontSize: 9.5)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
          child: Wrap(spacing: 6, runSpacing: 0, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ChoiceChip(
              label: const Text('Satu giliran', style: TextStyle(fontSize: 10.5)),
              selected: _scenario == 'single',
              visualDensity: VisualDensity.compact,
              onSelected: (_) {
                setState(() => _scenario = 'single');
                _schedule(immediate: true);
              },
            ),
            ChoiceChip(
              label: const Text('Beberapa giliran', style: TextStyle(fontSize: 10.5)),
              selected: _scenario == 'multi',
              visualDensity: VisualDensity.compact,
              onSelected: (_) {
                setState(() => _scenario = 'multi');
                _schedule(immediate: true);
              },
            ),
            FilterChip(
              label: const Text('Prompt jawaban', style: TextStyle(fontSize: 10.5)),
              selected: _gen,
              visualDensity: VisualDensity.compact,
              onSelected: (v) {
                setState(() => _gen = v);
                _schedule(immediate: true);
              },
            ),
            FilterChip(
              label: const Text('Tandai ⏎', style: TextStyle(fontSize: 10.5)),
              selected: _marks,
              visualDensity: VisualDensity.compact,
              onSelected: (v) => setState(() => _marks = v),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: TextField(
            controller: _system,
            onChanged: (_) => _schedule(),
            decoration: const InputDecoration(isDense: true, labelText: 'System prompt contoh'),
            style: const TextStyle(fontSize: 11),
          ),
        ),
        Expanded(
          child: _error != null
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: SelectableText(_error!, style: const TextStyle(color: errorRed, fontSize: 11.5, height: 1.4)),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: SelectableText(shown,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.4, color: Color(0xFFD7DEFF))),
                ),
        ),
      ]),
    );
  }
}
