import 'package:flutter/material.dart';

import 'editor_menu.dart';
import 'file_prompt.dart';
import 'vscode_theme.dart';

enum FoldSide { left, right }

/// Pegangan lipat tipis di tepi panel: ketuk untuk membuka atau melipat panel di sisinya.
/// Panah selalu menunjuk arah gerak panel berikutnya.
class FoldHandle extends StatelessWidget {
  const FoldHandle({super.key, required this.side, required this.open, required this.onTap});

  final FoldSide side;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Panel kiri terbuka -> panah kiri (lipat). Panel kanan terbuka -> panah kanan (lipat).
    final pointsLeft = side == FoldSide.left ? open : !open;
    final label = '${open ? 'Lipat' : 'Buka'} panel ${side == FoldSide.left ? 'kiri' : 'kanan'}';
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: 16,
            decoration: BoxDecoration(
              color: vsSideBarBg,
              border: Border(
                left: side == FoldSide.right ? const BorderSide(color: vsBorder) : BorderSide.none,
                right: side == FoldSide.left ? const BorderSide(color: vsBorder) : BorderSide.none,
              ),
            ),
            child: Center(child: Icon(pointsLeft ? Icons.chevron_left : Icons.chevron_right, size: 16, color: vsIconIdle)),
          ),
        ),
      ),
    );
  }
}

/// Panel AI di sisi kanan editor, seperti Copilot Chat di VS Code.
/// Dua tab: **Chat** (memakai model unduhan yang aktif, dengan pemilih model di atasnya)
/// dan **Perintah** (menu AI). Bila [chat] null, hanya tab Perintah yang tampil.
class AiSidePanel extends StatefulWidget {
  const AiSidePanel({
    super.key,
    required this.entries,
    required this.modelName,
    required this.onClose,
    required this.onModels,
    this.chat,
    this.modelSelector,
    this.chatHeader,
    this.onNewChat,
    this.onCopyChat,
  });

  final List<EditorMenuEntry> entries;
  final String modelName;
  final VoidCallback onClose;
  final VoidCallback onModels;

  /// Isi tab Chat (biasanya ChatPane yang berbagi state dengan halaman Chat).
  final Widget? chat;

  /// Pemilih model unduhan. Bila null, tampil kartu model aktif biasa.
  final Widget? modelSelector;

  /// Dipasang tepat di atas Chat (mis. [FileQuickActions]).
  final Widget? chatHeader;

  /// Aksi header Chat: mulai percakapan baru dan salin seluruh percakapan. Null = tombol disembunyikan.
  final VoidCallback? onNewChat;
  final VoidCallback? onCopyChat;

  @override
  State<AiSidePanel> createState() => _AiSidePanelState();
}

class _AiSidePanelState extends State<AiSidePanel> {
  int _tab = 0;

  Widget _tabButton(int i, IconData icon, String label) {
    final on = _tab == i;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = i),
        child: Container(
          height: 34,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: on ? vsStatusBarBg : Colors.transparent, width: 2)),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 14, color: on ? vsIconActive : vsIconIdle),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(fontSize: 11.5, fontWeight: on ? FontWeight.w700 : FontWeight.w400, color: on ? Colors.white : vsIconIdle)),
          ]),
        ),
      ),
    );
  }

  Widget _modelCard() => InkWell(
        onTap: widget.onModels,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(children: [
            const Icon(Icons.memory_outlined, size: 16, color: vsIconIdle),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Model aktif', style: TextStyle(fontSize: 10, color: vsIconIdle)),
                Text(widget.modelName.isEmpty ? 'Belum ada model, ketuk untuk memilih' : widget.modelName,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ]),
            ),
            const Icon(Icons.unfold_more, size: 16, color: vsIconIdle),
          ]),
        ),
      );

  Widget _commands() => ListView(padding: const EdgeInsets.symmetric(vertical: 4), children: [
        for (final e in widget.entries)
          if (e is EditorMenuItem)
            InkWell(
              onTap: e.onTap,
              child: Opacity(
                opacity: e.enabled ? 1 : .4,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(children: [
                    Icon(e.icon ?? Icons.chevron_right, size: 16, color: vsIconIdle),
                    const SizedBox(width: 10),
                    Expanded(child: Text(e.label, style: const TextStyle(fontSize: 12.5))),
                  ]),
                ),
              ),
            )
          else if (e is EditorMenuSeparator)
            const Divider(height: 9, color: vsBorder),
      ]);

  @override
  Widget build(BuildContext context) {
    final hasChat = widget.chat != null;
    final tab = hasChat ? _tab : 1;
    return Semantics(
      container: true,
      label: 'Panel AI',
      child: Container(
        decoration: const BoxDecoration(color: vsSideBarBg, border: Border(left: BorderSide(color: vsBorder))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            height: 40,
            padding: const EdgeInsets.only(left: 12, right: 2),
            child: Row(children: [
              const Expanded(child: Text('ASISTEN AI', style: TextStyle(color: vsIconIdle, fontSize: 10, letterSpacing: 1.1))),
              if (hasChat && widget.onCopyChat != null)
                IconButton(
                  tooltip: 'Salin percakapan',
                  onPressed: widget.onCopyChat,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_all_outlined, size: 17, color: vsIconIdle),
                ),
              if (hasChat && widget.onNewChat != null)
                IconButton(
                  tooltip: 'Chat baru',
                  onPressed: widget.onNewChat,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.add_comment_outlined, size: 17, color: vsIconIdle),
                ),
              IconButton(
                tooltip: 'Lipat panel AI',
                onPressed: widget.onClose,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_right, size: 18, color: vsIconIdle),
              ),
            ]),
          ),
          const Divider(height: 1, color: vsBorder),
          if (widget.modelSelector != null)
            Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 8), child: widget.modelSelector)
          else
            _modelCard(),
          if (hasChat)
            Row(children: [
              _tabButton(0, Icons.chat_bubble_outline, 'Chat'),
              _tabButton(1, Icons.bolt_outlined, 'Perintah'),
            ]),
          const Divider(height: 1, color: vsBorder),
          if (tab == 0 && widget.chatHeader != null) widget.chatHeader!,
          Expanded(child: tab == 0 ? widget.chat! : _commands()),
        ]),
      ),
    );
  }
}

/// Baris chip aksi cepat: kirim berkas yang sedang dibuka ke model dengan satu ketukan.
class FileQuickActions extends StatelessWidget {
  const FileQuickActions({
    super.key,
    required this.fileName,
    required this.busy,
    required this.onTask,
    this.selectionChars = 0,
    this.onSelectionTask,
  });

  /// Nama berkas aktif, null bila tidak ada berkas terbuka.
  final String? fileName;

  /// True saat jawaban sedang berjalan atau model sedang disiapkan.
  final bool busy;
  final void Function(FileTask task) onTask;

  /// Jumlah karakter yang sedang dipilih di editor (0 = tidak ada pilihan).
  final int selectionChars;
  final void Function(SelectionTask task)? onSelectionTask;

  @override
  Widget build(BuildContext context) {
    final has = fileName != null;
    final hasSel = has && selectionChars > 0 && onSelectionTask != null;
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: vsBorder))),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.attach_file, size: 13, color: vsIconIdle),
          const SizedBox(width: 4),
          Expanded(
            child: Text(has ? fileName! : 'Buka berkas untuk memakai aksi cepat',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: vsIconIdle)),
          ),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final t in FileTask.values)
            ActionChip(
              label: Text(fileTaskLabel(t), style: const TextStyle(fontSize: 11)),
              visualDensity: VisualDensity.compact,
              backgroundColor: vsTabInactiveBg,
              side: const BorderSide(color: vsBorder),
              onPressed: has && !busy ? () => onTask(t) : null,
            ),
        ]),
        if (hasSel) ...[
          const SizedBox(height: 8),
          Text('Pilihan di editor · $selectionChars karakter', style: const TextStyle(fontSize: 10.5, color: vsIconIdle)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in SelectionTask.values)
              ActionChip(
                avatar: const Icon(Icons.text_fields, size: 13),
                label: Text(selectionTaskLabel(t), style: const TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                backgroundColor: vsTabInactiveBg,
                side: const BorderSide(color: vsBorder),
                onPressed: busy ? null : () => onSelectionTask!(t),
              ),
          ]),
        ],
      ]),
    );
  }
}
