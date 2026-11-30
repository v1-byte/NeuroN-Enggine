import 'package:flutter/material.dart';

import 'theme.dart';

/// Menu bar editor gaya VS Code: Berkas, Edit, Tampilan, Buka, AI, Bantuan.
///
/// Model menu (kelas `EditorMenu*`) adalah data murni tanpa widget, jadi bentuknya bisa dites langsung.
/// [EditorMenuBar] hanya menggambar model itu. Aksi yang `onTap`-nya null tampil abu-abu dan tidak bisa diketuk.

sealed class EditorMenuEntry {
  const EditorMenuEntry();
}

/// Satu perintah. [onTap] null = nonaktif. [checked] bukan null = item bertanda centang (mis. panel Masalah).
class EditorMenuItem extends EditorMenuEntry {
  const EditorMenuItem(this.label, {this.icon, this.onTap, this.shortcut = '', this.checked});
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final String shortcut;
  final bool? checked;

  bool get enabled => onTap != null;
}

/// Garis pemisah antar kelompok perintah.
class EditorMenuSeparator extends EditorMenuEntry {
  const EditorMenuSeparator();
}

/// Submenu bertingkat. Bila [entries] kosong, tampil sebagai item nonaktif.
class EditorSubmenu extends EditorMenuEntry {
  const EditorSubmenu(this.label, this.entries, {this.icon});
  final String label;
  final List<EditorMenuEntry> entries;
  final IconData? icon;
}

/// Satu menu tingkat atas di bar, mis. "Berkas".
class EditorMenu {
  const EditorMenu(this.label, this.entries);
  final String label;
  final List<EditorMenuEntry> entries;
}

/// Buang pemisah di awal, di akhir, dan yang beruntun, termasuk di dalam submenu.
/// Dipakai karena beberapa entri bisa dihilangkan sesuai keadaan editor.
List<EditorMenuEntry> normalizeEntries(List<EditorMenuEntry> entries) {
  final out = <EditorMenuEntry>[];
  for (final e in entries) {
    if (e is EditorMenuSeparator) {
      if (out.isEmpty || out.last is EditorMenuSeparator) continue;
      out.add(e);
    } else if (e is EditorSubmenu) {
      out.add(EditorSubmenu(e.label, normalizeEntries(e.entries), icon: e.icon));
    } else {
      out.add(e);
    }
  }
  while (out.isNotEmpty && out.last is EditorMenuSeparator) {
    out.removeLast();
  }
  return out;
}

/// Semua perintah (item, bukan pemisah/submenu) di [entries], termasuk di dalam submenu.
Iterable<EditorMenuItem> flattenItems(Iterable<EditorMenuEntry> entries) sync* {
  for (final e in entries) {
    if (e is EditorMenuItem) {
      yield e;
    } else if (e is EditorSubmenu) {
      yield* flattenItems(e.entries);
    }
  }
}

final _menuStyle = MenuStyle(
  backgroundColor: const WidgetStatePropertyAll(panel2),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  elevation: const WidgetStatePropertyAll<double?>(8),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4)),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: const BorderSide(color: line)),
  ),
);

final _itemStyle = ButtonStyle(
  foregroundColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled) ? muted.withOpacity(.45) : Colors.white,
  ),
  iconColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled) ? muted.withOpacity(.35) : muted,
  ),
  textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12.5)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
  minimumSize: const WidgetStatePropertyAll(Size(210, 34)),
  overlayColor: WidgetStatePropertyAll(blue.withOpacity(.16)),
);

/// Bar menu setinggi 30 dp di bawah header editor. Bila layar sempit, bar bisa digulir ke samping.
class EditorMenuBar extends StatelessWidget {
  const EditorMenuBar({super.key, required this.menus, this.showShortcuts = true});

  final List<EditorMenu> menus;

  /// Label pintasan keyboard di sisi kanan item. Disembunyikan di layar sempit tanpa keyboard.
  final bool showShortcuts;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Menu Edit AI',
      container: true,
      child: Container(
        height: 30,
        width: double.infinity,
        decoration: const BoxDecoration(color: ink, border: Border(bottom: BorderSide(color: line))),
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          children: [
            for (final m in menus) _TopMenu(menu: m, showShortcuts: showShortcuts),
          ],
        ),
      ),
    );
  }
}

class _TopMenu extends StatelessWidget {
  const _TopMenu({required this.menu, required this.showShortcuts});
  final EditorMenu menu;
  final bool showShortcuts;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      style: _menuStyle,
      alignmentOffset: const Offset(0, 2),
      menuChildren: _build(normalizeEntries(menu.entries), showShortcuts),
      builder: (context, controller, _) => Center(
        child: TextButton(
          onPressed: () => controller.isOpen ? controller.close() : controller.open(),
          style: TextButton.styleFrom(
            foregroundColor: controller.isOpen ? Colors.white : muted,
            backgroundColor: controller.isOpen ? panel2 : Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 26),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: const TextStyle(fontSize: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          child: Text(menu.label),
        ),
      ),
    );
  }
}

List<Widget> _build(List<EditorMenuEntry> entries, bool showShortcuts) {
  final out = <Widget>[];
  for (final e in entries) {
    if (e is EditorMenuSeparator) {
      out.add(const Divider(height: 9, thickness: 1, color: line));
    } else if (e is EditorMenuItem) {
      out.add(MenuItemButton(
        onPressed: e.onTap,
        style: _itemStyle,
        leadingIcon: _leading(e.icon, e.checked),
        trailingIcon: showShortcuts && e.shortcut.isNotEmpty
            ? Padding(
                padding: const EdgeInsets.only(left: 18),
                child: Text(e.shortcut, style: const TextStyle(fontSize: 10.5, color: muted)),
              )
            : null,
        child: Text(e.label),
      ));
    } else if (e is EditorSubmenu) {
      if (e.entries.isEmpty) {
        out.add(MenuItemButton(
          onPressed: null,
          style: _itemStyle,
          leadingIcon: _leading(e.icon, null),
          child: Text(e.label),
        ));
      } else {
        out.add(SubmenuButton(
          style: _itemStyle,
          menuStyle: _menuStyle,
          leadingIcon: _leading(e.icon, null),
          menuChildren: _build(e.entries, showShortcuts),
          child: Text(e.label),
        ));
      }
    }
  }
  return out;
}

/// Kolom ikon kiri selebar 18 dp agar semua label sejajar, dengan atau tanpa ikon.
Widget _leading(IconData? icon, bool? checked) {
  if (checked != null) {
    return SizedBox(width: 18, child: checked ? const Icon(Icons.check, size: 16, color: blue) : null);
  }
  return SizedBox(width: 18, child: icon == null ? null : Icon(icon, size: 16));
}

/// Satu lembar menu dari bawah layar. Dipakai untuk tombol ⋮ (semua menu) dan tombol AI (satu menu).
/// Submenu diratakan agar tidak ada menu bertingkat yang melebar di layar sempit.
Future<void> showEditorMenuSheet(
  BuildContext context, {
  required String title,
  required List<EditorMenu> menus,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: panel,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .82),
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          for (final m in menus) ...[
            if (menus.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                child: Text(m.label.toUpperCase(), style: const TextStyle(color: muted, fontSize: 10, letterSpacing: 1.1)),
              ),
            ..._sheetRows(ctx, normalizeEntries(m.entries)),
          ],
        ],
      ),
    ),
  );
}

List<Widget> _sheetRows(BuildContext ctx, List<EditorMenuEntry> entries) {
  final out = <Widget>[];
  for (final e in entries) {
    if (e is EditorMenuSeparator) {
      out.add(const Divider(height: 8, thickness: 1, color: line));
    } else if (e is EditorMenuItem) {
      out.add(ListTile(
        dense: true,
        enabled: e.enabled,
        leading: _leading(e.icon, e.checked),
        title: Text(e.label, style: const TextStyle(fontSize: 13.5)),
        onTap: e.onTap == null
            ? null
            : () {
                Navigator.pop(ctx);
                e.onTap!();
              },
      ));
    } else if (e is EditorSubmenu) {
      out.addAll(_sheetRows(ctx, e.entries));
    }
  }
  return out;
}
