import 'package:flutter/material.dart';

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
      index == kAllDisplayValue ? 'Todas as telas' : 'Tela ${index + 1}';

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
                  tooltip: 'Reabrir tela',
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
