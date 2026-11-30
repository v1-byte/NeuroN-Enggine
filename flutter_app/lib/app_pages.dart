import 'package:flutter/material.dart';

import 'bridge.dart';
import 'theme.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({
    super.key,
    required this.engineStatus,
    required this.ragEnabled,
    required this.documentCount,
    required this.chunkCount,
    required this.recentLogs,
    required this.onChat,
    required this.onImport,
    required this.onLibrary,
    required this.onSettings,
    required this.onWorkspace,
    required this.onActivity,
  });

  final String engineStatus;
  final bool ragEnabled;
  final int documentCount;
  final int chunkCount;
  final List<String> recentLogs;
  final VoidCallback onChat;
  final VoidCallback onImport;
  final VoidCallback onLibrary;
  final VoidCallback onSettings;
  final VoidCallback onWorkspace;
  final VoidCallback onActivity;

  bool get _engineConfigured =>
      engineStatus.startsWith('Lokal ·') &&
      !engineStatus.contains('native belum tersedia');

  @override
  Widget build(BuildContext context) {
    final ready = _engineConfigured;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        const Text('AI WORKSPACE',
            style: TextStyle(
                color: blue,
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5)),
        const SizedBox(height: 7),
        const Text('Selamat datang',
            style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700)),
        const SizedBox(height: 5),
        const Text('Siapkan engine, kelola file, lalu mulai bekerja.',
            style: TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 18),
        _heroCard(ready),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: _summaryCard(
              icon: Icons.memory_outlined,
              title: 'Engine aktif',
              value: engineStatus,
              tint: ready ? green : Colors.orangeAccent,
              onTap: onSettings,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _summaryCard(
              icon: Icons.auto_awesome_mosaic_outlined,
              title: 'Knowledge',
              value: '$documentCount dokumen · $chunkCount chunk · RAG ${ragEnabled ? 'aktif' : 'nonaktif'}',
              tint: purple,
              onTap: onLibrary,
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: _summaryCard(
              icon: Icons.memory,
              title: 'Mesin AI',
              value: 'Lokal (llama.cpp)',
              tint: green,
              onTap: onSettings,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _summaryCard(
              icon: Icons.folder_copy_outlined,
              title: 'Ruang kerja',
              value: 'Editor & konfigurasi',
              tint: blue,
              onTap: onWorkspace,
            ),
          ),
        ]),
        const SizedBox(height: 20),
        Row(children: [
          const Expanded(
            child: Text('Aktivitas terbaru',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
          TextButton(onPressed: onActivity, child: const Text('Lihat semua')),
        ]),
        if (recentLogs.isEmpty)
          _emptyActivity()
        else
          ...recentLogs.take(3).map(_activityRow),
      ],
    );
  }

  Widget _heroCard(bool ready) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF203D68), Color(0xFF191D30), Color(0xFF191D30)],
          ),
          border: Border.all(color: const Color(0xFF344A70)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  color: const Color(0xFF31558B),
                  borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.hub_outlined, color: Colors.white),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Status engine',
                    style: TextStyle(color: muted, fontSize: 10)),
                Text(ready ? 'Konfigurasi tersedia' : 'Perlu konfigurasi',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
              ]),
            ),
            Icon(Icons.circle, size: 9, color: ready ? green : Colors.orangeAccent),
          ]),
          const SizedBox(height: 10),
          Text(engineStatus,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 11)),
          const SizedBox(height: 16),
          Wrap(spacing: 9, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: ready ? onChat : onSettings,
              icon: Icon(ready ? Icons.chat_bubble_outline : Icons.tune),
              label: Text(ready ? 'Mulai chat' : 'Atur engine'),
              style: FilledButton.styleFrom(
                  backgroundColor: blue,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 42)),
            ),
            OutlinedButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.file_upload_outlined),
              label: const Text('Import file'),
              style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF53617B)),
                  minimumSize: const Size(0, 42)),
            ),
          ]),
        ]),
      );

  Widget _summaryCard({
    required IconData icon,
    required String title,
    required String value,
    required Color tint,
    required VoidCallback onTap,
  }) => Material(
        color: panel,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(15),
          child: Container(
            constraints: const BoxConstraints(minHeight: 96),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: line)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: tint, size: 19),
              const SizedBox(height: 9),
              Text(title, style: const TextStyle(color: muted, fontSize: 10)),
              const SizedBox(height: 3),
              Text(value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  Widget _emptyActivity() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: line)),
        child: const Row(children: [
          Icon(Icons.inbox_outlined, color: muted, size: 19),
          SizedBox(width: 10),
          Expanded(
              child: Text('Belum ada aktivitas. Proses import dan chat akan muncul di sini.',
                  style: TextStyle(color: muted, fontSize: 11))),
        ]),
      );

  Widget _activityRow(String text) => Container(
        margin: const EdgeInsets.only(bottom: 7),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: line)),
        child: Row(children: [
          const Icon(Icons.bolt_outlined, color: blue, size: 17),
          const SizedBox(width: 9),
          Expanded(
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: Colors.white70))),
        ]),
      );
}

class ImportCenterPage extends StatelessWidget {
  const ImportCenterPage({
    super.key,
    required this.onDevice,
    required this.onHuggingFace,
    required this.onLibrary,
    this.onModelHub,
  });

  final VoidCallback? onModelHub;
  final VoidCallback onDevice;
  final VoidCallback onHuggingFace;
  final VoidCallback onLibrary;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
        children: [
          const Text('Import Center',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Pilih sumber terlebih dahulu, lalu tentukan tujuan file.',
              style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 18),
          if (onModelHub != null)
            _sourceCard(
              icon: Icons.auto_awesome_outlined,
              title: 'Model Hub · Direkomendasikan',
              subtitle: 'Katalog model GGUF siap pakai: unduh sekali tap, aktif otomatis, langsung chat.',
              enabled: true,
              onTap: onModelHub,
              action: 'Buka katalog',
            ),
          _sourceCard(
            icon: Icons.phone_android_outlined,
            title: 'Perangkat ini',
            subtitle: 'Pilih model GGUF atau dokumen dari penyimpanan Android.',
            enabled: true,
            onTap: onDevice,
            action: 'Pilih tujuan',
          ),
          _sourceCard(
            icon: Icons.cloud_download_outlined,
            title: 'Hugging Face',
            subtitle: 'Cari repository GGUF dan unduh model ke perangkat.',
            enabled: true,
            onTap: onHuggingFace,
            action: 'Cari model',
          ),
          _sourceCard(
            icon: Icons.folder_copy_outlined,
            title: 'Folder NeuroN',
            subtitle: 'Lihat model dan dokumen yang sudah dikelola aplikasi.',
            enabled: true,
            onTap: onLibrary,
            action: 'Buka Library',
          ),
          const SizedBox(height: 8),
          const Text('Sumber lain',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          _sourceCard(
            icon: Icons.link_outlined,
            title: 'URL / HTTP',
            subtitle: 'Pengunduhan langsung dari URL belum tersedia di build ini.',
            enabled: false,
          ),
          _sourceCard(
            icon: Icons.cloud_outlined,
            title: 'Cloud storage',
            subtitle: 'Google Drive, Dropbox, dan OneDrive belum terhubung.',
            enabled: false,
          ),
          _sourceCard(
            icon: Icons.devices_outlined,
            title: 'Transfer LAN',
            subtitle: 'Pairing dan transfer file melalui LAN belum tersedia.',
            enabled: false,
          ),
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: const Color(0xFF382A1C),
                borderRadius: BorderRadius.circular(12)),
            child: const Text(
                'Import model dan dokumen memakai penyimpanan privat aplikasi. Sebelum mengunduh file besar, pastikan ruang penyimpanan cukup.',
                style: TextStyle(fontSize: 10, color: Colors.white70, height: 1.4)),
          ),
        ],
      );

  Widget _sourceCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool enabled,
    VoidCallback? onTap,
    String? action,
  }) => Opacity(
        opacity: enabled ? 1 : .62,
        child: Card(
          margin: const EdgeInsets.only(bottom: 9),
          color: panel,
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Row(children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                      color: const Color(0xFF252D43),
                      borderRadius: BorderRadius.circular(12)),
                  child: Icon(icon, color: enabled ? blue : muted, size: 20),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        style: const TextStyle(color: muted, fontSize: 10, height: 1.3)),
                  ]),
                ),
                if (action != null)
                  const Icon(Icons.chevron_right, color: muted, size: 19)
                else
                  const Text('Segera', style: TextStyle(color: muted, fontSize: 9)),
              ]),
            ),
          ),
        ),
      );
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.engine,
    required this.knowledgeFiles,
    required this.chunkCount,
    required this.onImport,
    required this.onModelSettings,
    required this.onKnowledgeSettings,
    this.onEditModel,
  });

  final EngineSettings? engine;
  final List<String> knowledgeFiles;
  final int chunkCount;
  final VoidCallback onImport;
  final VoidCallback onModelSettings;
  final VoidCallback onKnowledgeSettings;
  /// Buka Editor GGUF untuk model aktif.
  final VoidCallback? onEditModel;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  String _filter = 'Semua';

  @override
  Widget build(BuildContext context) {
    final model = widget.engine?.modelPath ?? '';
    final localModel = model.isNotEmpty ? model.split('/').last : null;
    const filters = ['Semua', 'Model', 'Knowledge', 'Dataset', 'Adapter'];
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        Row(children: [
          const Expanded(
              child: Text('Library',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700))),
          IconButton.filledTonal(
              tooltip: 'Import file',
              onPressed: widget.onImport,
              icon: const Icon(Icons.add)),
        ]),
        const SizedBox(height: 6),
        const Text('Kelola model dan sumber knowledge di perangkat.',
            style: TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 15),
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: filters
              .map((f) => ChoiceChip(
                    label: Text(f),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ))
              .toList(),
        ),
        const SizedBox(height: 14),
        if (_filter == 'Semua' || _filter == 'Model') ...[
          _sectionLabel('MODEL'),
          if (localModel == null)
            _emptyCard(
                Icons.memory_outlined,
                'Belum ada model lokal',
                'Pilih file GGUF atau cari model di Hugging Face.',
                widget.onImport)
          else ...[
            _fileCard(
              icon: Icons.memory_outlined,
              name: localModel,
              detail: 'Model lokal · ${widget.engine?.mode == 'LOCAL' ? 'terpilih' : 'tersimpan'}',
              status: widget.engine?.mode == 'LOCAL' ? 'Aktif' : 'Tersimpan',
              onTap: widget.onModelSettings,
            ),
            if (widget.onEditModel != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: widget.onEditModel,
                  icon: const Icon(Icons.edit_note_outlined, size: 18),
                  label: const Text('Edit metadata'),
                ),
              ),
          ],
          const SizedBox(height: 14),
        ],
        if (_filter == 'Semua' || _filter == 'Knowledge') ...[
          _sectionLabel('KNOWLEDGE'),
          if (widget.knowledgeFiles.isEmpty)
            _emptyCard(
                Icons.menu_book_outlined,
                'Belum ada dokumen knowledge',
                'Tambahkan dokumen untuk menyiapkan sumber RAG.',
                widget.onKnowledgeSettings)
          else ...[
            _infoStrip('${widget.knowledgeFiles.length} dokumen · ${widget.chunkCount} chunk terindeks'),
            const SizedBox(height: 8),
            ...widget.knowledgeFiles.take(40).map((file) => _fileCard(
                  icon: Icons.description_outlined,
                  name: file.split('/').last,
                  detail: 'Knowledge · sumber RAG',
                  status: 'Tersimpan',
                  onTap: widget.onKnowledgeSettings,
                )),
          ],
          const SizedBox(height: 14),
        ],
        if (_filter == 'Semua' || _filter == 'Dataset') ...[
          _sectionLabel('DATASET'),
          _emptyCard(Icons.table_chart_outlined, 'Belum ada dataset',
              'Validasi dan penyimpanan dataset belum dihubungkan ke UI.', null),
          const SizedBox(height: 14),
        ],
        if (_filter == 'Semua' || _filter == 'Adapter') ...[
          _sectionLabel('ADAPTER'),
          _emptyCard(Icons.extension_outlined, 'Belum ada adapter',
              'Workflow training dan pengelolaan adapter belum tersedia.', null),
        ],
      ],
    );
  }

  Widget _sectionLabel(String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(label,
            style: const TextStyle(
                color: muted,
                fontSize: 9,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2)),
      );

  Widget _emptyCard(
          IconData icon, String title, String detail, VoidCallback? action) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: line)),
        child: Row(children: [
          Icon(icon, color: muted, size: 21),
          const SizedBox(width: 11),
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(detail,
                style: const TextStyle(color: muted, fontSize: 10, height: 1.35)),
            if (action != null) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                  onPressed: action,
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Tambah'),
                  style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero)),
            ],
          ])),
        ]),
      );

  Widget _fileCard({
    required IconData icon,
    required String name,
    required String detail,
    required String status,
    required VoidCallback onTap,
  }) => Card(
        margin: const EdgeInsets.only(bottom: 7),
        color: panel,
        child: ListTile(
          onTap: onTap,
          leading: Icon(icon, color: blue),
          title: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          subtitle: Text(detail,
              style: const TextStyle(color: muted, fontSize: 10)),
          trailing: Text(status,
              style: const TextStyle(color: green, fontSize: 9)),
        ),
      );

  Widget _infoStrip(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
            color: const Color(0xFF1C2C42),
            borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: const TextStyle(color: blue, fontSize: 10)),
      );
}

class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key, required this.logs});
  final List<String> logs;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
        children: [
          const Text('Activity',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Riwayat operasi engine, chat, dan file.',
              style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 15),
          if (logs.isEmpty)
            const Card(
                color: panel,
                child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Text('Belum ada aktivitas.',
                        style: TextStyle(color: muted, fontSize: 12))))
          else
            ...logs.reversed.map((entry) => Card(
                  color: panel,
                  margin: const EdgeInsets.only(bottom: 7),
                  child: Padding(
                    padding: const EdgeInsets.all(11),
                    child: SelectableText(entry,
                        style: TextStyle(
                            color: entry.contains(' ERROR ') ? errorRed : Colors.white70,
                            fontFamily: 'monospace',
                            fontSize: 10)),
                  ),
                )),
          const SizedBox(height: 8),
          const Text(
              'Catatan: progress unduhan Hugging Face tampil pada layar Hugging Face. Riwayat pekerjaan terpusat belum tersedia.',
              style: TextStyle(color: muted, fontSize: 10, height: 1.4)),
        ],
      );
}

class MorePage extends StatelessWidget {
  const MorePage({
    super.key,
    required this.onWorkspace,
    required this.onActivity,
    required this.onSettings,
    required this.onFeatures,
    required this.onTutorial,
    required this.onTheme,
    required this.onOpenTool,
    required this.onModels,
    this.engineLabel = '',
    this.onAbout,
  });

  final VoidCallback? onAbout;
  final VoidCallback onWorkspace;
  final VoidCallback onActivity;
  final VoidCallback onSettings;
  final VoidCallback onFeatures;
  final VoidCallback onTutorial;
  final VoidCallback onTheme;
  final VoidCallback onModels;
  final ValueChanged<String> onOpenTool;
  final String engineLabel;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
        children: [
          const Text('Lainnya', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          _hero(),
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.45,
            children: [
              _tile(Icons.memory_outlined, 'Model Saya', 'Pilih & gunakan', onModels),
              _tile(Icons.shield_outlined, 'Privasi', 'Atur per model', () => onOpenTool('Edit privasi')),
              _tile(Icons.auto_awesome_outlined, 'Model Hub', 'Unduh model', () => onOpenTool('Model Hub')),
              _tile(Icons.school_outlined, 'Latih', 'LoRA / QLoRA', () => onOpenTool('Latih')),
              _tile(Icons.timer_outlined, 'Benchmark', 'Kecepatan & kualitas', () => onOpenTool('Benchmark')),
              _tile(Icons.edit_note_outlined, 'Edit model', 'Parameter & GGUF', () => onOpenTool('Edit model')),
              _tile(Icons.palette_outlined, 'Tema', 'Warna aksen', onTheme),
              _tile(Icons.tune_outlined, 'Pengaturan', 'Engine & fitur', onSettings),
            ],
          ),
          const SizedBox(height: 18),
          const Padding(
            padding: EdgeInsets.only(left: 2, bottom: 8),
            child: Text('LANJUTAN',
                style: TextStyle(color: muted, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.3)),
          ),
          _section(Icons.folder_open_outlined, 'Workspace', [
            _item(Icons.code_outlined, 'Editor project', onWorkspace),
            _item(Icons.history_outlined, 'Activity', onActivity),
          ]),
          _section(Icons.build_outlined, 'Alat model', [
            _item(Icons.phone_android_outlined, 'Model lokal', () => onOpenTool('Model lokal')),
            _item(Icons.edit_note_outlined, 'Edit model', () => onOpenTool('Edit model')),
            _item(Icons.cloud_download_outlined, 'Hugging Face', () => onOpenTool('Hugging Face')),
            _item(Icons.menu_book_outlined, 'Knowledge / RAG', () => onOpenTool('Data & RAG')),
            _item(Icons.smart_toy_outlined, 'Copilot', () => onOpenTool('Copilot')),
            _item(Icons.speed_outlined, 'Hardware', () => onOpenTool('Hardware')),
          ]),
          _section(Icons.settings_outlined, 'Preferensi', [
            _item(Icons.rule_outlined, 'Fitur & guardrails', onFeatures),
            _item(Icons.lightbulb_outline, 'Tutorial', onTutorial),
            if (onAbout != null) _item(Icons.info_outline, 'Tentang', onAbout!),
          ]),
        ],
      );

  Widget _hero() => InkWell(
        onTap: onModels,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              colors: [Color(0xFF26325F), Color(0xFF1B1F36)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: line),
          ),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: blue.withOpacity(.2), borderRadius: BorderRadius.circular(13)),
              child: const Icon(Icons.memory_outlined, color: blue),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Model aktif', style: TextStyle(color: muted, fontSize: 11)),
                const SizedBox(height: 2),
                Text(engineLabel.isEmpty ? 'Belum ada model' : engineLabel,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ]),
            ),
            const Text('Ganti', style: TextStyle(color: blue, fontSize: 12, fontWeight: FontWeight.w700)),
            const Icon(Icons.chevron_right, color: blue, size: 18),
          ]),
        ),
      );

  Widget _tile(IconData icon, String title, String sub, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: line),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Icon(icon, color: blue, size: 24),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(height: 1),
              Text(sub, style: const TextStyle(color: muted, fontSize: 10)),
            ]),
          ]),
        ),
      );

  Widget _section(IconData icon, String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: line),
          ),
          child: Theme(
            data: ThemeData(brightness: Brightness.dark, dividerColor: Colors.transparent),
            child: ExpansionTile(
              leading: Icon(icon, color: muted, size: 20),
              title: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              iconColor: blue,
              collapsedIconColor: muted,
              childrenPadding: const EdgeInsets.only(bottom: 6),
              children: children,
            ),
          ),
        ),
      );

  Widget _item(IconData icon, String title, VoidCallback onTap) => ListTile(
        onTap: onTap,
        dense: true,
        leading: Icon(icon, color: blue, size: 19),
        title: Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        trailing: const Icon(Icons.chevron_right, color: muted, size: 18),
      );
}
