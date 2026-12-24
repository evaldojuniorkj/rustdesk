import 'package:flutter/material.dart';

import '../../common.dart';
import '../../consts.dart';

/// Monitor tabs belong to a single viewer and share its remote connection.
class RemoteMonitorTabs extends StatefulWidget {
  const RemoteMonitorTabs({
    super.key,
    required this.count,
    required this.current,
    required this.onSelect,
  });

  final int count;
  final int current;
  final ValueChanged<int>? onSelect;

  @override
  State<RemoteMonitorTabs> createState() => _RemoteMonitorTabsState();
}

class _RemoteMonitorTabsState extends State<RemoteMonitorTabs> {
  final _closed = <int>{};

  @override
  void didUpdateWidget(RemoteMonitorTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    _closed.removeWhere((i) => i >= widget.count);
    if (widget.current != oldWidget.current) _closed.remove(widget.current);
  }

  String _label(int index) =>
      index == kAllDisplayValue ? 'Todos os monitores' : 'Monitor ${index + 1}';

  void _close(int display, List<int> tabs) {
    if (display == widget.current) {
      final position = tabs.indexOf(display);
      widget.onSelect!(tabs[position == 0 ? 1 : position - 1]);
    }
    if (display != kAllDisplayValue) setState(() => _closed.add(display));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.count < 2) return const SizedBox.shrink();
    final physical = [
      for (var i = 0; i < widget.count; i++)
        if (!_closed.contains(i)) i,
    ];
    final tabs = [
      ...physical,
      if (widget.current == kAllDisplayValue) kAllDisplayValue,
    ];
    if (tabs.isEmpty) return const SizedBox.shrink();
    final current = tabs.indexOf(widget.current);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      child: SizedBox(
        height: kRemoteMonitorTabsHeight,
        child: ExcludeFocus(
          excluding: widget.onSelect == null,
          child: IgnorePointer(
            ignoring: widget.onSelect == null,
            child: Row(children: [
              Expanded(
                child: DefaultTabController(
                  key: ValueKey((tabs.length, current)),
                  length: tabs.length,
                  initialIndex: current < 0 ? 0 : current,
                  child: TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    labelColor: colors.primary,
                    unselectedLabelColor: colors.onSurface,
                    indicatorColor: colors.primary,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 10),
                    onTap: (index) {
                      if (tabs[index] != widget.current) {
                        widget.onSelect?.call(tabs[index]);
                      }
                    },
                    tabs: [
                      for (final display in tabs)
                        Tab(
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(_label(display)),
                          if (physical.length > 1 ||
                              display == kAllDisplayValue)
                            IconButton(
                              tooltip: 'Fechar ${_label(display)}',
                              icon: const Icon(Icons.close, size: 14),
                              constraints: const BoxConstraints.tightFor(
                                  width: 28, height: 32),
                              padding: EdgeInsets.zero,
                              onPressed: () => _close(display, tabs),
                            ),
                        ])),
                    ],
                  ),
                ),
              ),
              if (_closed.isNotEmpty)
                PopupMenuButton<int>(
                  icon: const Icon(Icons.add, size: 18),
                  tooltip: 'Reabrir monitor',
                  onSelected: widget.onSelect,
                  itemBuilder: (_) => [
                    for (int i = 0; i < widget.count; i++)
                      if (_closed.contains(i))
                        PopupMenuItem(value: i, child: Text(_label(i))),
                  ],
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One toolbar button per remote monitor: a single click shows it.
class RemoteMonitorButtons extends StatelessWidget {
  const RemoteMonitorButtons({
    super.key,
    required this.count,
    required this.current,
    required this.showAll,
    required this.onSelect,
  });

  final int count;
  final int current;
  final bool showAll;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            _button(context, i, Icons.monitor,
                // Names would push the other buttons out of the toolbar.
                count > 3 ? '${i + 1}' : 'Monitor ${i + 1}'),
          if (showAll)
            _button(context, kAllDisplayValue, Icons.grid_view, 'Todos'),
        ],
      );

  Widget _button(
      BuildContext context, int display, IconData icon, String label) {
    final selected = display == current;
    final color =
        selected ? Colors.white : Theme.of(context).colorScheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        child: Material(
          color: selected ? MyTheme.brandMid : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
                color: selected
                    ? MyTheme.brandMid
                    : Theme.of(context).colorScheme.outline),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            // The theme's hover color is opaque and would hide the white label.
            hoverColor: selected ? MyTheme.brandDark : null,
            onTap: () {
              if (!selected) onSelect(display);
            },
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w500)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
