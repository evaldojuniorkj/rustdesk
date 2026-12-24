import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/carteira_view.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/common/widgets/peers_view.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/carteira_data.dart';
import 'package:flutter_hbb/models/carteira_model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Binding extends Fake implements RustdeskImpl {
  final Map<String, String> options = {};
  final List<List<String>> queriedOnlineIds = [];

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) =>
      options[k] ?? '';

  @override
  Future<void> setLocalFlutterOption(
      {required String k, required String v, dynamic hint}) async {
    options[k] = v;
  }

  @override
  String translate({required String name, required String locale, dynamic hint}) =>
      name.replaceAll('{', '').replaceAll('}', '');

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  Future<String> mainHandleRelayId({required String id, dynamic hint}) async =>
      id;

  @override
  String mainGetPeerOptionSync(
          {required String id, required String key, dynamic hint}) =>
      '';

  @override
  String mainGetPeerSync({required String id, dynamic hint}) => '{"info":{}}';

  @override
  String mainGetAppNameSync({dynamic hint}) => 'Técnico';

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  Future<bool> optionSynced({dynamic hint}) async => false;

  @override
  Future<void> mainLoadRecentPeers({dynamic hint}) async {}

  @override
  Future<void> mainLoadFavPeers({dynamic hint}) async {}

  @override
  Future<void> queryOnlines({required List<String> ids, dynamic hint}) async {
    queriedOnlineIds.add(ids);
  }

  @override
  Future<bool> mainIsUsingPublicServer({dynamic hint}) async => false;

  @override
  Future<bool> mainPeerHasPassword({required String id, dynamic hint}) async =>
      false;

  @override
  Future<String> mainGetPeerOption(
          {required String id, required String key, dynamic hint}) async =>
      '';
}

void main() {
  late _Binding binding;

  setUpAll(() async {
    isTest = true;
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  setUp(() {
    peerSearchText.value = '';
  });

  Future<void> pumpCarteira(WidgetTester tester,
      {bool showRecentAndFavorites = false}) async {
    // The desktop home shows dialogs in the navigator's overlay.
    gFFI.dialogManager.setOverlayState(OverlayKeyState());
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      home: ChangeNotifierProvider<PeerTabModel>.value(
        value: gFFI.peerTabModel,
        child: Scaffold(
            body: CarteiraPeersView(
                showRecentAndFavorites: showRecentAndFavorites)),
      ),
    ));
    await tester.pump();
  }

  // The same names also show in the tree behind the dialog.
  Finder menuItem(String text) => find.descendant(
      of: find.byType(MenuItemButton), matching: find.text(text));

  Future<void> pickFromDropdown(
      WidgetTester tester, String key, String option) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // A long list scrolls inside the menu.
    await tester.ensureVisible(menuItem(option).last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(menuItem(option).hitTestable(), findsOneWidget);
    await tester.tap(menuItem(option).hitTestable());
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
  }

  Future<void> toggleFolder(WidgetTester tester, String name) async {
    final arrow = find.byTooltip(name);
    await tester.ensureVisible(arrow);
    await tester.tap(arrow);
    await tester.pumpAndSettle();
  }

  for (final openingFirstWindow in [false, true]) {
    testWidgets(
        'segunda máquina da carteira abre uma aba '
        '(primeira janela em criação: $openingFirstWindow)', (tester) async {
      final previousType = desktopType;
      desktopType = DesktopType.main;
      addTearDown(() {
        desktopType = previousType;
        rustDeskWinManager.clearWindowType(WindowType.RemoteDesktop);
      });
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const windows = MethodChannel('mixin.one/flutter_multi_window');
      const messages = MethodChannel('mixin.one/flutter_multi_window_channel');
      final createdFor = <String>[];
      final addedTabs = <(int, String)>[];
      final firstWindow = Completer<int>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(windows, (call) async {
        if (call.method == 'createWindow') {
          createdFor.add(jsonDecode(call.arguments)['id'] as String);
          return createdFor.length == 1 ? await firstWindow.future : 2;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(messages, (call) async {
        if (call.method == kWindowEventNewRemoteDesktop) {
          addedTabs.add((
            call.arguments['targetWindowId'] as int,
            jsonDecode(call.arguments['arguments'])['id'] as String,
          ));
        }
        return false;
      });
      const group = 'Loja de testes de conexão';
      final model = gFFI.carteiraModel;
      model.addPeer('100001', 'Caixa A', group);
      model.addPeer('100002', 'Caixa B', group);
      await pumpCarteira(tester);
      await toggleFolder(tester, group);
      Future<void> connectTo(String alias) async {
        final row = find
            .ancestor(of: find.text(alias), matching: find.byType(InkWell))
            .first;
        await tester.tap(
            find.descendant(of: row, matching: find.text('Connect')));
        await tester.pump(kDoubleTapTimeout);
        await tester.pump();
      }
      await connectTo('Caixa A');
      if (!openingFirstWindow) {
        firstWindow.complete(1);
        await tester.pump();
      }
      await connectTo('Caixa B');
      if (openingFirstWindow) firstWindow.complete(1);
      await tester.pump();
      model.removePeer('100001');
      model.removePeer('100002');
      model.removeGroup(group);
      await unmount(tester);
      expect(createdFor, ['100001']);
      expect(addedTabs, [(1, '100002')]);
    }, skip: !isDesktop || kStartXDevEdition != 'technician');
  }

  testWidgets('menu do dispositivo edita o apelido salvo na carteira',
      (tester) async {
    const id = 't-rename-1';
    const group = 'Loja / Filial';
    final model = gFFI.carteiraModel;
    model.addPeer(id, 'Caixa antigo', group);
    addTearDown(() => model.removePeer(id));
    await pumpCarteira(tester);
    await toggleFolder(tester, 'Loja');
    await toggleFolder(tester, 'Filial');
    final row = find.ancestor(
        of: find.text('Caixa antigo'), matching: find.byType(InkWell)).first;
    await tester.tap(find.descendant(of: row, matching: find.byTooltip('More')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    final name = find.byType(TextFormField);
    expect(tester.widget<TextFormField>(name).controller!.text, 'Caixa antigo');
    await tester.enterText(name, 'Caixa novo');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Caixa novo'), findsOneWidget);
    final saved = CarteiraData.deserialize(binding.options[kOptionCarteiraData]!)
        .peerById(id)!;
    expect(saved.alias, 'Caixa novo');
    expect(saved.groupName, group);
    await unmount(tester);
  });

  testWidgets('linha acompanha a presença confirmada do ID cadastrado',
      (tester) async {
    final model = gFFI.carteiraModel;
    const savedId = '123 456\u00a0789/r';
    const queryId = '123456789';
    await pumpCarteira(tester);
    model.addPeer(savedId, 'Caixa Online', 'Loja Online');
    await tester.pump();
    expect(binding.queriedOnlineIds.expand((ids) => ids), contains(queryId));
    await toggleFolder(tester, 'Loja Online');
    expect(find.text('Caixa Online'), findsOneWidget);
    final row = find
        .ancestor(of: find.text('Caixa Online'), matching: find.byType(InkWell))
        .first;
    Finder cell(String text) =>
        find.descendant(of: row, matching: find.text(text));
    expect(cell('Sem confirmação'), findsOneWidget);
    expect(cell('—'), findsOneWidget);

    Future<void> reply(bool online, {bool confirmed = true}) async {
      await platformFFI.tryHandle({
        'name': 'callback_query_onlines',
        'onlines': online ? queryId : '',
        'offlines': online ? '' : queryId,
        'confirmed': confirmed.toString(),
      });
      await tester.pump();
    }

    await reply(true);
    expect(find.text('1/1 online'), findsOneWidget);
    model.addGroup('Nova filial');
    await tester.pump();
    expect(cell('Online'), findsOneWidget);
    await reply(false);
    expect(cell('Offline'), findsOneWidget);
    await reply(false, confirmed: false);
    expect(cell('Sem confirmação'), findsOneWidget);
    await reply(true);
    await tester.pump(const Duration(seconds: 41));
    expect(cell('Sem confirmação'), findsOneWidget);
    model.removePeer(savedId);
    model.removeGroup('Nova filial');
    await unmount(tester);
  });

  testWidgets('grupo de redes reúne filiais e recolhe sem esconder outras redes',
      (tester) async {
    final model = gFFI.carteiraModel;
    gFFI.recentPeersModel.peers = [Peer.fromJson({'id': 't-recent-header'})];
    addTearDown(() => gFFI.recentPeersModel.peers = []);
    model.addPeer('section-a', 'Caixa do litoral', 'Rede A / Matriz');
    model.addPeer('section-b', 'Caixa da serra', 'Rede B');
    await pumpCarteira(tester, showRecentAndFavorites: true);
    await tester.tap(find.text('Novo grupo de redes'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    await tester.enterText(find.descendant(of: dialog, matching: find.byType(TextField)), 'Litoral');
    await tester.tap(find.descendant(of: dialog, matching: find.text('Rede A')));
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    final recent = find.text('Recent sessions');
    for (final label in ['Litoral', 'Redes sem grupo']) {
      final title = find.text(label);
      expect(tester.getTopLeft(title).dx, tester.getTopLeft(recent).dx);
      expect(tester.widget<Text>(title).style, tester.widget<Text>(recent).style);
      final header = find.ancestor(of: title, matching: find.byType(InkWell)).first;
      expect(tester.getSize(header).height, 40);
      expect(find.descendant(of: header, matching: find.text('—/1 online')),
          findsOneWidget);
    }
    expect(find.text('Matriz'), findsNothing);
    expect(find.text('Caixa da serra'), findsNothing);
    await toggleFolder(tester, 'Rede A');
    await toggleFolder(tester, 'Rede B');
    expect(find.text('Caixa do litoral'), findsNothing);
    await toggleFolder(tester, 'Matriz');
    expect(find.text('Caixa do litoral'), findsOneWidget);
    await tester.tap(find.text('Litoral'));
    await tester.pumpAndSettle();
    expect(find.text('Caixa do litoral'), findsNothing);
    expect(find.text('Caixa da serra'), findsOneWidget);
    peerSearchText.value = 'Caixa do litoral';
    await tester.pump();
    expect(find.text('Caixa do litoral'), findsOneWidget);
    expect(model.groupOf('section-a'), 'Rede A / Matriz');
    peerSearchText.value = '';
    await tester.pump();
    await tester.tap(find.byTooltip('Editar grupo de redes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desfazer grupo'));
    await tester.pumpAndSettle();
    expect(find.text('Litoral'), findsNothing);
    expect(find.text('Caixa do litoral'), findsOneWidget);
    await unmount(tester);
    model.removePeer('section-a');
    model.removePeer('section-b');
    model.removeGroup('Rede A');
  });

  testWidgets('redes começam fechadas e a busca preserva a expansão manual',
      (tester) async {
    const longAlias = 'Caixa Sul com um nome bem comprido para cortar';
    final model = gFFI.carteiraModel;
    model.addPeer('t-tree-1', 'Caixa Norte', 'Grupo Norte / Filial Centro');
    model.addPeer('t-tree-2', longAlias, 'Grupo Sul');
    await pumpCarteira(tester);
    expect(find.text('Grupo Norte'), findsOneWidget);
    expect(find.text('Filial Centro'), findsNothing);
    expect(find.text('Caixa Norte'), findsNothing);
    expect(find.text(longAlias), findsNothing);
    await toggleFolder(tester, 'Grupo Norte');
    expect(find.text('Filial Centro'), findsOneWidget);
    expect(find.text('Caixa Norte'), findsNothing);
    await toggleFolder(tester, 'Filial Centro');
    expect(find.text('Caixa Norte'), findsOneWidget);
    expect(find.text(longAlias), findsNothing);

    await toggleFolder(tester, 'Grupo Sul');
    await toggleFolder(tester, 'Grupo Norte');
    expect(find.text('Filial Centro'), findsNothing);
    expect(find.text('Caixa Norte'), findsNothing);
    expect(find.text(longAlias), findsOneWidget);

    peerSearchText.value = 'Caixa Norte';
    await tester.pump();
    expect(find.text('Caixa Norte'), findsOneWidget);
    expect(find.text(longAlias), findsNothing);
    peerSearchText.value = '';
    await tester.pump();
    expect(find.text('Caixa Norte'), findsNothing);
    expect(find.text(longAlias), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Dispositivos mostra Conexões recentes e Favoritos no topo',
      (tester) async {
    gFFI.recentPeersModel.peers = [
      Peer.fromJson({'id': 't-rec-1', 'alias': 'Caixa Recente'})
    ];
    gFFI.favoritePeersModel.peers = [
      Peer.fromJson({'id': 't-fav-1', 'alias': 'Caixa Favorita'})
    ];
    addTearDown(() {
      gFFI.recentPeersModel.peers = [];
      gFFI.favoritePeersModel.peers = [];
    });

    await pumpCarteira(tester, showRecentAndFavorites: true);
    expect(find.text('Recent sessions'), findsOneWidget);
    expect(find.text('Caixa Recente'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
    expect(find.text('Caixa Favorita'), findsOneWidget);
    await unmount(tester);

    await pumpCarteira(tester);
    expect(find.text('Recent sessions'), findsNothing);
    expect(find.text('Caixa Recente'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Adicionar à carteira cria rede e filial e permite mover depois',
      (tester) async {
    await pumpCarteira(tester);
    final peer = Peer.fromJson({'id': 't-add-1', 'alias': 'Caixa Nova'});
    showCarteiraGroupDialog(peer);
    await tester.pump();
    expect(find.text('Add to wallet'), findsOneWidget);

    await pickFromDropdown(tester, 'carteira-rede', '+ Nova rede…');
    await tester.enterText(
        find.widgetWithText(TextField, 'Nome da nova rede'), 'Cliente Novo');
    await pickFromDropdown(tester, 'carteira-filial', '+ Nova filial…');
    await tester.enterText(
        find.widgetWithText(TextField, 'Nome da nova filial'), 'Matriz');
    await tester.tap(find.text('OK'));
    await tester.pump();
    expect(gFFI.carteiraModel.contains('t-add-1'), isTrue);
    expect(gFFI.carteiraModel.groupOf('t-add-1'), 'Cliente Novo / Matriz');
    showCarteiraGroupDialog(peer);
    await tester.pump();
    expect(find.text('Move to group'), findsOneWidget);
    await pickFromDropdown(tester, 'carteira-filial', 'Direto na rede');
    await tester.tap(find.text('OK'));
    await tester.pump();
    expect(gFFI.carteiraModel.groupOf('t-add-1'), 'Cliente Novo');
    await tester.pump(const Duration(milliseconds: 500));
    await unmount(tester);
  });

  testWidgets('arrastar um dispositivo para outro grupo muda o grupo dele',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = gFFI.carteiraModel;
    model.addPeer('t-dnd-1', 'Caixa Arrastada', 'Grupo Origem');
    model.addPeer('t-dnd-2', 'Caixa Destino', 'Grupo Destino');
    await pumpCarteira(tester);
    await toggleFolder(tester, 'Grupo Origem');

    final gesture = await tester.startGesture(
        tester.getCenter(find.text('Caixa Arrastada')),
        kind: PointerDeviceKind.mouse);
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.text('Grupo Destino')));
    await tester.pump();
    await gesture.up();
    // Lets the row's double-tap timer expire before the tree is disposed.
    await tester.pump(const Duration(milliseconds: 500));
    expect(model.groupOf('t-dnd-1'), 'Grupo Destino');
    await unmount(tester);
  });

  testWidgets('arrastar a partir do botão Conectar não move o dispositivo',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = gFFI.carteiraModel;
    model.addPeer('t-btn-1', 'Caixa do Botão', 'Grupo Botão');
    model.addPeer('t-btn-2', 'Caixa Alvo', 'Grupo Alvo');
    await pumpCarteira(tester);
    await toggleFolder(tester, 'Grupo Botão');

    final row = find
        .ancestor(of: find.text('Caixa do Botão'), matching: find.byType(InkWell))
        .first;
    final gesture = await tester.startGesture(
        tester.getCenter(find.descendant(of: row, matching: find.text('Connect'))),
        kind: PointerDeviceKind.mouse);
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.text('Grupo Alvo')));
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(model.groupOf('t-btn-1'), 'Grupo Botão');
    await unmount(tester);
  });

  testWidgets('Nova rede e Nova filial nascem vazias, e Excluir tira a vazia',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpCarteira(tester);

    await tester.tap(find.text('Nova rede'));
    await tester.pump();
    await tester.enterText(
        find.widgetWithText(TextField, 'Nome da rede'), 'Rede Sem Máquina');
    await tester.tap(find.text('OK'));
    await tester.pump();
    expect(find.text('Rede Sem Máquina'), findsOneWidget);

    Finder menuOf(String group) => find.descendant(
        of: find
            .ancestor(of: find.text(group), matching: find.byType(InkWell))
            .first,
        matching: find.byTooltip('Opções do grupo'));
    await tester.tap(menuOf('Rede Sem Máquina'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Nova filial'));
    await tester.pump(const Duration(milliseconds: 300));
    // The dialog opens only after the menu route has finished closing.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
        find.widgetWithText(TextField, 'Filial 1'), 'Filial Vazia');
    await tester.tap(find.text('OK'));
    await tester.pump();
    await toggleFolder(tester, 'Rede Sem Máquina');
    expect(find.text('Filial Vazia'), findsOneWidget);
    expect(gFFI.carteiraModel.groups,
        contains('Rede Sem Máquina / Filial Vazia'));

    await tester.tap(menuOf('Filial Vazia'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Excluir'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Excluir filial "Filial Vazia"?'), findsOneWidget);
    await tester.tap(find.text('Excluir').last);
    await tester.pumpAndSettle();
    expect(find.text('Filial Vazia'), findsNothing);
    expect(find.text('Rede Sem Máquina'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Nova rede já cria várias filiais, e o + acrescenta linhas',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpCarteira(tester);

    await tester.tap(find.text('Nova rede'));
    await tester.pump();
    await tester.enterText(
        find.widgetWithText(TextField, 'Nome da rede'), 'Rede Várias');
    await tester.enterText(find.widgetWithText(TextField, 'Filial 1'), 'Centro');
    await tester.tap(find.text('Adicionar filial'));
    await tester.pump();
    // The floating label sits on the top border: without a gap it covers the field above.
    final above = tester.getRect(find.widgetWithText(TextField, 'Filial 1'));
    final below = tester.getRect(find.widgetWithText(TextField, 'Filial 2'));
    expect(below.top - above.bottom, greaterThanOrEqualTo(12));
    await tester.enterText(find.widgetWithText(TextField, 'Filial 2'), 'Norte');
    await tester.tap(find.text('Adicionar filial'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pump();

    expect(
        gFFI.carteiraModel.groups.where((g) => g.startsWith('Rede Várias')),
        ['Rede Várias', 'Rede Várias / Centro', 'Rede Várias / Norte']);
    expect(find.text('Centro'), findsNothing);
    await toggleFolder(tester, 'Rede Várias');
    expect(find.text('Centro'), findsOneWidget);
    expect(find.text('Norte'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await unmount(tester);
  });

  testWidgets('em tela de celular a linha mostra o nome sem estourar',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    gFFI.carteiraModel
        .addPeer('t-phone-1', 'Caixa do celular', 'Empresa Celular / Filial');
    await pumpCarteira(tester);
    await toggleFolder(tester, 'Empresa Celular');
    await toggleFolder(tester, 'Filial');
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('Caixa do celular')).width,
        greaterThan(40));
    await unmount(tester);
  });

  testWidgets('busca sem resultado mostra vazio de busca, não o estado de carteira vazia',
      (tester) async {
    final model = gFFI.carteiraModel;
    model.addPeer('t-search-1', 'Caixa Busca', 'Grupo Busca');
    await pumpCarteira(tester);
    await toggleFolder(tester, 'Grupo Busca');
    expect(find.text('Caixa Busca'), findsOneWidget);

    peerSearchText.value = 'zzz-sem-match';
    await tester.pump();
    expect(find.text('Caixa Busca'), findsNothing);
    expect(find.text('Empty'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Adicionar dispositivo escolhe a rede e mostra só as filiais dela',
      (tester) async {
    final model = gFFI.carteiraModel;
    model.addPeer('t-auto-1', 'Caixa Auto', 'Padaria Sugestao / Centro');
    model.addGroup('Padaria Sugestao / Bairro');
    model.addGroup('Outra Rede / Filial Alheia');
    await pumpCarteira(tester);

    await tester.scrollUntilVisible(find.text('Add device'), 120,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
    await tester.tap(find.text('Add device'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'ID'), 't-auto-2');
    await pickFromDropdown(tester, 'carteira-rede', 'Padaria Sugestao');
    await tester.tap(find.byKey(const Key('carteira-filial')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(menuItem('Filial Alheia'), findsNothing);
    await tester.ensureVisible(menuItem('Centro').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(menuItem('Centro').hitTestable(), findsOneWidget);
    await tester.tap(menuItem('Centro').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pump();
    expect(model.groupOf('t-auto-2'), 'Padaria Sugestao / Centro');
    await tester.pump(const Duration(milliseconds: 500));
    await unmount(tester);
  });

  testWidgets('Editar filial move para outra rede e Excluir rede com dispositivos move para Sem rede',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = gFFI.carteiraModel;
    await model.addPeer('t-mv-1', 'Caixa Move', 'Origem / Filial X');
    await model.addGroup('Destino');
    addTearDown(() async {
      await model.removePeer('t-mv-1');
      await model.removeGroup('Origem', deleteDevices: true);
      await model.removeGroup('Destino', deleteDevices: true);
    });
    await pumpCarteira(tester);
    await toggleFolder(tester, 'Origem');

    Finder menuOf(String group) => find.descendant(
        of: find
            .ancestor(of: find.text(group), matching: find.byType(InkWell))
            .first,
        matching: find.byTooltip('Opções do grupo'));

    // Move branch "Filial X" from "Origem" to "Destino" via "Editar filial".
    await tester.tap(menuOf('Filial X'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar filial'));
    await tester.pumpAndSettle();
    await pickFromDropdown(tester, 'editar-filial-rede', 'Destino');
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(model.groupOf('t-mv-1'), 'Destino / Filial X');

    // Delete "Destino" (which has 1 device) choosing "Mover para Sem rede e excluir".
    await tester.tap(menuOf('Destino'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir rede "Destino"?'), findsOneWidget);
    await tester.tap(find.text('Excluir').last);
    await tester.pumpAndSettle();
    expect(model.groupOf('t-mv-1'), '');
    expect(model.groups, isNot(contains('Destino')));
    await unmount(tester);
  });
}
