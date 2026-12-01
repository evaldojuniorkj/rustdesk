import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/keyboard_shortcuts/shortcut_constants.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/remote_monitor_tabs.dart';
import 'package:flutter_hbb/generated_bridge.dart' show RustdeskImpl;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/shortcut_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _PeerModel extends FfiModel {
  _PeerModel(super.parent);

  @override
  Future<void> updateCurDisplay(SessionID sessionId,
      {updateCursorPos = false}) async {}
}

class _Viewer extends Fake implements FFI {
  @override
  final id = 'test-viewer';
  @override
  final sessionId = UuidValue('00000000-0000-4000-8000-000000000001');
  @override
  final closed = false;
  @override
  final connType = ConnType.defaultConn;
  @override
  late final ffiModel = _PeerModel(WeakReference(this));
  @override
  late final shortcutModel = ShortcutModel(WeakReference(this));
}

class _Binding extends Fake implements RustdeskImpl {
  final requests = <List<int>>[];
  int autoWindowPreferenceReads = 0;
  @override
  String sessionGetUseAllMyDisplaysForTheRemoteSession(
      {required SessionID sessionId, dynamic hint}) {
    autoWindowPreferenceReads++;
    return 'Y';
  }

  @override
  String sessionGetDisplaysAsIndividualWindows(
          {required SessionID sessionId, dynamic hint}) =>
      'Y';
  @override
  Future<void> sessionSwitchDisplay(
      {required bool isDesktop,
      required SessionID sessionId,
      required Int32List value,
      dynamic hint}) async {
    requests.add(value.toList());
  }
}

void main() {
  testWidgets(
      'monitor tabs reuse the active view, close individually and follow remote display changes',
      (tester) async {
    int display = 0;
    int count = 3;
    final switches = <int>[];
    late StateSetter update;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (_, setState) {
        update = setState;
        return RemoteMonitorTabs(
            count: count,
            current: display,
            onSelect: (value) {
              switches.add(value);
              setState(() => display = value);
            });
      },
    ))));
    expect(find.text('Tela 1'), findsOneWidget);
    await tester.tap(find.text('Tela 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tela 2'));
    expect(switches, [1]);
    await tester.tap(find.byTooltip('Fechar Tela 2'));
    await tester.pumpAndSettle();
    expect(find.text('Tela 2'), findsNothing);
    expect(display, 0);
    await tester.tap(find.byTooltip('Reabrir tela'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tela 2'));
    await tester.pumpAndSettle();
    expect(display, 1);
    await tester.tap(find.byTooltip('Fechar Tela 2'));
    await tester.pumpAndSettle();
    // Selecting the closed monitor from the toolbar or a shortcut reopens it.
    update(() => display = 1);
    await tester.pumpAndSettle();
    expect(find.text('Tela 2'), findsOneWidget);
    update(() {
      count = 2;
      display = kAllDisplayValue;
    });
    await tester.pumpAndSettle();
    expect(find.text('Tela 3'), findsNothing);
    expect(find.text('Todas as telas'), findsOneWidget);
    await tester.tap(find.text('Tela 1'));
    await tester.pumpAndSettle();
    expect(display, 0);
    update(() => count = 1);
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsNothing);
  });

  testWidgets(
      'a saved separate-window preference keeps monitor shortcuts in the technician viewer',
      (tester) async {
    final ffi = _Viewer();
    final binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    PrivacyModeState.init(ffi.id);
    CurrentDisplayState.init(ffi.id);
    final windows = <String>[];
    const channel = MethodChannel('mixin.one/flutter_multi_window_channel');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      windows.add(call.method);
      return null;
    });
    ffi.ffiModel.pi
      ..isSupportMultiUiSession = true
      ..displays.addAll([Display(), Display()]);
    await ffi.ffiModel.tryUseAllMyDisplaysForTheRemoteSession(ffi.id);
    expect(binding.autoWindowPreferenceReads, 0);
    registerSessionShortcutActions(ffi);
    ffi.shortcutModel.onTriggered(kShortcutActionSwitchDisplayNext);
    await tester.pump();
    expect(windows, isEmpty);
    expect(binding.requests, [
      [1]
    ]);
    expect(CurrentDisplayState.find(ffi.id).value, 1);
    ffi.shortcutModel.onTriggered(kShortcutActionSwitchDisplayAll);
    await tester.pump();
    expect(binding.requests.last, [0, 1]);
    expect(windows, isEmpty);
  }, skip: kStartXDevEdition != 'technician' || !isDesktop);
}
