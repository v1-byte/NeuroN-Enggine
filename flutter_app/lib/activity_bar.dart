import 'package:flutter/material.dart';

import 'vscode_theme.dart';

/// Satu tombol di activity bar. [badge] > 0 menampilkan lencana angka (mis. jumlah masalah).
class ActivityBarItem {
  const ActivityBarItem({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
    this.badge = 0,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool selected;
  final int badge;
}

/// Rel ikon vertikal di tepi kiri editor, seperti activity bar VS Code.
/// [items] tampil dari atas; [bottomItems] menempel di bawah (mis. pengaturan).
class ActivityBar extends StatelessWidget {
  const ActivityBar({super.key, required this.items, this.bottomItems = const []});

  final List<ActivityBarItem> items;
  final List<ActivityBarItem> bottomItems;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: 'Activity bar',
      child: Container(
        width: 46,
        color: vsActivityBarBg,
        child: Column(children: [
          for (final i in items) _Button(item: i),
          const Spacer(),
          for (final i in bottomItems) _Button(item: i),
          const SizedBox(height: 6),
        ]),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({required this.item});
  final ActivityBarItem item;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: item.tooltip,
      child: InkWell(
        onTap: item.onTap,
        child: Container(
          height: 46,
          width: 46,
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: item.selected ? Colors.white : Colors.transparent, width: 2)),
          ),
          child: Stack(alignment: Alignment.center, children: [
            Icon(item.icon, size: 23, color: item.selected ? vsIconActive : vsIconIdle),
            if (item.badge > 0)
              Positioned(
                right: 6,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(color: vsAccent, borderRadius: BorderRadius.circular(8)),
                  child: Text(item.badge > 99 ? '99+' : '${item.badge}',
                      style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.w700)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
