import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/connection_stage.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  String alias = '';
  String info = '{}';
  String lanPeers = '[]';
  final woken = <String>[];
  int reconnects = 0;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  String mainGetPeerOptionSync(
          {required String id, required String key, dynamic hint}) =>
      key == 'alias' ? alias : '';

  @override
  String mainGetPeerSync({required String id, dynamic hint}) =>
      '{"info":$info}';

  @override
  Future<String> mainGetLanPeers({dynamic hint}) async => lanPeers;

  @override
  Future<void> mainWol({required String id, dynamic hint}) async =>
      woken.add(id);

  @override
  Future<void> sessionReconnect(
          {required UuidValue sessionId,
          required bool forceRelay,
          dynamic hint}) async =>
      reconnects++;
}

void main() {
  late _Binding binding;
  final sessionId = UuidValue('00000000-0000-4000-8000-000000000001');

  setUp(() async {
    isTest = true;
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  Future<void> receive(WidgetTester tester, String type, String text) async {
    await tester.pumpWidget(
        MaterialApp(navigatorKey: globalKey, home: const Scaffold()));
    addTearDown(gFFI.dialogManager.dismissAll);
    gFFI.id = '111222333';
    gFFI.ffiModel.handleMsgBox(
        {'type': type, 'title': 'Connection Error', 'text': text, 'link': ''},
        sessionId,
        '111222333');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('a aba mostra o apelido, senão o nome do computador com o ID', () {
    expect(getDesktopTabLabel('111222333', ''), '111222333');
    binding.info = '{"hostname":"servidor"}';
    expect(getDesktopTabLabel('111222333', ''), 'servidor · 111222333');
    expect(getDesktopTabLabel('111222333', 'Posto Avenida'), 'Posto Avenida');
  });

  testWidgets('computador desligado oferece tentar de novo e ligar',
      (tester) async {
    binding.info = '{"hostname":"caixa-1"}';
    await receive(tester, 'error', 'Remote desktop is offline');
    expect(find.text('caixa-1'), findsOneWidget);
    // Never seen on this network: waking it could not work.
    expect(find.text('Ligar computador'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(binding.reconnects, 1);
    expect(find.text('Procurando o computador'), findsOneWidget);

    binding.lanPeers = '[{"id":"111222333"}]';
    await receive(tester, 'error', 'Remote desktop is offline');
    await tester.tap(find.text('Ligar computador'));
    await tester.pump();
    expect(binding.woken, ['111222333']);
  });

  testWidgets('a espera mostra o computador e a etapa', (tester) async {
    binding.alias = 'Posto Avenida';
    await receive(tester, 'wait-remote-accept-nook', 'Please wait');
    expect(find.text('Posto Avenida'), findsOneWidget);
    expect(find.text('111 222 333'), findsOneWidget);
    expect(
        tester
            .widget<ConnectionStageContent>(find.byType(ConnectionStageContent))
            .stage,
        ConnectionStage.authorizing);
  });
}
