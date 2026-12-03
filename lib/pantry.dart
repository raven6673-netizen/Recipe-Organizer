import 'package:flutter/material.dart';

import 'pantry_database.dart';

enum _Filter { all, attention, empty }

class Pantry extends StatefulWidget {
  const Pantry({super.key});
  @override
  State<Pantry> createState() => _PantryState();
}

class _PantryState extends State<Pantry> {
  List<PantryItem> _items = [];
  var _loading = true, _failed = false, _removing = false;
  var _query = '';
  var _filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = await PantryStore.open();
      final result = db.load();
      if (mounted) setState(() { _items = result; _loading = false; _failed = false; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _failed = true; });
    }
  }

  Future<void> _edit([PantryItem? item]) async {
    final changed = await showDialog<bool>(context: context,
        builder: (context) => _PantryEditor(item: item));
    if (mounted && changed == true) await _load();
  }

  Future<void> _remove(PantryItem item) async {
    if (item.id == null || _removing) return;
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Remove pantry item?'),
      content: Text('Remove ${item.name} from your pantry?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
      ],
    ));
    if (!mounted || confirmed != true) return;
    setState(() => _removing = true);
    try {
      final db = await PantryStore.open();
      db.remove(item.id!);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not remove the pantry item.')));
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed) {
      return Column(children: [
        const Text('Could not open the local pantry. Existing data was not changed.'),
        TextButton(onPressed: _load, child: const Text('Retry')),
      ]);
    }
    final now = DateTime.now();
    final visible = _items.where((item) {
      if (!item.matches(_query)) return false;
      return switch (_filter) {
        _Filter.all => true,
        _Filter.attention => item.expiryOn(now) == PantryExpiry.soon || item.expiryOn(now) == PantryExpiry.past,
        _Filter.empty => item.quantity == 0,
      };
    }).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FilledButton.icon(onPressed: _removing ? null : () => _edit(),
          icon: const Icon(Icons.add), label: const Text('Add pantry item')),
      const SizedBox(height: 12),
      TextField(onChanged: (value) => setState(() => _query = value),
          decoration: const InputDecoration(labelText: 'Search pantry', prefixIcon: Icon(Icons.search))),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final (key, label) in [( _Filter.all, 'All items'), (_Filter.attention, 'Expiry attention'), (_Filter.empty, 'Out of stock')])
          ChoiceChip(label: Text(label), selected: _filter == key,
              onSelected: (_) => setState(() => _filter = key)),
      ]),
      if (visible.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Text(
          _items.isEmpty ? 'Your pantry is empty. Add what you have on hand.' : 'No pantry items match.',
        )),
      for (final item in visible)
        Card(child: ListTile(
          onTap: _removing ? null : () => _edit(item),
          title: Text(item.name),
          subtitle: Text([
            item.displayQuantity,
            if (item.location.isNotEmpty) item.location,
            if (item.expiry != null) switch (item.expiryOn(now)) {
              PantryExpiry.past => 'Past date: ${item.expiry}',
              PantryExpiry.soon => 'Date approaching: ${item.expiry}',
              _ => 'Date: ${item.expiry}',
            },
          ].join(' • ')),
          trailing: IconButton(tooltip: 'Remove ${item.name}', icon: const Icon(Icons.delete_outline),
              onPressed: _removing ? null : () => _remove(item)),
        )),
    ]);
  }
}

class _PantryEditor extends StatefulWidget {
  const _PantryEditor({required this.item});
  final PantryItem? item;
  @override
  State<_PantryEditor> createState() => _PantryEditorState();
}

class _PantryEditorState extends State<_PantryEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.item?.name);
  late final _quantity = TextEditingController(text: widget.item?.quantity.toString() ?? '1');
  late final _unit = TextEditingController(text: widget.item?.unit);
  late final _location = TextEditingController(text: widget.item?.location);
  late String? _expiry = widget.item?.expiry;
  var _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    _unit.dispose();
    _location.dispose();
    super.dispose();
  }

  double? _parseAmount() {
    final text = _quantity.text.trim();
    if (!RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(text)) return null;
    final value = double.tryParse(text);
    if (value == null || !value.isFinite || value > 1000000000) return null;
    return value;
  }

  Future<void> _date() async {
    final current = DateTime.now();
    final date = await showDatePicker(context: context,
        initialDate: DateTime.tryParse(_expiry ?? '') ?? current,
        firstDate: DateTime(1900), lastDate: DateTime(2200, 12, 31));
    if (mounted && date != null) setState(() => _expiry = PantryItem.dateKey(date));
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() { _saving = true; _error = null; });
    try {
      final db = await PantryStore.open();
      db.put(PantryItem(id: widget.item?.id, name: _name.text, quantity: _parseAmount()!,
          unit: _unit.text, location: _location.text, expiry: _expiry));
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() { _saving = false; _error = 'Could not save. Try again.'; });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.item == null ? 'Add pantry item' : 'Edit pantry item'),
    content: SingleChildScrollView(child: Form(
      key: _form,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(controller: _name, maxLength: 120, enabled: !_saving,
          decoration: const InputDecoration(labelText: 'Item name'),
          validator: (value) => value == null || value.trim().isEmpty ? 'Enter an item name' : null),
        TextFormField(controller: _quantity, enabled: !_saving, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Quantity'),
          validator: (_) => _parseAmount() == null ? 'Enter a nonnegative number' : null),
        TextFormField(controller: _unit, enabled: !_saving, maxLength: 40,
          decoration: const InputDecoration(labelText: 'Unit', hintText: 'e.g. oz, jars')),
        TextFormField(controller: _location, enabled: !_saving, maxLength: 80,
          decoration: const InputDecoration(labelText: 'Storage location', hintText: 'e.g. fridge')),
        Wrap(children: [
          TextButton(onPressed: _saving ? null : _date, child: Text(_expiry ?? 'Add expiry date')),
          if (_expiry != null)
            TextButton(onPressed: _saving ? null : () => setState(() => _expiry = null), child: const Text('Clear date')),
        ]),
        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ]),
    )),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _saving ? null : _save, child: const Text('Save item')),
    ],
  );
}
