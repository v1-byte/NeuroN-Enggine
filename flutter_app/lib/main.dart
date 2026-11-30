import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accuracy_preset.dart';
import 'app_pages.dart';
import 'bridge.dart';
import 'chat_pane.dart';
import 'code_editor.dart';
import 'command_palette.dart';
import 'editor_flow.dart';
import 'editor_menu.dart';
import 'editor_sidebar.dart';
import 'problems_panel.dart';
import 'syntax_highlight.dart';
import 'tab_session.dart';
import 'app_info.dart';
import 'conversation_store.dart';
import 'edit_history.dart';
import 'model_profile_fill.dart';
import 'model_library_page.dart';
import 'model_privacy_logic.dart';
import 'model_selector.dart';
import 'persona_logic.dart';
import 'persona_picker.dart';
import 'errors.dart';
import 'feature_workspace.dart';
import 'inspector.dart';
import 'template_preview.dart';
import 'onboarding.dart';
import 'panduan_page.dart';
import 'splash.dart';
import 'theme.dart';
import 'settings_tabs.dart';
import 'tool_registry.dart';
import 'tutorial.dart';
import 'activity_bar.dart';
import 'ai_side_panel.dart';
import 'file_prompt.dart';
import 'apply_code.dart';
import 'apply_code_sheet.dart';
import 'vscode_theme.dart';

void main() => runApp(const NeuraApp());

class NeuraApp extends StatefulWidget {
  const NeuraApp({super.key});
  @override
  State<NeuraApp> createState() => _NeuraAppState();
}

class _NeuraAppState extends State<NeuraApp> {
  NeuronThemePreset _theme = NeuronThemePreset.midnight;

  @override
  void initState() {
    super.initState();
    _restoreTheme();
  }

  Future<void> _restoreTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getInt('neuron_theme_preset');
    if (!mounted || index == null || index < 0 || index >= NeuronThemePreset.values.length) return;
    setState(() => _theme = NeuronThemePreset.values[index]);
  }

  Future<void> _changeTheme(NeuronThemePreset value) async {
    setState(() => _theme = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('neuron_theme_preset', value.index);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'NeuroN Engine',
        debugShowCheckedModeBanner: false,
        theme: neuronTheme(_theme),
        home: SplashGate(
          child: NeuraHome(
            themePreset: _theme,
            onThemeChanged: _changeTheme,
          ),
        ),
      );
}

bool _jsonValid(String s) {
  try {
    jsonDecode(s);
    return true;
  } catch (_) {
    return false;
  }
}

class NeuraHome extends StatefulWidget {
  const NeuraHome({super.key, required this.themePreset, required this.onThemeChanged});
  final NeuronThemePreset themePreset;
  final ValueChanged<NeuronThemePreset> onThemeChanged;
  @override
  State<NeuraHome> createState() => _NeuraHomeState();
}

class _NeuraHomeState extends State<NeuraHome> with WidgetsBindingObserver {
  static const _chatPath = 'chat/params.json';
  static const _templatePath = 'model/chat_template.jinja';

  final _editor = SyntaxController();
  final _editorFocus = FocusNode(debugLabel: 'editor');
  bool _problemsOpen = false;
  final _chatInput = TextEditingController();
  final _find = TextEditingController();
  final _replace = TextEditingController();

  // Berkas: 17 berkas virtual dari VirtualTree. Teks dibaca saat pertama dibuka.
  List<String> _paths = [];
  String? _active;
  final Map<String, EditHistory> _hist =
      {}; // teks sekarang + riwayat undo per berkas
  final Map<String, String> _saved =
      {}; // teks terakhir yang tersimpan di proyek
  final Map<String, String> _drafts = {};
  Timer? _draftTimer;
  bool _restoringTabs = false;
  Future<void> _draftWriteQueue = Future<void>.value();

  bool _ready = false;
  bool _findOpen = false;
  bool? _sidebarOpen; // null = otomatis (terbuka di layar lebar atau saat belum ada file)
  bool _sidebarShown = true;
  bool _aiPanelOpen = false; // panel AI di kanan editor
  String _section = 'Beranda';
  EngineSettings? _dashboardEngine;
  List<String> _knowledgeFiles = [];
  int _knowledgeChunks = 0;
  bool _ragEnabled = false;
  String _mode =
      'Kode'; // 'Kode' | 'Inspektur' (Inspektur hanya untuk chat/params.json)
  /// Tab alat AI yang terbuka di editor (urut dibuka) dan yang sedang di depan (null = tab file).
  /// Alat AI = latih, tensor, tokenizer, model, benchmark, dst.; semuanya dibuka dari pohon file.
  final List<String> _toolTabs = [];
  String? _activeTool;
  String _hubAutoStart = '';
  String _editModelPath = '';
  String? _statsLabel;
  int _tokCount = 0;

  /// Teks jawaban sebelumnya saat menyambung jawaban terpotong (null = giliran biasa).
  String? _continuePrefix;
  DateTime? _firstTokenAt;
  DateTime? _lastTokenAt;
  String _copilotComplaint = '';
  String _copilotSample = '';
  /// Berkas yang sedang dibuka di editor saat Copilot dipanggil; Copilot memprioritaskannya bila relevan.
  String _copilotFocus = '';
  String _engineStatus = 'Memuat…';
  List<Map<String, dynamic>> _localModels = [];
  bool _modelBusy = false;

  // Riwayat tampilan dan konteks percakapan disimpan di penyimpanan privat Android.
  final List<ChatLine> _lines = [];
  final List<Map<String, String>> _convo = [];
  final StringBuffer _reply = StringBuffer();
  Future<void> _chatWriteQueue = Future<void>.value();
  StreamSubscription<dynamic>? _chatSub;
  Timer? _replyRenderTimer;
  bool _replyRenderPending = false;
  bool _streaming = false;
  bool _clearingChat = false;
  // Peringatan non-fatal dari engine untuk permintaan chat terakhir (RAG dimatikan, template ChatML, riwayat dipangkas).
  final List<String> _chatNotices = [];
  // Batas riwayat yang disimpan di memori dan dikirim lewat bridge; pembatas token yang sebenarnya ada di engine.
  static const _maxConvoMessages = 40;

  final List<String> _logs = [];

  // Persona chat (mirip Pals): daftar buatan pengguna + persona aktif. Disimpan di SharedPreferences, dikirim per permintaan.
  List<Persona> _customPersonas = const [];
  Persona _persona = kBuiltinPersonas.first;

  // ---------- Siklus hidup ----------

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
    unawaited(_loadPersonas());
  }

  Future<void> _loadPersonas() async {
    final custom = await loadCustomPersonas();
    final id = await loadActivePersonaId();
    if (!mounted) return;
    setState(() {
      _customPersonas = custom;
      _persona = resolvePersona(id, custom);
    });
  }

  void _selectPersona(Persona p) {
    setState(() => _persona = p);
    unawaited(saveActivePersonaId(p.id));
    _log('INFO', 'Persona: ${p.name}');
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Persona: ${p.emoji} ${p.name}. Berlaku di pesan berikutnya.')));
    }
  }

  /// Simpan persona baru/diedit; melempar [FormatException] bila melewati batas jumlah (ditampilkan oleh pemilih).
  void _savePersona(Persona p) {
    final next = upsertPersona(_customPersonas, p);
    setState(() {
      _customPersonas = next;
      if (_persona.id == p.id) _persona = p; // persona aktif yang diedit langsung berlaku
    });
    unawaited(saveCustomPersonas(next));
  }

  void _deletePersona(String id) {
    final next = removePersona(_customPersonas, id);
    final wasActive = _persona.id == id;
    setState(() {
      _customPersonas = next;
      if (wasActive) _persona = kBuiltinPersonas.first;
    });
    unawaited(saveCustomPersonas(next));
    if (wasActive) unawaited(saveActivePersonaId(kPersonaDefaultId));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _flushPendingDraft();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chatSub?.cancel();
    _replyRenderTimer?.cancel();
    _flushPendingDraft();
    _editor.dispose();
    _editorFocus.dispose();
    _chatInput.dispose();
    _find.dispose();
    _replace.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    try {
      final paths = await Bridge.openPaths();
      ChatHistory? history;
      Map<String, String> drafts = {};
      try {
        history = await Bridge.loadChatHistory();
      } catch (e) {
        _log('WARN', 'Riwayat chat tidak bisa dimuat: $e');
      }
      try {
        drafts = await Bridge.loadDrafts();
      } catch (e) {
        _log('WARN', 'Draft editor tidak bisa dimuat: $e');
      }
      if (!mounted) return;
      setState(() {
        _paths = paths;
        _drafts.addAll(drafts);
        if (history != null) {
          _lines.addAll(history.lines.map((row) =>
              ChatLine(row['role'] ?? 'assistant', row['text'] ?? '')));
          _convo.addAll(history.conversation);
        }
        _ready = true;
      });
      _log('INFO', 'Proyek dibuka, ${paths.length} berkas');
      await _restoreTabs();
      await _refreshEngine();
      await _refreshDashboardData();
      await _maybeOnboard();
      await _maybeCheckUpdate();
    } catch (e) {
      _log('ERROR', 'Proyek tidak bisa dibuka: $e');
      toast('Proyek tidak bisa dibuka');
    }
  }

  /// Wizard pertama kali, hanya bila belum ada engine yang dikonfigurasi dan belum pernah ditampilkan.
  Future<void> _maybeOnboard() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(kOnboardedKey) == true) return;
      final e = _dashboardEngine;
      final configured = e != null && e.modelPath.isNotEmpty;
      if (configured) {
        await prefs.setBool(kOnboardedKey, true);
        return;
      }
      if (!mounted) return;
      final r = await Navigator.of(context).push<String>(
          MaterialPageRoute(fullscreenDialog: true, builder: (_) => const OnboardingPage()));
      await prefs.setBool(kOnboardedKey, true);
      if (r != null && r.startsWith('download:') && mounted) {
        setState(() {
          _hubAutoStart = r.substring('download:'.length);
          _focusTool('Model Hub');
        });
      }
    } catch (e) {
      _log('WARN', 'Onboarding dilewati: $e');
    }
  }

  Future<void> _maybeCheckUpdate() async {
    try {
      final update = await Bridge.checkForUpdate();
      if (!mounted || update['available'] != true) return;
      final tag = '${update['tag'] ?? 'versi baru'}';
      final size = _formatBytes(update['size']);
      final install = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Update NeuroN tersedia'),
              content: Text('Rilis $tag${size.isEmpty ? '' : ' · $size'} tersedia dari GitHub Releases. Unduh dan lanjutkan ke installer Android?'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Nanti')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Unduh & pasang')),
              ],
            ),
          ) ??
          false;
      if (!install || !mounted) return;
      toast('Mengunduh update…');
      await Bridge.downloadAndInstallUpdate('${update['url']}');
    } catch (e) {
      _log('WARN', 'Pemeriksaan update dilewati: $e');
    }
  }

  String _formatBytes(dynamic value) {
    final n = value is num ? value.toDouble() : 0;
    if (n <= 0) return '';
    if (n >= 1e9) return '${(n / 1e9).toStringAsFixed(1)} GB';
    if (n >= 1e6) return '${(n / 1e6).toStringAsFixed(0)} MB';
    return '${(n / 1e3).toStringAsFixed(0)} KB';
  }

  // ---------- Utilitas ----------

  void toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
          content: Text(text),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2)));
  }

  void _log(String level, String text) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final entry =
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)} $level  $text';
    if (!mounted) {
      _logs.add(entry);
      return;
    }
    setState(() => _logs.add(entry));
  }

  // ---------- Berkas ----------

  EditHistory? get _h => _active == null ? null : _hist[_active];
  String get _text => _h?.current ?? '';
  bool get _activeIsJson => _active?.endsWith('.json') ?? false;
  bool _isDirty(String path) =>
      _hist[path] != null && _hist[path]!.current != (_saved[path] ?? '');
  bool get _dirtyActive => _active != null && _isDirty(_active!);

  Future<void> _open(String path) async {
    if (_draftTimer?.isActive == true && _active != null) {
      _draftTimer!.cancel();
      _enqueueDraftSave(_active!, _text);
    }
    if (!_hist.containsKey(path)) {
      try {
        final text = await Bridge.read(path);
        _saved[path] = text;
        final draft = _drafts[path];
        _hist[path] =
            EditHistory(draft != null && draft != text ? draft : text);
      } catch (e) {
        _log('ERROR', 'Gagal membaca $path: $e');
        toast('Gagal membaca $path');
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _active = path;
      _activeTool = null; // membuka file = kembali ke tab file
      _findOpen = false;
      if (path != _chatPath) _mode = 'Kode';
    });
    _syncEditor();
    _persistTabs();
  }

  /// Simpan daftar tab dan tab aktif agar pulih saat aplikasi dibuka lagi.
  Future<void> _persistTabs() async {
    if (_restoringTabs) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kTabSessionKey, encodeTabSession(_hist.keys.toList(), _active));
    } catch (e) {
      _log('WARN', 'Tab tidak tersimpan: $e');
    }
  }

  /// Buka kembali tab dari sesi terakhir; bila tidak ada, buka chat/params.json seperti biasa.
  /// Tab yang punya draf belum disimpan ikut pulih lewat draf (lihat _open).
  Future<void> _restoreTabs() async {
    var session = const TabSession([], null);
    try {
      final prefs = await SharedPreferences.getInstance();
      session = decodeTabSession(prefs.getString(kTabSessionKey), _paths);
    } catch (e) {
      _log('WARN', 'Sesi tab tidak bisa dibaca: $e');
    }
    if (session.open.isEmpty) {
      await _open(_chatPath);
      return;
    }
    _restoringTabs = true;
    try {
      for (final p in session.open) {
        await _open(p);
      }
      final a = session.active;
      if (a != null && a != _active && _hist.containsKey(a)) await _open(a);
    } finally {
      _restoringTabs = false;
    }
    if (_hist.isEmpty) await _open(_chatPath);
    await _persistTabs();
  }

  /// Menyalin teks berkas aktif ke controller editor (tanpa memicu onChanged).
  void _syncEditor() {
    final t = _text;
    _editor.language = languageForPath(_active);
    _editor.value = TextEditingValue(
        text: t, selection: TextSelection.collapsed(offset: t.length));
  }

  /// Ketikan pengguna di editor.
  void _onEdit(String text) {
    final h = _h;
    if (h == null) return;
    h.push(text);
    final path = _active;
    if (path != null) _scheduleDraftSave(path, text);
    setState(() {});
  }

  /// Perubahan dari luar editor (rapikan, ganti semua, inspektur). Masuk riwayat undo.
  void _applyText(String text) {
    final h = _h;
    if (h == null || text == h.current) return;
    h.push(text);
    final path = _active;
    if (path != null) _scheduleDraftSave(path, text);
    _syncEditor();
    setState(() {});
  }

  void _undo() {
    final t = _h?.undo();
    if (t == null) return;
    final path = _active;
    if (path != null) _scheduleDraftSave(path, t);
    _syncEditor();
    setState(() {});
  }

  void _redo() {
    final t = _h?.redo();
    if (t == null) return;
    final path = _active;
    if (path != null) _scheduleDraftSave(path, t);
    _syncEditor();
    setState(() {});
  }

  /// Isi berkas aktif dari header model GGUF lokal yang aktif. Hasil masuk riwayat undo dan belum tersimpan sampai pengguna menekan Simpan.
  Future<void> _fillFromLocalModel() async {
    final path = _active;
    if (path == null || !canFillFromModel(path)) return;
    try {
      final models = await Bridge.localModels();
      final active = models.where((m) => m['active'] == true).toList();
      if (active.isEmpty) {
        toast(models.isEmpty
            ? 'Belum ada model lokal. Impor atau unduh model dulu.'
            : 'Belum ada model aktif. Aktifkan satu model di Library.');
        return;
      }
      final profile = await Bridge.localModelProfile('${active.first['path']}');
      if (!mounted || _active != path) return;
      final result = fillFromProfile(path, _text, profile);
      final text = result.text;
      if (text != null) {
        _applyText(text);
        _log('INFO', 'Berkas $path diisi dari model ${profile['name']}');
      }
      toast(result.message);
    } catch (e) {
      _log('ERROR', 'Isi dari model lokal gagal: $e');
      toast('Gagal membaca model lokal');
    }
  }

  /// Tampilkan hasil bacaan mendalam header dan tabel tensor model lokal yang aktif. Hanya membaca; tidak mengubah model.
  Future<void> _showLocalModelDetail() async {
    try {
      final models = await Bridge.localModels();
      final active = models.where((m) => m['active'] == true).toList();
      if (active.isEmpty) {
        toast(models.isEmpty
            ? 'Belum ada model lokal. Impor atau unduh model dulu.'
            : 'Belum ada model aktif. Aktifkan satu model di Library.');
        return;
      }
      toast('Membaca model…');
      final profile = await Bridge.localModelProfile('${active.first['path']}');
      if (!mounted) return;
      final rows = describeProfile(profile);
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Model lokal (rinci)'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (label, value) in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 112, child: Text(label, style: const TextStyle(color: muted, fontSize: 11, height: 1.4))),
                      Expanded(child: SelectableText(value, style: const TextStyle(fontSize: 12, height: 1.4))),
                    ]),
                  ),
                const SizedBox(height: 4),
                const Text('Dibaca dari header dan tabel tensor GGUF. Untuk mengisi berkas Workspace, pakai AI → Isi dari model lokal.',
                    style: TextStyle(color: muted, fontSize: 11, height: 1.4)),
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Tutup'))],
        ),
      );
    } catch (e) {
      _log('ERROR', 'Baca model lokal gagal: $e');
      toast('Gagal membaca model lokal');
    }
  }

  Future<void> _save() async {
    final path = _active;
    if (path == null) return;
    final text = _text;
    try {
      _draftTimer?.cancel();
      await _draftWriteQueue;
      final warning = await Bridge.write(path, text);
      if (!mounted) return;
      setState(() {
        _saved[path] = text;
        _drafts.remove(path);
      });
      _log('INFO', 'Tersimpan: $path');
      if (warning != null) {
        _log('WARN', warning);
        toast(warning);
      } else {
        toast('Tersimpan');
      }
      if (path == 'engine/api.json') {
        // Kunci API dipindah ke penyimpanan terenkripsi; muat ulang berkas agar editor tidak memegang kunci.
        _hist.remove(path);
        _saved.remove(path);
        await _open(path);
        await _refreshEngine();
      }
    } catch (e) {
      final msg = e is PlatformException ? (e.message ?? e.code) : '$e';
      _log('ERROR', 'Gagal menyimpan $path: $msg');
      toast('Tidak tersimpan: $msg');
    }
  }

  void _scheduleDraftSave(String path, String text) {
    if (path == 'engine/api.json') {
      return; // bisa berisi kunci; simpan lewat SecretStore terenkripsi.
    }
    _drafts[path] = text;
    _draftTimer?.cancel();
    _draftTimer = Timer(
        const Duration(milliseconds: 500), () => _enqueueDraftSave(path, text));
  }

  void _flushPendingDraft() {
    if (_draftTimer?.isActive != true || _active == null) return;
    _draftTimer!.cancel();
    _enqueueDraftSave(_active!, _text);
  }

  void _enqueueDraftSave(String path, String text) {
    if (path == 'engine/api.json') return;
    _draftWriteQueue = _draftWriteQueue.then((_) async {
      try {
        await Bridge.saveDraft(path, text);
      } catch (e) {
        _log('ERROR', 'Draft $path gagal disimpan: $e');
      }
    });
  }

  void _format() {
    if (!_activeIsJson) return;
    try {
      _applyText(const JsonEncoder.withIndent('  ').convert(jsonDecode(_text)));
      toast('JSON dirapikan');
    } catch (_) {
      toast('JSON tidak valid');
    }
  }

  void _replaceAll() {
    final needle = _find.text;
    if (needle.isEmpty) return;
    final parts = _text.split(needle);
    final count = parts.length - 1;
    if (count == 0) {
      toast('Tidak ditemukan');
      return;
    }
    _applyText(parts.join(_replace.text));
    toast('$count diganti');
  }

  // ---------- Engine dan chat ----------

  Future<void> _refreshEngine() async {
    try {
      final e = await Bridge.loadEngine();
      if (!mounted) return;
      if (e.legacyApi) {
        toast('Konfigurasi API lama ditemukan dan diabaikan. NeuroN hanya memakai model GGUF lokal.');
        unawaited(Bridge.ackLegacyApi().catchError((Object _) {}));
      }
      setState(() {
        _dashboardEngine = e;
        _engineStatus = e.modelPath.isEmpty
            ? 'Belum ada model lokal'
            : (e.nativeAvailable
                ? 'Lokal · ${e.modelPath.split('/').last}'
                : 'Lokal · native belum tersedia');
      });
      await _refreshLocalModels();
    } catch (e) {
      _log('ERROR', 'Gagal memuat pengaturan engine: $e');
    }
  }

  Future<void> _refreshLocalModels() async {
    try {
      final models = await Bridge.localModels(hash: false);
      if (mounted) setState(() => _localModels = models);
    } catch (e) {
      _log('WARN', 'Daftar model lokal gagal dimuat: $e');
    }
  }

  Future<bool> _selectChatModel(String path) async {
    if (_streaming || _modelBusy) {
      toast('Tunggu sampai jawaban selesai sebelum mengganti model.');
      return false;
    }
    final chosen = _localModels.where((m) => '${m['path'] ?? ''}' == path).toList();
    final name = chosen.isEmpty ? path.split('/').last : ModelSelector.modelName(chosen.first);
    setState(() => _modelBusy = true);
    try {
      toast('Mengaktifkan $name…');
      final result = await Bridge.activateLocalModel(path);
      if (result['nativeAvailable'] == true) {
        await Bridge.runModel();
      }
      try {
        await syncPrivacyOnSelect(path);
      } catch (e) {
        _log('WARN', 'Privasi model tidak bisa diterapkan: $e');
      }
      await _refreshEngine();
      await _refreshLocalModels();
      if (!mounted) return true;
      toast(result['nativeAvailable'] == true
          ? '$name dipilih untuk Chat. Model dimuat saat pesan dikirim.'
          : '$name dipilih, tetapi library native llama.cpp belum tersedia.');
      _log('INFO', 'Model Chat dipilih: $path');
      return true;
    } catch (e) {
      _log('ERROR', 'Aktivasi model Chat gagal: $e');
      toast('Model tidak bisa diaktifkan: ${friendlyError(e)}');
      return false;
    } finally {
      if (mounted) setState(() => _modelBusy = false);
    }
  }

  Future<void> _refreshDashboardData() async {
    try {
      final rag = Map<String, dynamic>.from(await Bridge.knowledgeState());
      if (!mounted) return;
      setState(() {
        _knowledgeFiles = ((rag['files'] as List?) ?? const [])
            .map((file) => file.toString())
            .toList();
        _knowledgeChunks = (rag['chunks'] as num?)?.toInt() ?? 0;
        _ragEnabled = rag['enabled'] == true;
      });
    } catch (_) {
      // Some bridge actions are not available during early app startup.
    }
  }

  /// Syarat umum sebelum mengirim konteks editor ke model; menampilkan alasan bila belum terpenuhi.
  bool _canAskModel() {
    if (_active == null) {
      toast('Buka berkas dulu.');
      return false;
    }
    if (_streaming || _modelBusy || _clearingChat) {
      toast('Tunggu sampai jawaban selesai.');
      return false;
    }
    if (_needsModel) {
      toast('Belum ada model aktif. Pilih model unduhan di panel AI.');
      return false;
    }
    return true;
  }

  /// Kirim berkas yang sedang dibuka ke model aktif dengan satu instruksi (aksi cepat panel AI).
  void _askAboutFile(FileTask task) {
    if (!_canAskModel()) return;
    final p = buildFilePrompt(task, _active!, _text);
    if (p.truncated) {
      toast('Berkas panjang: ${p.sentChars} dari ${p.totalChars} karakter pertama dikirim.');
    }
    _submit(p.text);
  }

  /// Kirim hanya teks yang dipilih di editor.
  void _askAboutSelection(SelectionTask task) {
    final sel = _editor.selection;
    if (!sel.isValid || sel.isCollapsed) {
      toast('Blok dulu teks di editor.');
      return;
    }
    if (!_canAskModel()) return;
    final text = _text;
    final a = sel.start.clamp(0, text.length);
    final b = sel.end.clamp(0, text.length);
    final p = buildSelectionPrompt(task, _active!, text.substring(a, b));
    if (p.truncated) {
      toast('Pilihan panjang: ${p.sentChars} dari ${p.totalChars} karakter pertama dikirim.');
    }
    _submit(p.text);
  }

  /// Terapkan blok kode dari jawaban AI ke berkas terbuka. Selalu lewat pratinjau diff dan _applyText,
  /// sehingga bisa dibatalkan dengan Undo dan tidak menyimpan apa pun sebelum Anda menekan Simpan.
  Future<void> _applyCodeFromChat(String code, String lang) async {
    final path = _active;
    if (path == null || _h == null) {
      toast('Buka berkas dulu untuk menerapkan kode.');
      return;
    }
    final sel = _editor.selection;
    final original = _text;
    final mode = await showApplyCodeSheet(
      context,
      path: path,
      text: original,
      selStart: sel.isValid ? sel.start : -1,
      selEnd: sel.isValid ? sel.end : -1,
      code: code,
    );
    if (mode == null || !mounted) return;
    if (_active != path || _text != original) {
      toast('Berkas berubah saat pratinjau dibuka. Ketuk Terapkan lagi.');
      return;
    }
    _applyText(applyCode(mode, original, sel.isValid ? sel.start : -1, sel.isValid ? sel.end : -1, code));
    toast('Diterapkan ke ${path.split('/').last}. Undo untuk membatalkan, Simpan untuk menyimpan.');
  }

  Future<void> _newChatConfirm() async {
    if (_streaming || _clearingChat) {
      toast('Tunggu sampai jawaban selesai.');
      return;
    }
    if (_lines.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Mulai chat baru?'),
        content: const Text('Riwayat percakapan saat ini akan dihapus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Chat baru')),
        ],
      ),
    );
    if (ok == true) await _clearChat();
  }

  void _copyChat() {
    final text = chatTranscript(_lines);
    if (text.isEmpty) {
      toast('Belum ada percakapan.');
      return;
    }
    Clipboard.setData(ClipboardData(text: text));
    toast('Percakapan disalin.');
  }

  void _send() {
    final q = _chatInput.text.trim();
    if (q.isEmpty || _streaming || _clearingChat) return;
    _chatInput.clear();
    _submit(q);
  }

  /// Susun ulang konteks percakapan dari tampilan, hanya sampai [end] (tanpa baris error/penanda berhenti).
  List<Map<String, String>> _convoFromLines(int end) {
    final out = <Map<String, String>>[];
    for (var i = 0; i < end && i < _lines.length; i++) {
      final l = _lines[i];
      if (l.role == 'user') {
        final failed = i + 1 < _lines.length && _lines[i + 1].role == 'error';
        if (!failed) out.add({'role': 'user', 'content': l.text});
      } else if (l.role == 'assistant' && l.text != '(tidak ada jawaban)') {
        out.add({'role': 'assistant', 'content': l.text.replaceFirst(RegExp(r'\n\n\[dihentikan\]$'), '')});
      }
    }
    return out;
  }

  /// Edit pesan pengguna: percakapan dipotong di titik itu, lalu dikirim ulang dengan teks baru.
  Future<void> _editMessage(int index) async {
    if (_streaming || index < 0 || index >= _lines.length || _lines[index].role != 'user') return;
    final ctrl = TextEditingController(text: _lines[index].text);
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Edit pesan'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: ctrl, autofocus: true, minLines: 2, maxLines: 8),
          const SizedBox(height: 8),
          const Text('Pesan dan jawaban setelahnya akan diganti dengan jawaban baru.', style: TextStyle(fontSize: 11, color: muted)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Kirim ulang')),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    _resendFrom(index, text);
  }

  /// Ulangi jawaban terakhir dari pertanyaan pengguna sebelumnya.
  void _regenerate(int index) {
    if (_streaming || index != _lines.length - 1) return;
    for (var i = index - 1; i >= 0; i--) {
      if (_lines[i].role == 'user') {
        _resendFrom(i, _lines[i].text);
        return;
      }
    }
  }

  void _resendFrom(int index, String text) {
    final history = _convoFromLines(index);
    _convo
      ..clear()
      ..addAll(history);
    setState(() => _lines.removeRange(index, _lines.length));
    _submit(text);
  }

  /// Batasi riwayat percakapan: buang yang terlama dan pastikan dimulai dari pesan pengguna.
  void _boundConvo() {
    if (_convo.length > _maxConvoMessages) {
      _convo.removeRange(0, _convo.length - _maxConvoMessages);
    }
    while (_convo.length > 1 && _convo.first['role'] != 'user') {
      _convo.removeAt(0);
    }
  }

  void _submit(String q) {
    if (_streaming || _clearingChat) return;
    final previous = _chatSub;
    _chatSub = null;
    unawaited(previous?.cancel());
    _convo.add({'role': 'user', 'content': q});
    _boundConvo();
    _continuePrefix = null;
    _chatNotices.clear();
    _reply.clear();
    _tokCount = 0;
    _firstTokenAt = null;
    _lastTokenAt = null;
    _statsLabel = null;
    setState(() {
      _lines.add(ChatLine('user', q));
      _lines.add(const ChatLine('assistant', ''));
      _streaming = true;
    });
    _log('INFO', 'Chat dikirim ($_engineStatus)');

    _listenChat();
  }

  /// Sambung jawaban asisten terakhir yang dihentikan atau terpotong batas token. Model diminta melanjutkan;
  /// sambungannya digabung ke gelembung yang sama dan giliran bantu tidak tampil di layar.
  void _continueReply(int index) {
    if (_streaming || _clearingChat || index != _lines.length - 1 || index < 1) return;
    final line = _lines[index];
    if (!canContinueLine(line)) return;
    final base = stripStopMarker(line.text);
    _chatSub?.cancel();
    _chatSub = null;
    _convo
      ..clear()
      ..addAll(_convoFromLines(index))
      ..add({'role': 'assistant', 'content': base})
      ..add({'role': 'user', 'content': kContinueHint});
    _continuePrefix = base;
    _chatNotices.clear();
    _reply.clear();
    _tokCount = 0;
    _firstTokenAt = null;
    _lastTokenAt = null;
    _statsLabel = null;
    setState(() {
      _lines[index] = ChatLine('assistant', base);
      _streaming = true;
    });
    _log('INFO', 'Menyambung jawaban terpotong');
    _listenChat();
  }

  /// Teks jawaban yang tampil: sambungan digabung ke jawaban sebelumnya bila sedang menyambung.
  String _replyText() => joinContinuation(_continuePrefix ?? '', _reply.toString());

  void _listenChat() {
    _chatSub = Bridge.chat(List<Map<String, String>>.of(_convo), persona: personaToChatArg(_persona)).listen(
      (event) {
        if (event is Map) {
          // Peringatan non-fatal dari engine, bukan token jawaban.
          final text = event['text'];
          if (event['type'] == 'notice' && text is String && text.isNotEmpty && mounted) {
            if (!_chatNotices.contains(text)) setState(() => _chatNotices.add(text));
            _log('WARN', text);
          }
          return;
        }
        final token = event as String;
        _reply.write(token);
        _tokCount++;
        final now = DateTime.now();
        _firstTokenAt ??= now;
        _lastTokenAt = now;
        _scheduleReplyRender();
      },
      onError: (Object e) => _finish(error: e),
      onDone: () => _finish(),
    );
  }

  Future<void> _stop() async {
    final sub = _chatSub;
    _chatSub = null;
    await sub?.cancel();
    _finish(stopped: true);
  }

  /// Token native bisa datang jauh lebih cepat daripada frame UI. Buffer tetap
  /// menerima semua token, tetapi tampilan cukup diperbarui paling banyak 20x/dtk.
  void _scheduleReplyRender() {
    if (_replyRenderPending || !mounted) return;
    _replyRenderPending = true;
    _replyRenderTimer = Timer(const Duration(milliseconds: 50), () {
      _replyRenderPending = false;
      _replyRenderTimer = null;
      if (!mounted || !_streaming || _lines.isEmpty) return;
      setState(() => _lines[_lines.length - 1] = ChatLine('assistant', _replyText()));
    });
  }

  void _finish({Object? error, bool stopped = false}) {
    if (!_streaming) {
      return; // onError dan onDone bisa sama-sama terpanggil; cukup satu kali
    }
    _chatSub = null;
    _replyRenderTimer?.cancel();
    _replyRenderTimer = null;
    _replyRenderPending = false;
    final prefix = _continuePrefix;
    final continuing = prefix != null;
    _continuePrefix = null;
    final fresh = _reply.toString(); // hanya teks baru dari giliran ini
    final partial = continuing ? joinContinuation(prefix, fresh) : fresh;
    final last = _lines.length - 1;
    if (last < 0) {
      _streaming = false;
      return;
    }
    setState(() {
      _streaming = false;
      if (continuing) {
        // _convo berakhir dengan [..., asisten(prefix), pengguna(kInstruksi)]: ganti keduanya dengan jawaban gabungan.
        if (_convo.length >= 2) _convo.removeRange(_convo.length - 2, _convo.length);
        if (error != null) {
          // Jawaban lama tetap utuh dan tetap bisa disambung lagi; galat tampil sebagai peringatan.
          _convo.add({'role': 'assistant', 'content': prefix});
          _lines[last] = ChatLine('assistant', prefix, cut: true);
          final shown = friendlyError(error);
          if (!_chatNotices.contains(shown)) _chatNotices.add(shown);
        } else if (fresh.trim().isEmpty) {
          _convo.add({'role': 'assistant', 'content': prefix});
          _lines[last] = ChatLine('assistant', prefix, cut: true);
          _chatNotices.add('Model tidak menambah teks. Coba Lanjutkan lagi atau kirim pesan baru.');
        } else {
          _convo.add({'role': 'assistant', 'content': partial});
          _lines[last] = ChatLine('assistant', stopped ? '$partial$kStoppedMarker' : partial);
        }
      } else if (error != null) {
        if (_convo.isNotEmpty) {
          _convo.removeLast(); // giliran yang gagal tidak ikut dikirim ulang
        }
        final shown = friendlyError(error);
        _lines[last] =
            ChatLine('error', partial.isEmpty ? shown : '$partial\n\n⚠ $shown');
      } else {
        if (partial.isNotEmpty) {
          _convo.add({'role': 'assistant', 'content': partial});
        }
        _lines[last] = ChatLine(
          'assistant',
          partial.isEmpty
              ? '(tidak ada jawaban)'
              : (stopped ? '$partial$kStoppedMarker' : partial),
        );
      }
    });
    // Jawaban yang tuntas tanpa dihentikan tetapi sebanyak batas token kemungkinan terpotong: tawarkan Lanjutkan.
    if (error == null && !stopped && fresh.trim().isNotEmpty) unawaited(_markIfCut(last, _tokCount));
    final t0 = _firstTokenAt, t1 = _lastTokenAt;
    if (error == null && t0 != null && t1 != null && _tokCount > 1) {
      final secs = t1.difference(t0).inMilliseconds / 1000;
      if (secs > 0.2) {
        setState(() => _statsLabel = '≈${((_tokCount - 1) / secs).toStringAsFixed(1)} token/dtk · $_tokCount token · ${secs.toStringAsFixed(1)} dtk');
      }
    }
    unawaited(_persistChat());
    if (error != null) {
      _log('ERROR', 'Chat gagal: $error');
    } else {
      _log('INFO', stopped ? 'Generate dihentikan' : 'Jawaban selesai');
    }
  }

  /// Bandingkan jumlah token jawaban dengan `maxTokens` di chat/params.json. Bila mencapai batas, jawaban
  /// kemungkinan terpotong, jadi gelembungnya diberi penanda agar tombol Lanjutkan muncul.
  Future<void> _markIfCut(int index, int tokens) async {
    try {
      final raw = await Bridge.read(_chatPath);
      final v = jsonDecode(raw);
      final max = v is Map && v['maxTokens'] is num ? (v['maxTokens'] as num).toInt() : 512;
      if (max <= 0 || tokens < max || !mounted) return;
      if (_streaming || index >= _lines.length || _lines[index].role != 'assistant') return;
      final l = _lines[index];
      setState(() => _lines[index] = ChatLine('assistant', l.text, cut: true));
    } catch (_) {
      // Tanpa params terbaca, tidak ada penanda; tombol Lanjutkan tetap muncul pada jawaban yang dihentikan.
    }
  }

  Future<void> _persistChat() {
    final snapshot = ChatHistory(
      lines: _lines
          .map((line) => {'role': line.role, 'text': line.text})
          .toList(growable: false),
      conversation: _convo
          .map((message) => Map<String, String>.from(message))
          .toList(growable: false),
    );
    _chatWriteQueue = _chatWriteQueue.then((_) async {
      try {
        await Bridge.saveChatHistory(snapshot);
      } catch (e) {
        _log('ERROR', 'Riwayat chat gagal disimpan: $e');
      }
    });
    return _chatWriteQueue;
  }

  // ---------- Dialog ----------

  /// Pengaturan engine, fitur, dan tema dibuka sebagai tab di Edit AI, bukan dialog.
  Future<void> _openEngine() async => _showTool('Engine');

  /// Panduan penggunaan fitur. Tombol "Buka" di tiap topik langsung membawa ke fiturnya.
  Future<void> _openPanduan() => showPanduan(
        context,
        onOpen: _openGuideTarget,
        onTutorial: () => showNeuroNTutorial(context),
      );

  void _openGuideTarget(String target) {
    if (!mounted) return;
    if (target == 'Beranda' || target == 'Chat' || target == 'Workspace') {
      _goTo(target);
    } else {
      _showTool(target);
    }
  }

  Future<void> _openFeatures() async => _showTool('Fitur');

  Future<void> _openThemePicker() async => _showTool('Tema');

  String get _activeModelPath {
    for (final m in _localModels) {
      if (m['active'] == true) return '${m['path'] ?? ''}';
    }
    return '';
  }

  /// "Model Saya" dibuka sebagai tab di editor Edit AI, bukan halaman terpisah.
  Future<void> _openModelLibrary() async => _showTool('Model Saya');

  /// Pindahkan fokus ke tab alat [id] (buka tabnya bila belum ada). Panggil di dalam setState.
  void _focusTool(String id) {
    _section = 'Workspace';
    if (!_toolTabs.contains(id)) _toolTabs.add(id);
    _activeTool = id;
  }

  /// Buka atau fokuskan tab alat [id] di editor Edit AI.
  void _showTool(String id) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _focusTool(id));
    if (id == 'Model Saya') _refreshLocalModels();
    if (id == 'Library') {
      _refreshDashboardData();
      _refreshEngine();
    }
  }

  /// Nama lama dari pemanggil yang sudah ada; sekarang semuanya membuka tab di editor yang sama.
  void _openWorkspace(String page) => _showTool(page);

  /// Buka tab Edit model langsung pada model [path] (kosong = pilih sendiri).
  void _openGgufEditor(String path) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _editModelPath = path;
      _focusTool('Edit model');
    });
  }

  /// Tutup tab alat. Bila yang ditutup sedang di depan, kembali ke tab file.
  void _closeTool(String id) {
    setState(() {
      _toolTabs.remove(id);
      if (_activeTool == id) _activeTool = null;
    });
    _refreshEngine();
    _refreshDashboardData();
  }

  /// Buka Copilot dengan jawaban chat tertentu sebagai contoh masalah, lalu minta saran perbaikan konfigurasi.
  void _fixFromChat(int index) {
    if (index < 0 || index >= _lines.length) return;
    var question = '';
    for (var i = index - 1; i >= 0; i--) {
      if (_lines[i].role == 'user') {
        question = _lines[i].text;
        break;
      }
    }
    final shortQ = question.length > 160 ? '${question.substring(0, 160)}…' : question;
    setState(() {
      _copilotSample = _lines[index].text;
      _copilotFocus = '';
      _copilotComplaint = shortQ.isEmpty ? '' : 'Jawaban tidak sesuai untuk pertanyaan: "$shortQ". Perbaiki pengaturan agar jawabannya lebih baik.';
      _focusTool('Copilot');
    });
  }

  bool get _needsModel => _dashboardEngine != null && _dashboardEngine!.modelPath.isEmpty;

  void _goTo(String section) {
    // Import Center sekarang bagian dari pohon Edit AI.
    switch (section) {
      case 'Import':
        _showTool('Impor');
        return;
      case 'Library':
        _showTool('Library');
        return;
      case 'Activity':
        _showTool('Activity');
        return;
    }
    setState(() => _section = section);
    if (section == 'Beranda') {
      _refreshDashboardData();
      _refreshEngine();
    }
  }

  Future<void> _showImportTargets() async {
    final target = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('Pilih tujuan import',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.memory_outlined, color: blue),
              title: const Text('Model lokal · GGUF'),
              subtitle: const Text('Pilih model untuk engine lokal'),
              onTap: () => Navigator.pop(ctx, 'Model lokal'),
            ),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined, color: purple),
              title: const Text('Knowledge / RAG'),
              subtitle: const Text('Tambahkan dokumen pengetahuan'),
              onTap: () => Navigator.pop(ctx, 'Data & RAG'),
            ),
            ListTile(
              leading: const Icon(Icons.table_chart_outlined, color: purple),
              title: const Text('Dataset training'),
              subtitle: const Text('Pilih, validasi, lalu siapkan dataset untuk training'),
              onTap: () => Navigator.pop(ctx, 'Latih'),
            ),
          ]),
        ),
      ),
    );
    if (target != null) _openWorkspace(target);
  }

  /// Simpan percakapan aktif ke arsip (bila ada isinya) agar bisa dibuka lagi dari Riwayat.
  Future<void> _archiveCurrent() async {
    final rows = _lines.map((l) => {'role': l.role, 'text': l.text}).toList();
    if (!rows.any((r) => r['role'] == 'user')) return;
    await ConversationStore.add(SavedConversation(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: conversationTitle(rows),
      updated: DateTime.now().millisecondsSinceEpoch,
      lines: rows,
      convo: List<Map<String, String>>.of(_convo),
    ));
  }

  Future<void> _newConversation() async {
    if (_streaming || _clearingChat) return;
    try {
      await _archiveCurrent();
    } catch (e) {
      _log('WARN', 'Percakapan tidak bisa diarsipkan: $e');
    }
    await _clearChat();
    if (mounted) toast('Percakapan baru dimulai. Yang lama ada di Riwayat.');
  }

  String _dateLabel(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> _openHistory() async {
    if (_streaming) return;
    var items = await ConversationStore.all();
    if (!mounted) return;
    final picked = await showModalBottomSheet<SavedConversation>(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .7),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                child: Row(children: [
                  const Expanded(child: Text('Riwayat percakapan', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                  if (items.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        await ConversationStore.clear();
                        setSheet(() => items = []);
                      },
                      child: const Text('Hapus semua'),
                    ),
                ]),
              ),
              if (items.isEmpty)
                const Padding(padding: EdgeInsets.all(28), child: Text('Belum ada percakapan tersimpan. Percakapan lama muncul di sini saat Anda memulai percakapan baru.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)))
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: items.length,
                    itemBuilder: (_, i) {
                      final c = items[i];
                      return ListTile(
                        title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        subtitle: Text('${_dateLabel(c.updated)} · ${c.lines.where((l) => l['role'] == 'user').length} pesan', style: const TextStyle(fontSize: 11, color: muted)),
                        trailing: IconButton(
                          tooltip: 'Hapus',
                          icon: const Icon(Icons.delete_outline, size: 19, color: muted),
                          onPressed: () async {
                            await ConversationStore.remove(c.id);
                            setSheet(() => items = items.where((e) => e.id != c.id).toList());
                          },
                        ),
                        onTap: () => Navigator.pop(ctx, c),
                      );
                    },
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    try {
      await _archiveCurrent();
      await ConversationStore.remove(picked.id);
    } catch (e) {
      _log('WARN', 'Arsip percakapan gagal: $e');
    }
    setState(() {
      _lines
        ..clear()
        ..addAll(picked.lines.map((r) => ChatLine(r['role'] ?? 'assistant', r['text'] ?? '')));
      _convo
        ..clear()
        ..addAll(picked.convo);
      _statsLabel = null;
    });
    unawaited(_persistChat());
  }

  Future<void> _clearChat() async {
    if (_streaming || _clearingChat) return;
    setState(() => _clearingChat = true);
    try {
      await _chatWriteQueue;
      await Bridge.clearChatHistory();
      if (!mounted) return;
      setState(() {
        _lines.clear();
        _convo.clear();
        _chatNotices.clear();
        _clearingChat = false;
      });
      _log('INFO', 'Percakapan aktif dibersihkan');
    } catch (e) {
      if (mounted) setState(() => _clearingChat = false);
      _log('ERROR', 'Gagal membersihkan percakapan: $e');
      toast('Percakapan baru tidak berhasil dimulai');
    }
  }

  /// Buka/tutup pohon file di sisi kiri editor.
  void _toggleSidebar() => setState(() => _sidebarOpen = !_sidebarShown);

  /// Isi satu tab alat. Tiap halaman diberi Key supaya statusnya (form, unduhan, polling)
  /// tetap hidup saat berpindah tab, dan tidak tertukar saat tab di tengah ditutup.
  Widget _toolPage(String id) {
    switch (id) {
      case 'Model Saya':
        return ModelLibraryPage(
          key: const ValueKey('tool_Model Saya'),
          embedded: true,
          onUse: (path) async {
            final ok = await _selectChatModel(path);
            if (ok && mounted) _goTo('Chat');
            return ok;
          },
          onEdit: _openGgufEditor,
          onOpenHub: () => _showTool('Model Hub'),
          onLog: _log,
        );
      case 'Engine':
        return const EngineSettingsPanel(key: ValueKey('tool_Engine'));
      case 'Fitur':
        return FeaturesPanel(
          key: const ValueKey('tool_Fitur'),
          onLog: _log,
          onOpenPrivacy: () => _showTool('Edit privasi'),
        );
      case 'Tema':
        return ThemePanel(key: const ValueKey('tool_Tema'), current: widget.themePreset, onChanged: widget.onThemeChanged);
      case 'Activity':
        return ActivityPage(key: const ValueKey('tool_Activity'), logs: List<String>.of(_logs));
      case 'Library':
        return LibraryPage(
          key: const ValueKey('tool_Library'),
          engine: _dashboardEngine,
          knowledgeFiles: _knowledgeFiles,
          chunkCount: _knowledgeChunks,
          onImport: () => _showTool('Impor'),
          onModelSettings: () => _showTool('Model lokal'),
          onKnowledgeSettings: () => _showTool('Data & RAG'),
          onEditModel: () => _openGgufEditor(_dashboardEngine?.modelPath ?? ''),
        );
      case 'Impor':
        return ImportCenterPage(
          key: const ValueKey('tool_Impor'),
          onModelHub: () => _showTool('Model Hub'),
          onDevice: _showImportTargets,
          onHuggingFace: () => _showTool('Hugging Face'),
          onLibrary: () => _goTo('Library'),
        );
    }
    final key = switch (id) {
      'Copilot' => 'tool_Copilot_${_copilotSample.hashCode}_${_copilotComplaint.hashCode}_$_copilotFocus',
      'Model Hub' => 'tool_Model Hub_$_hubAutoStart',
      'Edit model' => 'tool_Edit model_$_editModelPath',
      _ => 'tool_$id',
    };
    return FeatureWorkspace(
      key: ValueKey(key),
      embedded: true,
      hubAutoStartRepo: _hubAutoStart,
      initialModelPath: _editModelPath,
      onEditModel: _openGgufEditor,
      onGoSection: _goTo,
      onGuardrailChanged: _refreshEngine,
      page: id,
      initialComplaint: _copilotComplaint,
      initialSample: _copilotSample,
      initialFocus: _copilotFocus,
      onOpenChat: () {
        _refreshEngine();
        _goTo('Chat');
      },
      onOpenPage: _showTool,
      onLog: _log,
      onBack: () => _closeTool(id),
    );
  }

  /// Satu bar aksi: pohon file · nama file/alat · Simpan (hanya bila ada perubahan) · satu menu ⋮ (termasuk AI dan Alat).
  Widget _actionBar(bool sidebarOpen, int problemCount) {
    final tool = _activeTool;
    final path = tool == null ? _active : null;
    final dirty = tool == null && _dirtyActive;
    final folder = path != null && path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : 'Project';
    return Container(
      height: 48,
      color: panel,
      padding: const EdgeInsets.only(left: 2, right: 4),
      child: Row(children: [
        IconButton(
          tooltip: sidebarOpen ? 'Tutup pohon file' : 'Buka pohon file',
          onPressed: _toggleSidebar,
          icon: Icon(sidebarOpen ? Icons.menu_open : Icons.menu, color: blue),
        ),
        Expanded(
          child: tool != null
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(toolLabel(tool),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    const Text('Alat AI', style: TextStyle(color: muted, fontSize: 10)),
                  ],
                )
              : path == null
              ? const Text('Edit AI', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700))
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(path.split('/').last,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                      ),
                      if (dirty) ...[
                        const SizedBox(width: 6),
                        const Icon(Icons.circle, size: 8, color: amber),
                      ],
                    ]),
                    Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 10)),
                  ],
                ),
        ),
        if (dirty)
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined, size: 16),
            label: const Text('Simpan', style: TextStyle(fontSize: 12)),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        IconButton(
          tooltip: 'Menu',
          onPressed: () => showEditorMenuSheet(context, title: 'Menu editor', menus: _editorMenus(problemCount: problemCount)),
          icon: const Icon(Icons.more_vert, color: muted),
        ),
      ]),
    );
  }

  /// Semua aksi AI di satu tempat (tombol AI).
  List<EditorMenuEntry> _aiEntries() {
    final has = _active != null;
    const sep = EditorMenuSeparator();
    return [
      EditorMenuItem('Minta Copilot periksa berkas ini', icon: Icons.auto_awesome_outlined, onTap: has ? _askCopilotAboutFile : null),
      EditorMenuItem('Isi dari model lokal', icon: Icons.memory_outlined, onTap: canFillFromModel(_active) ? _fillFromLocalModel : null),
      EditorMenuItem('Baca model lokal (rinci)', icon: Icons.manage_search_rounded, onTap: _showLocalModelDetail),
      sep,
      EditorMenuItem('Buka Copilot', icon: Icons.smart_toy_outlined, onTap: () => _showTool('Copilot')),
      EditorMenuItem('Parameter chat (Inspektur)', icon: Icons.tune_rounded, onTap: _openChatInspector),
      EditorMenuItem('Edit model (GGUF)', icon: Icons.edit_note_outlined, onTap: () => _showTool('Edit model')),
      EditorMenuItem('Model Hub', icon: Icons.cloud_download_outlined, onTap: () => _showTool('Model Hub')),
    ];
  }

  // ---------- Tampilan ----------

  int get _pageIndex => switch (_section) {
        'Beranda' => 0,
        'Chat' => 1,
        'Workspace' => 2,
        _ => 0,
      };

  int get _navigationIndex => _pageIndex;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          // Di Edit AI header aplikasi disembunyikan agar ruang editor penuh; pengaturan ada di pohon file.
          if (_section != 'Workspace') _header(),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(begin: const Offset(.025, 0), end: Offset.zero).animate(animation),
                  child: child,
                ),
              ),
              child: KeyedSubtree(
                key: ValueKey(_pageIndex),
                child: IndexedStack(
                  index: _pageIndex,
                  children: [
                    _dashboardPage(),
                    _chatPage(),
                    _workspaceEditorPage(),
                  ],
                ),
              ),
            ),
          ),
        ]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _navigationIndex,
        onDestinationSelected: (index) => _goTo(const [
          'Beranda',
          'Chat',
          'Workspace',
        ][index]),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Beranda'),
          NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline),
              selectedIcon: Icon(Icons.chat_bubble),
              label: 'Chat'),
          NavigationDestination(
              icon: Icon(Icons.edit_note_outlined),
              selectedIcon: Icon(Icons.edit_note),
              label: 'Edit AI'),
        ],
      ),
    );
  }

  Widget _dashboardPage() => DashboardPage(
        engineStatus: _engineStatus,
        ragEnabled: _ragEnabled,
        documentCount: _knowledgeFiles.length,
        chunkCount: _knowledgeChunks,
        recentLogs: _logs.reversed.take(3).toList(),
        onChat: () => _goTo('Chat'),
        onImport: () => _goTo('Import'),
        onLibrary: () => _goTo('Library'),
        onSettings: _openEngine,
        onWorkspace: () => _goTo('Workspace'),
        onActivity: () => _goTo('Activity'),
      );

  Widget _chatPage() => Column(children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 13, 10, 12),
          decoration: const BoxDecoration(
              color: panel,
              border: Border(bottom: BorderSide(color: line))),
          child: Row(children: [
            const Icon(Icons.circle, size: 8, color: blue),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Text('Percakapan',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                Text(_engineStatus,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 10)),
              ]),
            ),
            IconButton(
              tooltip: 'Panduan penggunaan',
              onPressed: _openPanduan,
              icon: const Icon(Icons.help_outline_rounded, size: 19),
            ),
            IconButton(
              tooltip: 'Atur engine',
              onPressed: _openEngine,
              icon: const Icon(Icons.tune, size: 19),
            ),
            IconButton(
              tooltip: 'Riwayat percakapan',
              onPressed: _streaming ? null : _openHistory,
              icon: const Icon(Icons.history, size: 19),
            ),
            IconButton(
              tooltip: 'Percakapan baru',
              onPressed: _streaming || _clearingChat ? null : _newConversation,
              icon: const Icon(Icons.add_comment_outlined, size: 19),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
          child: Row(children: [
            const Icon(Icons.swap_horiz, size: 16, color: muted),
            const SizedBox(width: 6),
            const Text('Model Chat', style: TextStyle(fontSize: 11, color: muted)),
            const SizedBox(width: 8),
            Expanded(
              child: ModelSelector(
                models: _localModels,
                busy: _modelBusy,
                locked: _streaming,
                onSelect: _selectChatModel,
                onRefresh: _refreshLocalModels,
                onManage: _openModelLibrary,
              ),
            ),
            const SizedBox(width: 6),
            PersonaButton(
              active: _persona,
              custom: _customPersonas,
              locked: _streaming,
              onSelect: _selectPersona,
              onSave: _savePersona,
              onDelete: _deletePersona,
            ),
            if (_activeModelPath.isNotEmpty) ...[
              const SizedBox(width: 6),
              AccuracyButton(path: _activeModelPath, locked: _streaming || _modelBusy, onLog: _log),
            ],
          ]),
        ),
        Expanded(
          child: ChatPane(
            lines: _lines,
            streaming: _streaming,
            input: _chatInput,
            onSend: _send,
            onStop: _stop,
            onFix: _streaming ? null : _fixFromChat,
            statsLabel: _statsLabel,
            notices: _chatNotices,
            flowStep: _needsModel ? 0 : 3,
            suggestions: _needsModel
                ? const {}
                : const {
                    'Ringkas teks': 'Ringkas teks berikut dalam 5 poin:\n',
                    'Jelaskan sederhana': 'Jelaskan dengan bahasa sederhana: ',
                    'Bantu kode': 'Bantu saya menulis dan memperbaiki kode ini:\n',
                  },
            onEdit: _streaming ? null : _editMessage,
            onRegenerate: _streaming ? null : _regenerate,
            onContinue: _streaming ? null : _continueReply,
            emptyAction: _needsModel
                ? FilledButton.icon(
                    onPressed: () => _openWorkspace('Model Hub'),
                    icon: const Icon(Icons.download, size: 16),
                    label: const Text('Unduh model di Model Hub'),
                    style: FilledButton.styleFrom(backgroundColor: blue),
                  )
                : null,
            hint: _needsModel
                ? 'Belum ada model aktif. Unduh model GGUF dari Model Hub atau impor lewat menu Import.'
                : 'Mulai percakapan dengan mengirim pesan.',
          ),
        ),
      ]);

  Widget _activityBar(int problemCount) => ActivityBar(
        items: [
          ActivityBarItem(icon: Icons.folder_copy_outlined, tooltip: 'Explorer', selected: _sidebarShown, onTap: _toggleSidebar),
          ActivityBarItem(
            icon: Icons.search_rounded,
            tooltip: 'Cari dan ganti',
            selected: _findOpen,
            onTap: _active == null ? _toggleSidebar : () => setState(() => _findOpen = !_findOpen),
          ),
          ActivityBarItem(
            icon: Icons.error_outline_rounded,
            tooltip: 'Masalah',
            selected: _problemsOpen,
            badge: problemCount,
            onTap: _active == null ? _toggleSidebar : () => setState(() => _problemsOpen = !_problemsOpen),
          ),
          ActivityBarItem(
            icon: Icons.auto_awesome_outlined,
            tooltip: 'Panel AI',
            selected: _aiPanelOpen,
            onTap: () => setState(() => _aiPanelOpen = !_aiPanelOpen),
          ),
        ],
        bottomItems: [
          ActivityBarItem(icon: Icons.terminal_rounded, tooltip: 'Palet perintah', onTap: _openPalette),
          ActivityBarItem(icon: Icons.settings_outlined, tooltip: 'Pengaturan engine', onTap: _openEngine),
        ],
      );

  Widget _aiPanel() => AiSidePanel(
        entries: _aiEntries(),
        modelName: _localModels.where((m) => m['active'] == true).map(ModelSelector.modelName).firstOrNull ?? '',
        onClose: () => setState(() => _aiPanelOpen = false),
        onModels: _openModelLibrary,
        modelSelector: ModelSelector(
          models: _localModels,
          busy: _modelBusy,
          locked: _streaming,
          onSelect: _selectChatModel,
          onRefresh: _refreshLocalModels,
          onManage: _openModelLibrary,
        ),
        onNewChat: _newChatConfirm,
        onCopyChat: _copyChat,
        chatHeader: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _editor,
          builder: (_, v, __) {
            final sel = v.selection;
            return FileQuickActions(
              fileName: _active?.split('/').last,
              busy: _streaming || _modelBusy,
              onTask: _askAboutFile,
              selectionChars: sel.isValid && !sel.isCollapsed ? sel.end - sel.start : 0,
              onSelectionTask: _askAboutSelection,
            );
          },
        ),
        chat: ChatPane(
          lines: _lines,
          streaming: _streaming,
          input: _chatInput,
          onSend: _send,
          onStop: _stop,
          onFix: _streaming ? null : _fixFromChat,
          statsLabel: _statsLabel,
          notices: _chatNotices,
          flowStep: null,
          onApplyCode: _active == null ? null : _applyCodeFromChat,
          onEdit: _streaming ? null : _editMessage,
          onRegenerate: _streaming ? null : _regenerate,
            onContinue: _streaming ? null : _continueReply,
          emptyAction: _needsModel
              ? FilledButton.icon(
                  onPressed: () => _openWorkspace('Model Hub'),
                  icon: const Icon(Icons.download, size: 16),
                  label: const Text('Unduh model di Model Hub'),
                )
              : null,
          hint: _needsModel
              ? 'Belum ada model aktif. Unduh model di Model Hub, lalu pilih di atas.'
              : 'Tanya soal berkas yang sedang dibuka atau model Anda.',
        ),
      );

  Widget _workspaceEditorPage() {
    final probs = _active == null || _activeTool != null ? const <Problem>[] : analyze(_active, _text);
    return CallbackShortcuts(
      bindings: _editorShortcuts,
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 720;
        final open = _sidebarOpen ?? (wide || _active == null);
        _sidebarShown = open;
        final tree = FileTreeSidebar(
          paths: _paths,
          active: _active,
          isDirty: _isDirty,
          onOpen: (p) async {
            await _open(p);
            if (!wide && mounted) setState(() => _sidebarOpen = false);
          },
          onClose: () => setState(() => _sidebarOpen = false),
          // Alat AI (latih, tensor, tokenizer, ...) ada di pohon yang sama dan terbuka sebagai tab.
          toolGroups: kToolGroups,
          activeTool: _activeTool,
          openTools: _toolTabs.toSet(),
          onOpenTool: (id) {
            _showTool(id);
            if (!wide && mounted) setState(() => _sidebarOpen = false);
          },
        );
        final editor = Column(children: [
          _actionBar(open, probs.length),
          _tabStrip(),
          _breadcrumbs(),
          if (_findOpen && _mode == 'Kode' && _activeTool == null) _findBar(),
          Expanded(child: _mainArea()),
          if (_problemsOpen && _active != null && _activeTool == null)
            ProblemsPanel(
              problems: probs,
              onJump: _jumpTo,
              onClose: () => setState(() => _problemsOpen = false),
            ),
          _statusBar(probs),
        ]);
        if (wide) {
          // Layar lebar: pohon file di samping editor, seperti VS Code.
          return Row(children: [
            _activityBar(probs.length),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: open ? 240 : 0,
              child: ClipRect(
                child: OverflowBox(alignment: Alignment.centerLeft, minWidth: 240, maxWidth: 240, child: tree),
              ),
            ),
            FoldHandle(side: FoldSide.left, open: open, onTap: _toggleSidebar),
            Expanded(child: editor),
            FoldHandle(side: FoldSide.right, open: _aiPanelOpen, onTap: () => setState(() => _aiPanelOpen = !_aiPanelOpen)),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: _aiPanelOpen ? 340 : 0,
              child: ClipRect(
                child: OverflowBox(alignment: Alignment.centerRight, minWidth: 340, maxWidth: 340, child: _aiPanel()),
              ),
            ),
          ]);
        }
        // Layar sempit: pohon file meluncur dari kiri di atas editor.
        final w = c.maxWidth * .82 > 280 ? 280.0 : c.maxWidth * .82;
        return Row(children: [
          _activityBar(probs.length),
          Expanded(child: Stack(clipBehavior: Clip.hardEdge, children: [
          Positioned.fill(child: editor),
          if (!open)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 14,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) > 150) setState(() => _sidebarOpen = true);
                },
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !open,
              child: GestureDetector(
                onTap: () => setState(() => _sidebarOpen = false),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: open ? 1 : 0,
                  child: const ColoredBox(color: Color(0x88000000)),
                ),
              ),
            ),
          ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            left: open ? 0 : -w,
            top: 0,
            bottom: 0,
            width: w,
            child: IgnorePointer(ignoring: !open, child: Material(elevation: 12, color: vsSideBarBg, child: tree)),
          ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_aiPanelOpen,
              child: GestureDetector(
                onTap: () => setState(() => _aiPanelOpen = false),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: _aiPanelOpen ? 1 : 0,
                  child: const ColoredBox(color: Color(0x88000000)),
                ),
              ),
            ),
          ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            right: _aiPanelOpen ? 0 : -w,
            top: 0,
            bottom: 0,
            width: w,
            child: IgnorePointer(ignoring: !_aiPanelOpen, child: Material(elevation: 12, color: vsSideBarBg, child: _aiPanel())),
          ),
          // Tab lipat di tepi layar: tampil hanya saat panel tertutup.
          if (!open)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Center(child: SizedBox(height: 64, child: FoldHandle(side: FoldSide.left, open: false, onTap: _toggleSidebar))),
            ),
          if (!_aiPanelOpen)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: Center(
                child: SizedBox(
                  height: 64,
                  child: FoldHandle(side: FoldSide.right, open: false, onTap: () => setState(() => _aiPanelOpen = true)),
                ),
              ),
            ),
        ])),
        ]);
      }),
    );
  }

  Widget _header() => Container(
        height: 62,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        color: panel,
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(11)),
            child: Image.asset('assets/images/neuron_mark.png',
                fit: BoxFit.contain, semanticLabel: 'Logo NeuroN Engine'),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('NeuroN Engine',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                Row(children: [
                  Icon(Icons.circle,
                      size: 6,
                      color: _engineStatus.startsWith('Lokal ·')
                          ? green
                          : muted),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      _engineStatus,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 10),
                    ),
                  ),
                ]),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Panduan penggunaan',
            onPressed: _openPanduan,
            icon: const Icon(Icons.help_outline_rounded, color: muted),
          ),
          IconButton(
            tooltip: 'Pengaturan engine',
            onPressed: _openEngine,
            icon: const Icon(Icons.settings_outlined, color: muted),
          ),
        ]),
      );

  /// Tab berkas yang sedang terbuka: titik kuning = belum disimpan, x = tutup.
  Widget _breadcrumbs() {
    final path = _active;
    if (path == null || _activeTool != null) return const SizedBox.shrink();
    final parts = path.split('/').where((e) => e.isNotEmpty).toList();
    return Container(
      height: 24,
      width: double.infinity,
      color: vsEditorBg,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < parts.length; i++) ...[
            if (i > 0) const Icon(Icons.chevron_right, size: 14, color: vsIconIdle),
            Text(parts[i],
                style: TextStyle(fontSize: 11, color: i == parts.length - 1 ? Colors.white : vsIconIdle)),
          ],
        ]),
      ),
    );
  }

  /// Tab editor: berkas dan alat AI dalam satu baris tab. Titik kuning = file belum disimpan, x = tutup.
  Widget _tabStrip() {
    if (_hist.isEmpty && _toolTabs.isEmpty) return const SizedBox.shrink();
    Widget tab({
      required IconData icon,
      required String label,
      required String tooltip,
      required bool active,
      required bool dirty,
      required VoidCallback onTap,
      required VoidCallback onClose,
    }) =>
        InkWell(
          onTap: active ? null : onTap,
          child: Container(
            padding: const EdgeInsets.only(left: 10, right: 2),
            decoration: BoxDecoration(
              color: active ? vsEditorBg : vsTabInactiveBg,
              border: Border(
                top: BorderSide(color: active ? vsStatusBarBg : Colors.transparent, width: 2),
                right: const BorderSide(color: vsBorder),
              ),
            ),
            child: Row(children: [
              Icon(icon, size: 13, color: active ? blue : muted),
              const SizedBox(width: 6),
              Tooltip(
                message: tooltip,
                child: Text(label,
                    style: TextStyle(fontSize: 11.5, fontWeight: active ? FontWeight.w600 : FontWeight.w400, color: active ? Colors.white : muted)),
              ),
              const SizedBox(width: 4),
              if (dirty) const Icon(Icons.circle, size: 8, color: amber) else const SizedBox(width: 8),
              IconButton(
                tooltip: 'Tutup tab',
                visualDensity: VisualDensity.compact,
                iconSize: 14,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
            ]),
          ),
        );
    return Container(
      height: 36,
      color: vsTabInactiveBg,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final path in _hist.keys.toList())
            tab(
              icon: fileIconFor(path),
              label: path.split('/').last,
              tooltip: path,
              active: _activeTool == null && path == _active,
              dirty: _isDirty(path),
              onTap: () => _open(path),
              onClose: () => _closeTab(path),
            ),
          for (final id in _toolTabs)
            tab(
              icon: toolById(id)?.icon ?? Icons.build_outlined,
              label: toolLabel(id),
              tooltip: toolById(id)?.hint ?? id,
              active: _activeTool == id,
              dirty: false,
              onTap: () => _showTool(id),
              onClose: () => _closeTool(id),
            ),
        ],
      ),
    );
  }

  Future<void> _closeTab(String path) async {
    if (_isDirty(path)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Tutup tanpa menyimpan?'),
          content: Text('${path.split('/').last} punya perubahan yang belum disimpan.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tutup')),
          ],
        ),
      );
      if (ok != true) return;
    }
    final keys = _hist.keys.toList();
    final i = keys.indexOf(path);
    _hist.remove(path);
    _saved.remove(path);
    _drafts.remove(path);
    if (path == _active) {
      final rest = _hist.keys.toList();
      if (rest.isEmpty) {
        setState(() => _active = null);
        _editor.value = TextEditingValue.empty;
      } else {
        await _open(rest[i.clamp(0, rest.length - 1)]);
      }
    } else {
      setState(() {});
    }
    _persistTabs();
  }

  /// Lompat kursor ke baris:kolom (dari panel Masalah).
  void _jumpTo(Problem p) {
    final off = offsetOf(_editor.text, p.line, p.column);
    _editor.selection = TextSelection.collapsed(offset: off);
  }

  void _openPalette() {
    final editing = _canEditText;
    showCommandPalette(context, [
      PaletteCommand('Simpan', Icons.save_outlined, _save, hint: 'Simpan berkas aktif', enabled: _dirtyActive),
      PaletteCommand('Simpan semua', Icons.save_as_outlined, _saveAll, hint: 'Simpan semua tab yang berubah', enabled: _dirtyPaths.isNotEmpty),
      PaletteCommand('Kembalikan ke versi tersimpan', Icons.restore, _revertFile, hint: 'Bisa dibatalkan dengan Undo', enabled: _dirtyActive),
      PaletteCommand('Rapikan JSON', Icons.auto_fix_high_rounded, _format, enabled: editing && _activeIsJson),
      PaletteCommand('Cari dan ganti', Icons.search_rounded, () => setState(() => _findOpen = !_findOpen), enabled: editing),
      PaletteCommand('Ke baris…', Icons.format_list_numbered, _goToLine, enabled: editing),
      PaletteCommand('Masalah berikutnya', Icons.arrow_downward_rounded, () => _stepProblem(1), enabled: _active != null),
      PaletteCommand('Masalah sebelumnya', Icons.arrow_upward_rounded, () => _stepProblem(-1), enabled: _active != null),
      PaletteCommand('Isi dari model lokal', Icons.memory_outlined, _fillFromLocalModel, enabled: canFillFromModel(_active)),
      PaletteCommand('Baca model lokal (rinci)', Icons.manage_search_rounded, _showLocalModelDetail, hint: 'Metadata, RoPE, token khusus, tensor, integritas'),
      PaletteCommand('Minta Copilot periksa berkas ini', Icons.auto_awesome_outlined, _askCopilotAboutFile,
          hint: 'Buka Copilot dengan berkas aktif sebagai bahan', enabled: _active != null),
      PaletteCommand('Tampilkan/sembunyikan Masalah', Icons.error_outline, () => setState(() => _problemsOpen = !_problemsOpen), enabled: _active != null),
      PaletteCommand('Buka file…', Icons.folder_copy_outlined, _toggleSidebar),
      PaletteCommand('Tutup tab', Icons.close, () => _closeTab(_active!), enabled: _active != null),
      PaletteCommand('Undo', Icons.undo_rounded, _undo, enabled: _h?.canUndo ?? false),
      PaletteCommand('Redo', Icons.redo_rounded, _redo, enabled: _h?.canRedo ?? false),
      // Semua alat AI dari pohon file, bisa dibuka dengan mengetik namanya.
      for (final t in kAllTools) PaletteCommand('Buka: ${t.label}', t.icon, () => _showTool(t.id), hint: t.hint),
      PaletteCommand('Panduan penggunaan', Icons.help_outline_rounded, _openPanduan, hint: 'Cara memakai semua fitur'),
      PaletteCommand('Pintasan keyboard', Icons.keyboard_outlined, _showShortcuts),
    ]);
  }

  // ---------- Menu Edit AI (Berkas, Edit, Tampilan, Buka, AI, Bantuan) ----------

  bool get _canEditText => _mode == 'Kode' && _active != null && _activeTool == null;
  List<String> get _dirtyPaths => _hist.keys.where(_isDirty).toList();

  /// Pintasan untuk keyboard fisik. Ctrl+Z/Y/X/C/V/A tidak dipasang di sini karena sudah ditangani TextField.
  Map<ShortcutActivator, VoidCallback> get _editorShortcuts => <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (_dirtyActive) _save();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true): () {
          if (_dirtyPaths.isNotEmpty) _saveAll();
        },
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _toggleSidebar,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          if (_canEditText) setState(() => _findOpen = !_findOpen);
        },
        const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true): _openPalette,
        const SingleActivator(LogicalKeyboardKey.keyG, control: true): _goToLine,
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () {
          final p = _active;
          if (p != null) _closeTab(p);
        },
        const SingleActivator(LogicalKeyboardKey.keyM, control: true, shift: true): () {
          if (_active != null) setState(() => _problemsOpen = !_problemsOpen);
        },
        const SingleActivator(LogicalKeyboardKey.f8): () => _stepProblem(1),
        const SingleActivator(LogicalKeyboardKey.f8, shift: true): () => _stepProblem(-1),
        const SingleActivator(LogicalKeyboardKey.keyF, shift: true, alt: true): () {
          if (_canEditText && _activeIsJson) _format();
        },
      };

  List<EditorMenu> _editorMenus({int problemCount = 0}) {
    final has = _active != null;
    final editing = _canEditText;
    final tabs = _hist.keys.toList();
    final hasProblems = has && problemCount > 0;
    const sep = EditorMenuSeparator();
    return [
      EditorMenu('Berkas', [
        EditorMenuItem('Buka file…', icon: Icons.folder_copy_outlined, shortcut: 'Ctrl+O', onTap: _toggleSidebar),
        sep,
        EditorMenuItem('Simpan', icon: Icons.save_outlined, shortcut: 'Ctrl+S', onTap: _dirtyActive ? _save : null),
        EditorMenuItem('Simpan semua', icon: Icons.save_as_outlined, shortcut: 'Ctrl+Shift+S', onTap: _dirtyPaths.isNotEmpty ? _saveAll : null),
        EditorMenuItem('Kembalikan ke versi tersimpan', icon: Icons.restore, onTap: _dirtyActive ? _revertFile : null),
        sep,
        EditorMenuItem('Salin path berkas', icon: Icons.link, onTap: has ? _copyPath : null),
        sep,
        EditorMenuItem('Tutup tab', icon: Icons.close, shortcut: 'Ctrl+W', onTap: has ? () => _closeTab(_active!) : null),
        EditorMenuItem('Tutup tab lain', icon: Icons.tab_unselected, onTap: has && tabs.length > 1 ? () => _closeTabs(tabs.where((p) => p != _active).toList()) : null),
        EditorMenuItem('Tutup semua tab', icon: Icons.clear_all, onTap: tabs.isNotEmpty ? () => _closeTabs(tabs) : null),
      ]),
      EditorMenu('Edit', [
        EditorMenuItem('Undo', icon: Icons.undo_rounded, onTap: (_h?.canUndo ?? false) ? _undo : null),
        EditorMenuItem('Redo', icon: Icons.redo_rounded, onTap: (_h?.canRedo ?? false) ? _redo : null),
        sep,
        EditorMenuItem('Potong', icon: Icons.content_cut, shortcut: 'Ctrl+X', onTap: editing ? () => _copySelection(cut: true) : null),
        EditorMenuItem('Salin', icon: Icons.content_copy, shortcut: 'Ctrl+C', onTap: editing ? _copySelection : null),
        EditorMenuItem('Tempel', icon: Icons.content_paste, shortcut: 'Ctrl+V', onTap: editing ? _paste : null),
        EditorMenuItem('Pilih semua', icon: Icons.select_all, shortcut: 'Ctrl+A', onTap: editing ? _selectAll : null),
        sep,
        EditorMenuItem('Cari dan ganti', icon: Icons.search_rounded, shortcut: 'Ctrl+F', onTap: editing ? () => setState(() => _findOpen = !_findOpen) : null),
        EditorMenuItem('Rapikan JSON', icon: Icons.auto_fix_high_rounded, shortcut: 'Shift+Alt+F', onTap: editing && _activeIsJson ? _format : null),
      ]),
      EditorMenu('Tampilan', [
        EditorMenuItem('Palet perintah…', icon: Icons.terminal_rounded, shortcut: 'Ctrl+Shift+P', onTap: _openPalette),
        sep,
        EditorMenuItem('Masalah', checked: _problemsOpen, shortcut: 'Ctrl+Shift+M', onTap: has ? () => setState(() => _problemsOpen = !_problemsOpen) : null),
        if (_active == _chatPath) ...[
          EditorMenuItem('Mode Kode', checked: _mode == 'Kode', onTap: () => _setMode('Kode')),
          EditorMenuItem('Mode Inspektur', checked: _mode == 'Inspektur', onTap: () => _setMode('Inspektur')),
        ],
      ]),
      EditorMenu('Buka', [
        EditorMenuItem('Ke baris…', icon: Icons.format_list_numbered, shortcut: 'Ctrl+G', onTap: editing ? _goToLine : null),
        sep,
        EditorMenuItem('Masalah berikutnya', icon: Icons.arrow_downward_rounded, shortcut: 'F8', onTap: hasProblems ? () => _stepProblem(1) : null),
        EditorMenuItem('Masalah sebelumnya', icon: Icons.arrow_upward_rounded, shortcut: 'Shift+F8', onTap: hasProblems ? () => _stepProblem(-1) : null),
        sep,
        EditorMenuItem('Tab berikutnya', icon: Icons.keyboard_arrow_right, onTap: tabs.length > 1 ? () => _stepTab(1) : null),
        EditorMenuItem('Tab sebelumnya', icon: Icons.keyboard_arrow_left, onTap: tabs.length > 1 ? () => _stepTab(-1) : null),
        sep,
        EditorMenuItem('Ke Chat', icon: Icons.chat_bubble_outline, onTap: () => _goTo('Chat')),
      ]),
      EditorMenu('AI', _aiEntries()),
      EditorMenu('Alat', [
        for (final t in kAllTools) EditorMenuItem(t.label, icon: t.icon, onTap: () => _showTool(t.id)),
      ]),
      EditorMenu('Bantuan', [
        EditorMenuItem('Alur Edit AI', icon: Icons.timeline, onTap: _showFlowHelp),
        EditorMenuItem('Pintasan keyboard', icon: Icons.keyboard_outlined, onTap: _showShortcuts),
        sep,
        EditorMenuItem('Panduan penggunaan', icon: Icons.help_outline_rounded, onTap: _openPanduan),
        EditorMenuItem('Tutorial', icon: Icons.school_outlined, onTap: () => showNeuroNTutorial(context)),
        EditorMenuItem('Tentang NeuroN', icon: Icons.info_outline, onTap: () => showAboutNeuroN(context)),
      ]),
    ];
  }

  void _setMode(String mode) => setState(() {
        _mode = mode;
        if (mode == 'Inspektur') _findOpen = false;
      });

  /// Buka chat/params.json langsung dalam mode Inspektur.
  Future<void> _openChatInspector() async {
    await _open(_chatPath);
    if (!mounted || _active != _chatPath) return;
    _setMode('Inspektur');
  }

  /// Simpan semua tab yang berubah. Berkas aktif lewat [_save]; berkas lain ditulis dari riwayatnya.
  Future<void> _saveAll() async {
    final dirty = _dirtyPaths;
    if (dirty.isEmpty) return;
    var saved = 0;
    final failed = <String>[];
    var apiTouched = false;
    for (final path in dirty) {
      if (path == _active) {
        await _save();
        if (_isDirty(path)) {
          failed.add(path);
        } else {
          saved++;
        }
        continue;
      }
      final text = _hist[path]?.current;
      if (text == null) continue;
      try {
        final warning = await Bridge.write(path, text);
        if (!mounted) return;
        if (warning != null) _log('WARN', warning);
        if (path == 'engine/api.json') {
          // Kunci API pindah ke penyimpanan terenkripsi; baca ulang agar editor tidak memegang kunci.
          final fresh = await Bridge.read(path);
          _hist[path] = EditHistory(fresh);
          _saved[path] = fresh;
          apiTouched = true;
        } else {
          _saved[path] = text;
        }
        _drafts.remove(path);
        _log('INFO', 'Tersimpan: $path');
        saved++;
      } catch (e) {
        final msg = e is PlatformException ? (e.message ?? e.code) : '$e';
        _log('ERROR', 'Gagal menyimpan $path: $msg');
        failed.add(path);
      }
    }
    if (!mounted) return;
    setState(() {});
    if (apiTouched) await _refreshEngine();
    toast(failed.isEmpty
        ? '$saved berkas tersimpan'
        : '$saved tersimpan, ${failed.length} gagal: ${failed.map((p) => p.split('/').last).join(', ')}');
  }

  /// Kembalikan isi berkas aktif ke versi tersimpan. Masuk riwayat undo, jadi bisa dibatalkan.
  void _revertFile() {
    final path = _active;
    if (path == null || !_dirtyActive) return;
    _applyText(_saved[path] ?? '');
    toast('Dikembalikan ke versi tersimpan. Gunakan Undo untuk membatalkan.');
  }

  Future<void> _copyPath() async {
    final path = _active;
    if (path == null) return;
    await Clipboard.setData(ClipboardData(text: path));
    toast('Path disalin: $path');
  }

  /// Tutup beberapa tab sekaligus; satu konfirmasi bila ada yang belum disimpan.
  Future<void> _closeTabs(List<String> paths) async {
    if (paths.isEmpty) return;
    final dirty = paths.where(_isDirty).toList();
    if (dirty.isNotEmpty) {
      final names = dirty.map((p) => p.split('/').last).join(', ');
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Tutup tanpa menyimpan?'),
          content: Text('${dirty.length} berkas punya perubahan yang belum disimpan: $names.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tutup')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final closingActive = _active != null && paths.contains(_active);
    if (closingActive) _draftTimer?.cancel(); // draf tertunda milik berkas aktif yang akan ditutup
    for (final p in paths) {
      _hist.remove(p);
      _saved.remove(p);
      _drafts.remove(p);
    }
    if (closingActive) {
      _active = null;
      final rest = _hist.keys.toList();
      if (rest.isEmpty) {
        setState(() {});
        _editor.value = TextEditingValue.empty;
      } else {
        await _open(rest.first);
      }
    } else {
      setState(() {});
    }
    _persistTabs();
  }

  /// Ganti isi pilihan (atau sisipkan di kursor) lewat jalur ketikan biasa, jadi masuk undo dan draf.
  void _replaceSelection(String insert) {
    final v = _editor.value;
    final s = v.selection;
    final start = s.isValid ? s.start : v.text.length;
    final end = s.isValid ? s.end : v.text.length;
    final next = v.text.replaceRange(start, end, insert);
    _editor.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: start + insert.length));
    _onEdit(next);
  }

  Future<void> _copySelection({bool cut = false}) async {
    if (!_canEditText) return;
    final v = _editor.value;
    final s = v.selection;
    if (!s.isValid || s.isCollapsed) {
      toast('Pilih teks dulu');
      return;
    }
    await Clipboard.setData(ClipboardData(text: s.textInside(v.text)));
    if (cut) {
      _replaceSelection('');
      toast('Dipotong');
    } else {
      toast('Disalin');
    }
  }

  Future<void> _paste() async {
    if (!_canEditText) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text;
    if (t == null || t.isEmpty) {
      toast('Clipboard kosong');
      return;
    }
    if (!mounted) return;
    _replaceSelection(t);
  }

  void _selectAll() {
    if (!_canEditText) return;
    _editor.selection = TextSelection(baseOffset: 0, extentOffset: _editor.text.length);
    _editorFocus.requestFocus();
  }

  void _moveCaret(int offset) {
    _editor.selection = TextSelection.collapsed(offset: offset.clamp(0, _editor.text.length));
    _editorFocus.requestFocus();
  }

  Future<void> _goToLine() async {
    if (!_canEditText) return;
    final total = _editor.text.split('\n').length;
    final input = TextEditingController(); // sengaja tidak di-dispose: dialog masih beranimasi saat Future selesai
    final line = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ke baris'),
        content: TextField(
          controller: input,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(hintText: 'Nomor baris (1–$total)'),
          onSubmitted: (v) => Navigator.pop(c, int.tryParse(v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, int.tryParse(input.text)), child: const Text('Pergi')),
        ],
      ),
    );
    if (line == null || !mounted) return;
    _moveCaret(offsetOf(_editor.text, line.clamp(1, total), 1));
  }

  /// Lompat ke masalah berikutnya ([dir] = 1) atau sebelumnya (-1) dari posisi kursor, berputar di ujung.
  void _stepProblem(int dir) {
    final path = _active;
    if (path == null) return;
    final probs = analyze(path, _text);
    if (probs.isEmpty) {
      toast('Tidak ada masalah');
      return;
    }
    final sel = _editor.selection;
    final off = sel.isValid ? sel.baseOffset.clamp(0, _editor.text.length) : 0;
    final (l, c) = lineCol(_editor.text, off);
    final sorted = [...probs]..sort((a, b) => a.line != b.line ? a.line.compareTo(b.line) : a.column.compareTo(b.column));
    int after(Problem p) => p.line != l ? p.line.compareTo(l) : p.column.compareTo(c);
    final pick = dir > 0
        ? (sorted.where((p) => after(p) > 0).firstOrNull ?? sorted.first)
        : (sorted.where((p) => after(p) < 0).lastOrNull ?? sorted.last);
    _moveCaret(offsetOf(_editor.text, pick.line, pick.column));
    toast('${pick.error ? 'Galat' : 'Peringatan'} · baris ${pick.line}: ${pick.message}');
  }

  Future<void> _stepTab(int dir) async {
    final keys = _hist.keys.toList();
    final current = _active;
    if (keys.length < 2 || current == null) return;
    final i = keys.indexOf(current);
    await _open(keys[(i + dir) % keys.length]);
  }

  /// Buka Copilot dengan berkas aktif sebagai bahan. Copilot membaca project yang TERSIMPAN, jadi perubahan
  /// yang belum disimpan tidak terlihat olehnya. File kunci API tidak pernah dikirim.
  void _askCopilotAboutFile() {
    final path = _active;
    if (path == null) return;
    if (path == 'engine/api.json') {
      toast('Berkas kunci API tidak dikirim ke Copilot');
      return;
    }
    final probs = analyze(path, _text);
    final detail = probs.isEmpty
        ? ''
        : ' Masalah yang terdeteksi: ${probs.take(5).map((p) => 'baris ${p.line}: ${p.message}').join('; ')}.';
    final text = _text;
    setState(() {
      _copilotSample = text.length > 20000 ? text.substring(0, 20000) : text;
      _copilotFocus = path;
      _copilotComplaint = 'Periksa dan perbaiki konfigurasi pada berkas $path.$detail';
      _focusTool('Copilot');
    });
    if (_dirtyActive) toast('Simpan dulu agar Copilot membaca versi terbaru berkas ini');
  }

  Future<void> _showFlowHelp() => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Alur Edit AI'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < kEditorFlowSteps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('${i + 1}. ${kEditorFlowSteps[i]} · ${editorFlowHint(i, errors: 1)}', style: const TextStyle(fontSize: 12, height: 1.4)),
              ),
            const Text('Tombol ☰ membuka pohon file (geser dari tepi kiri juga bisa), tombol AI berisi semua aksi AI, dan tombol ⋮ berisi semua menu editor.',
                style: TextStyle(color: muted, fontSize: 11, height: 1.4)),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Tutup'))],
        ),
      );

  Future<void> _showShortcuts() {
    const rows = <(String, String)>[
      ('Ctrl+S', 'Simpan'),
      ('Ctrl+Shift+S', 'Simpan semua'),
      ('Ctrl+O', 'Buka file'),
      ('Ctrl+W', 'Tutup tab'),
      ('Ctrl+F', 'Cari dan ganti'),
      ('Ctrl+G', 'Ke baris'),
      ('Ctrl+Shift+P', 'Palet perintah'),
      ('Ctrl+Shift+M', 'Panel Masalah'),
      ('F8 / Shift+F8', 'Masalah berikutnya / sebelumnya'),
      ('Shift+Alt+F', 'Rapikan JSON'),
    ];
    return showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Pintasan keyboard'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                SizedBox(width: 118, child: Text(r.$1, style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: blue))),
                Expanded(child: Text(r.$2, style: const TextStyle(fontSize: 12))),
              ]),
            ),
          const SizedBox(height: 6),
          const Text('Berlaku saat keyboard fisik terhubung dan fokus ada di halaman Edit AI.', style: TextStyle(color: muted, fontSize: 10.5, height: 1.4)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Tutup'))],
      ),
    );
  }

  Widget _findBar() => Container(
        color: panel2,
        padding: const EdgeInsets.all(7),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _find,
              decoration:
                  const InputDecoration(hintText: 'Cari', isDense: true),
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: TextField(
              controller: _replace,
              decoration: const InputDecoration(
                  hintText: 'Ganti dengan', isDense: true),
              style: const TextStyle(fontSize: 12),
            ),
          ),
          TextButton(
              onPressed: _replaceAll,
              child: const Text('Ganti semua', style: TextStyle(fontSize: 10))),
        ]),
      );

  /// Area isi editor: tab file (indeks 0) dan tab alat AI dalam satu tumpukan. Semua tetap hidup
  /// di belakang layar, jadi isian form, unduhan, dan training tidak hilang saat berpindah tab.
  Widget _mainArea() {
    if (_toolTabs.isEmpty) return _fileArea();
    final i = _activeTool == null ? -1 : _toolTabs.indexOf(_activeTool!);
    return IndexedStack(
      index: i + 1,
      sizing: StackFit.expand,
      children: [
        KeyedSubtree(key: const ValueKey('file_area'), child: _fileArea()),
        for (final id in _toolTabs) _toolPage(id),
      ],
    );
  }

  Widget _fileArea() {
    if (!_ready) return const Center(child: CircularProgressIndicator());
    if (_active == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.edit_note_outlined, color: blue, size: 34),
            const SizedBox(height: 10),
            const Text('Mulai edit AI', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Pilih file atau alat AI (latih, tensor, tokenizer, ...) dari pohon file. Semuanya terbuka sebagai tab di sini.',
                textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11, height: 1.4)),
            const SizedBox(height: 14),
            FilledButton.tonalIcon(
              onPressed: _toggleSidebar,
              icon: const Icon(Icons.menu, size: 17),
              label: const Text('Pohon file'),
            ),
          ]),
        ),
      );
    }
    if (_mode == 'Inspektur' && _active == _chatPath) {
      return ParamInspector(text: _text, onChanged: _applyText);
    }
    final editor = CodeEditor(
        key: ValueKey(_active),
        controller: _editor,
        focusNode: _editorFocus,
        onChanged: _onEdit,
        language: languageForPath(_active),
        path: _active);
    final note = _inertNote(_active);
    final Widget body = note == null
        ? editor
        : Column(children: [
            Container(
              width: double.infinity,
              color: const Color(0xFF3A2F12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(note, style: const TextStyle(color: amber, fontSize: 11, height: 1.35)),
            ),
            Expanded(child: editor),
          ]);
    // Template chat: pratinjau hasil render di bawah editor (mesin Jinja yang sama dengan chat).
    if (_active == _templatePath && _mode == 'Kode') {
      return Column(children: [
        Expanded(flex: 3, child: body),
        const Divider(height: 1, color: line),
        Expanded(flex: 2, child: TemplatePreviewPanel(source: _text)),
      ]);
    }
    return body;
  }

  /// Berkas konfigurasi yang tidak mengubah model yang berjalan. Katakan terus terang agar tidak dikira edit model.
  static String? _inertNote(String? path) => switch (path) {
        'model/config.json' =>
          'Berkas ini hanya dibaca Copilot untuk pemeriksaan konsistensi. Engine tidak memakainya, jadi mengubahnya tidak mengubah model. Untuk mengubah model, buka EDIT MODEL di pohon file.',
        'tokenizer/vocab.json' =>
          'Vocab sebenarnya dibaca dari dalam berkas GGUF. Berkas ini hanya dipakai pemeriksaan Copilot dan tidak mengubah model. Untuk mengubah model, buka EDIT MODEL di pohon file.',
        'tokenizer/tokenizer.json' =>
          'Hanya token khusus EOS di sini yang dipakai sebagai kata berhenti. Tokenizer dan vocab model dibaca dari berkas GGUF. Untuk mengubahnya, buka EDIT MODEL di pohon file.',
        'model/ops.json' =>
          'Hanya konfigurasi operasi model. Eksekusinya lewat server HTTPS di alat Latih (pohon file), bukan di perangkat.',
        _ => null,
      };

  Widget _statusBar(List<Problem> probs) {
    final fileUi = _active != null && _activeTool == null;
    final valid = fileUi && _activeIsJson ? _jsonValid(_text) : null;
    final errs = probs.where((p) => p.error).length;
    final warns = probs.length - errs;
    const small = TextStyle(fontSize: 10, color: Colors.white70);
    return Container(
      height: 28,
      color: vsStatusBarBg,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [
        if (fileUi)
          InkWell(
            onTap: () => setState(() => _problemsOpen = !_problemsOpen),
            child: Text('⊗ $errs  ⚠ $warns',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: errs > 0 ? Colors.redAccent : (warns > 0 ? amber : Colors.white70))),
          ),
        if (valid != null) ...[
          const SizedBox(width: 10),
          Text(valid ? '✓ JSON valid' : '✗ JSON error', style: TextStyle(color: valid ? green : Colors.redAccent, fontSize: 10)),
        ],
        const SizedBox(width: 10),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(children: [
                if (_activeTool != null)
                  Text('Alat AI · ${toolLabel(_activeTool!)}', style: small),
                if (fileUi)
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _editor,
                    builder: (_, v, __) {
                      final off = v.selection.isValid ? v.selection.baseOffset.clamp(0, v.text.length) : 0;
                      final (l, c) = lineCol(v.text, off);
                      return Text('Ln $l, Kol $c', style: small);
                    },
                  ),
                if (fileUi) ...[
                  Text('   ${_text.split('\n').length} baris', style: small),
                  Text('   ${languageLabel(languageForPath(_active))}', style: small),
                  const Text('   UTF-8', style: small),
                ],
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
