import 'dart:convert';

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../models/platform_model.dart';
import '../formatter/id_formatter.dart';

enum ConnectionStage {
  searching('Procurando o computador'),
  authorizing('Aguardando autorização'),
  loadingImage('Carregando a imagem');

  const ConnectionStage(this.label);
  final String label;
}

/// Alias, else the hostname learned in an earlier session, else the ID.
String peerDisplayName(String peerId) {
  final alias = bind.mainGetPeerOptionSync(id: peerId, key: 'alias');
  if (alias.isNotEmpty) return alias;
  final hostname = getPeerHostname(peerId);
  return hostname.isEmpty ? formatID(peerId) : hostname;
}

void showConnectionStage(
    OverlayDialogManager dialogManager, String peerId, ConnectionStage stage,
    {String? tag}) {
  dialogManager.show(
    (setState, close, context) => CustomAlertDialog(
      title: null,
      contentBoxConstraints: const BoxConstraints(minWidth: 300, maxWidth: 360),
      content: ConnectionStageContent(
          name: peerDisplayName(peerId), peerId: peerId, stage: stage),
      actions: [
        dialogButton('Cancel', onPressed: closeConnection, isOutline: true),
      ],
      onCancel: closeConnection,
    ),
    tag: tag,
  );
}

class ConnectionStageContent extends StatelessWidget {
  const ConnectionStageContent(
      {super.key,
      required this.name,
      required this.peerId,
      required this.stage});

  final String name;
  final String peerId;
  final ConnectionStage stage;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PeerTitle(name: name, peerId: peerId),
        const SizedBox(height: 20),
        for (final step in ConnectionStage.values) _step(context, step),
      ],
    );
  }

  Widget _step(BuildContext context, ConnectionStage step) {
    final done = step.index < stage.index;
    final current = step == stage;
    final muted = Theme.of(context).hintColor;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        SizedBox(
          width: 20,
          height: 20,
          child: current
              ? const Padding(
                  padding: EdgeInsets.all(2),
                  child: CircularProgressIndicator(strokeWidth: 2.5))
              : Icon(done ? Icons.check_circle : Icons.circle_outlined,
                  size: 20, color: done ? MyTheme.accent : muted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            step.label,
            style: TextStyle(
                fontSize: 15,
                fontWeight: current ? FontWeight.w600 : FontWeight.normal,
                color: current || done ? null : muted),
          ),
        ),
      ]),
    );
  }
}

class _PeerTitle extends StatelessWidget {
  const _PeerTitle({required this.name, required this.peerId});

  final String name;
  final String peerId;

  @override
  Widget build(BuildContext context) {
    final id = formatID(peerId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 21)),
        if (name != id)
          Text(id,
              style:
                  TextStyle(fontSize: 14, color: Theme.of(context).hintColor)),
      ],
    );
  }
}

Future<bool> _canWake(String peerId) async {
  final List peers = jsonDecode(await bind.mainGetLanPeers());
  return peers.any((peer) => peer['id'] == peerId);
}

void showPeerOffline(OverlayDialogManager dialogManager, String peerId,
    {required VoidCallback onRetry}) {
  final canWake = _canWake(peerId).catchError((e) {
    debugPrint('Failed to read LAN peers: $e');
    return false;
  });
  dialogManager.dismissAll();
  dialogManager.show(
    (setState, close, context) => CustomAlertDialog(
      title: null,
      contentBoxConstraints: const BoxConstraints(minWidth: 300, maxWidth: 440),
      content: PeerOfflineContent(
        name: peerDisplayName(peerId),
        peerId: peerId,
        canWake: canWake,
        onWake: () => bind.mainWol(id: peerId),
      ),
      actions: [
        dialogButton('Close', onPressed: closeConnection, isOutline: true),
        dialogButton('Retry', onPressed: onRetry),
      ],
      onSubmit: onRetry,
      onCancel: closeConnection,
    ),
  );
}

class PeerOfflineContent extends StatefulWidget {
  const PeerOfflineContent(
      {super.key,
      required this.name,
      required this.peerId,
      required this.canWake,
      required this.onWake});

  final String name;
  final String peerId;
  final Future<bool> canWake;
  final VoidCallback onWake;

  @override
  State<PeerOfflineContent> createState() => _PeerOfflineContentState();
}

class _PeerOfflineContentState extends State<PeerOfflineContent> {
  bool _wakeSent = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PeerTitle(name: widget.name, peerId: widget.peerId),
        const SizedBox(height: 16),
        const Text('Este computador está desligado ou sem internet.',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        const Text(
            'Confira se ele está ligado, com internet e com o programa aberto.',
            style: TextStyle(fontSize: 15)),
        FutureBuilder<bool>(
          future: widget.canWake,
          builder: (context, snapshot) => snapshot.data != true
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _wakeSent
                      ? const Text(
                          'Pedido para ligar enviado. Espere o computador iniciar e tente de novo.',
                          style: TextStyle(fontSize: 15))
                      : TextButton.icon(
                          onPressed: () {
                            widget.onWake();
                            setState(() => _wakeSent = true);
                          },
                          icon: const Icon(Icons.power_settings_new, size: 18),
                          label: const Text('Ligar computador')),
                ),
        ),
      ],
    );
  }
}

/// Shown behind the dialogs until the first image, instead of a black canvas.
class ConnectionBackdrop extends StatelessWidget {
  const ConnectionBackdrop({super.key});

  @override
  Widget build(BuildContext context) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [MyTheme.brandMid, MyTheme.brandDark],
          ),
        ),
        child: SizedBox.expand(),
      );
}
