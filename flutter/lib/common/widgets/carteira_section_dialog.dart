import 'package:flutter/material.dart';

import '../../models/carteira_model.dart';
import 'carteira_group_picker.dart';

class CarteiraSectionDialog extends StatefulWidget {
  final CarteiraModel model;
  final String? previous;

  const CarteiraSectionDialog({super.key, required this.model, this.previous});

  @override
  State<CarteiraSectionDialog> createState() => _CarteiraSectionDialogState();
}

class _CarteiraSectionDialogState extends State<CarteiraSectionDialog> {
  late final _name = TextEditingController(text: widget.previous);
  late final _selected = <String>{
    if (widget.previous != null)
      ...?widget.model.networkSections[widget.previous!],
  };
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save({bool dissolve = false}) async {
    final model = widget.model;
    if (_saving || model.syncing.value) return;
    final signedIn = model.account.value != null;
    final name = _name.text.trim();
    if (!dissolve) {
      if (name.isEmpty) {
        setState(() => _error = 'Informe um nome para o grupo.');
        return;
      }
      if (widget.previous != name && model.networkSections.containsKey(name)) {
        setState(() => _error = 'Já existe um grupo com esse nome.');
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (dissolve) {
        await model.removeNetworkSection(widget.previous!);
      } else {
        await model.saveNetworkSection(name, _selected,
            previous: widget.previous);
      }
      if (!mounted) return;
      final stored = model.networkSections[name];
      final saved = dissolve
          ? !model.networkSections.containsKey(widget.previous)
          : stored != null &&
              stored.length == _selected.length &&
              stored.containsAll(_selected);
      if (!saved || (signedIn && model.syncError.value != null)) {
        setState(() => _error =
            model.syncError.value ?? 'Não foi possível salvar o grupo.');
      } else {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível salvar o grupo.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final networks = carteiraNetworks(widget.model.groups);
    final owners = {
      for (final entry in widget.model.networkSections.entries)
        for (final network in entry.value) network: entry.key,
    };
    return AlertDialog(
      title: Text(widget.previous == null
          ? 'Novo grupo de redes'
          : 'Editar grupo de redes'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _name,
              autofocus: true,
              enabled: !_saving,
              decoration: InputDecoration(
                  labelText: 'Nome do grupo', errorText: _error),
            ),
            for (final network in networks)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(network),
                subtitle: owners[network] != null &&
                        owners[network] != widget.previous
                    ? Text('Grupo atual: ${owners[network]}')
                    : null,
                value: _selected.contains(network),
                onChanged: _saving
                    ? null
                    : (checked) => setState(() {
                          if (checked == true) {
                            _selected.add(network);
                          } else {
                            _selected.remove(network);
                          }
                        }),
              ),
          ]),
        ),
      ),
      actions: [
        if (widget.previous != null)
          TextButton(
              onPressed: _saving ? null : () => _save(dissolve: true),
              child: const Text('Desfazer grupo')),
        TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: _saving ? null : () => _save(),
            child: const Text('Salvar')),
      ],
    );
  }
}
