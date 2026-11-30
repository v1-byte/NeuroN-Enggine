import 'package:flutter/material.dart';

import 'editor_flow.dart';
import 'theme.dart';
import 'vscode_theme.dart';

/// Satu simpul di pohon file. [path] untuk folder adalah path folder itu sendiri.
class FileTreeNode {
  FileTreeNode(this.name, this.path, {this.isDir = false});

  final String name;
  final String path;
  final bool isDir;
  final List<FileTreeNode> children = [];
}

/// Susun daftar path datar (`chat/params.json`) menjadi pohon.
/// Folder tampil lebih dulu, lalu file; masing-masing urut abjad. Fungsi murni agar mudah diuji.
FileTreeNode buildFileTree(Iterable<String> paths) {
  final root = FileTreeNode('', '', isDir: true);
  for (final p in paths) {
    final parts = p.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) continue;
    var node = root;
    for (var i = 0; i < parts.length; i++) {
      final isDir = i < parts.length - 1;
      FileTreeNode? found;
      for (final c in node.children) {
        if (c.name == parts[i] && c.isDir == isDir) {
          found = c;
          break;
        }
      }
      if (found == null) {
        found = FileTreeNode(parts[i], parts.sublist(0, i + 1).join('/'), isDir: isDir);
        node.children.add(found);
      }
      node = found;
    }
  }
  void sortRec(FileTreeNode n) {
    n.children.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    for (final c in n.children) {
      sortRec(c);
    }
  }

  sortRec(root);
  return root;
}

/// Panel pohon file di sisi kiri editor. Folder bisa dilipat; titik kuning = belum disimpan.
class FileTreeSidebar extends StatefulWidget {
  const FileTreeSidebar({
    super.key,
    required this.paths,
    required this.active,
    required this.isDirty,
    required this.onOpen,
    this.onClose,
  });

  final List<String> paths;
  final String? active;
  final bool Function(String path) isDirty;
  final void Function(String path) onOpen;
  final VoidCallback? onClose;

  @override
  State<FileTreeSidebar> createState() => _FileTreeSidebarState();
}

class _FileTreeSidebarState extends State<FileTreeSidebar> {
  final Set<String> _collapsed = {};

  List<Widget> _rows(FileTreeNode node, int depth) {
    final out = <Widget>[];
    for (final c in node.children) {
      if (c.isDir) {
        final closed = _collapsed.contains(c.path);
        out.add(_row(
          depth: depth,
          icon: Icons.folder_outlined,
          lead: Icon(closed ? Icons.chevron_right : Icons.expand_more, size: 16, color: muted),
          label: c.name,
          onTap: () => setState(() => closed ? _collapsed.remove(c.path) : _collapsed.add(c.path)),
        ));
        if (!closed) out.addAll(_rows(c, depth + 1));
      } else {
        final active = c.path == widget.active;
        out.add(_row(
          depth: depth,
          icon: fileIconFor(c.path),
          lead: const SizedBox(width: 16),
          label: c.name,
          active: active,
          dirty: widget.isDirty(c.path),
          onTap: () => widget.onOpen(c.path),
        ));
      }
    }
    return out;
  }

  Widget _row({
    required int depth,
    required IconData icon,
    required Widget lead,
    required String label,
    required VoidCallback onTap,
    bool active = false,
    bool dirty = false,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 34,
        color: active ? blue.withOpacity(.16) : Colors.transparent,
        padding: EdgeInsets.only(left: 6 + depth * 14.0, right: 8),
        child: Row(children: [
          lead,
          const SizedBox(width: 2),
          Icon(icon, size: 16, color: active ? blue : muted),
          const SizedBox(width: 7),
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: active ? Colors.white : Colors.white70, fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
          ),
          if (dirty) const Icon(Icons.circle, size: 8, color: amber),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final root = buildFileTree(widget.paths);
    return Semantics(
      label: 'Pohon file project',
      container: true,
      child: Container(
        decoration: const BoxDecoration(color: vsSideBarBg, border: Border(right: BorderSide(color: vsBorder))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            height: 40,
            padding: const EdgeInsets.only(left: 12, right: 2),
            child: Row(children: [
              const Expanded(
                child: Text('FILE PROJECT', style: TextStyle(color: muted, fontSize: 10, letterSpacing: 1.1)),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: 'Tutup pohon file',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close, size: 18, color: muted),
                  visualDensity: VisualDensity.compact,
                ),
            ]),
          ),
          const Divider(height: 1, color: line),
          Expanded(
            child: widget.paths.isEmpty
                ? const Center(child: Text('Belum ada file', style: TextStyle(color: muted, fontSize: 12)))
                : ListView(padding: const EdgeInsets.symmetric(vertical: 4), children: _rows(root, 0)),
          ),
        ]),
      ),
    );
  }
}
