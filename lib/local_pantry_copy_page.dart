import 'package:flutter/material.dart';

import 'local_households.dart';
import 'local_pantry_copy.dart';

class LocalPantryCopyPage extends StatefulWidget {
  const LocalPantryCopyPage({super.key, required this.households, this.service});

  final LocalHouseholds households;
  final LocalPantryCopy? service;

  @override
  State<LocalPantryCopyPage> createState() => _LocalPantryCopyPageState();
}

class _LocalPantryCopyPageState extends State<LocalPantryCopyPage> {
  late final _source = widget.households.active;
  late final _service = widget.service ?? LocalPantryCopy(widget.households);
  late Future<List<PantryCopyProduct>> _products = _service.load(_source);
  final _selected = <int>{};
  LocalHousehold? _destination;
  String? _status;
  bool _busy = false;

  void _reload() {
    setState(() {
      _selected.clear();
      _status = null;
      _products = _service.load(_source);
    });
  }

  Future<void> _review(List<PantryCopyProduct> products) async {
    final destination = _destination;
    if (destination == null || _busy || _selected.isEmpty) return;
    final plan = LocalPantryCopyPlan(
      _source, destination, products.where((item) => _selected.contains(item.id)),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Review pantry product copy'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('From: ${plan.source.name}'),
              Text('To: ${plan.destination.name}'),
              const Text('Each new product starts at quantity 0. Existing products are not overwritten.'),
              for (final product in plan.products)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(product.name),
                  subtitle: Text([
                    if (product.brand.isNotEmpty) 'Brand: ${product.brand}',
                    if (product.packageSize.isNotEmpty) 'Package: ${product.packageSize}',
                    if (product.unit.isNotEmpty) 'Unit: ${product.unit}',
                    if (product.barcode != null) 'Barcode: ${product.barcode}',
                  ].join('\n')),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Copy as out of stock'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final result = await _service.copy(plan);
      if (!mounted) return;
      setState(() {
        _selected.clear();
        _status = 'Copied ${result.copied} to ${destination.name}. '
            '${result.skipped} skipped because they already exist or were copied before.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _status =
          'No products copied. Reload the source and review again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final targets = widget.households.profiles
        .where((profile) => profile.id != _source.id)
        .toList();
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Copy pantry products')),
        body: FutureBuilder<List<PantryCopyProduct>>(
          future: _products,
          builder: (context, snapshot) {
            final products = snapshot.data ?? const <PantryCopyProduct>[];
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text('From: ${_source.name}'),
                const Text('Nothing uploads. Stock counts, expiry dates, locations, Nutrition Facts, ingredients, and allergen claims are not copied.'),
                const SizedBox(height: 12),
                if (targets.isEmpty)
                  const Text('Add another profile in Local households, then switch back to the source household.')
                else
                  InputDecorator(
                    decoration: const InputDecoration(labelText: 'Destination household'),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<LocalHousehold>(
                        key: const ValueKey('pantry-copy-destination'),
                        isExpanded: true,
                        hint: const Text('Choose a local household'),
                        value: _destination,
                        items: [
                          for (final profile in targets)
                            DropdownMenuItem(
                              value: profile,
                              child: Text(profile.name, overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: _busy ? null : (value) => setState(() {
                          _destination = value;
                          _selected.clear();
                          _status = null;
                        }),
                      ),
                    ),
                  ),
                if (snapshot.connectionState != ConnectionState.done)
                  const Center(child: CircularProgressIndicator())
                else if (snapshot.hasError)
                  TextButton(onPressed: _reload, child: const Text('Retry reading pantry'))
                else if (products.isEmpty)
                  const Text('No products available to copy.')
                else if (_destination != null) ...[
                  Text('${_selected.length} selected. Choose up to ${LocalPantryCopy.maxSelection}.'),
                  for (final product in products)
                    CheckboxListTile(
                      title: Text(product.name),
                      subtitle: Text([
                        product.brand, product.packageSize, product.barcode ?? '',
                      ].where((value) => value.isNotEmpty).join(' · ')),
                      value: _selected.contains(product.id),
                      onChanged: _busy ||
                              (_selected.length >= LocalPantryCopy.maxSelection &&
                                  !_selected.contains(product.id))
                          ? null
                          : (checked) => setState(() {
                                if (checked == true) {
                                  _selected.add(product.id);
                                } else {
                                  _selected.remove(product.id);
                                }
                                _status = null;
                              }),
                    ),
                  FilledButton(
                    onPressed: _busy || _selected.isEmpty ? null : () => _review(products),
                    child: const Text('Review selected pantry products'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _reload,
                    child: const Text('Reload source pantry'),
                  ),
                ],
                if (_busy) const LinearProgressIndicator(),
                if (_status case final status?)
                  Semantics(liveRegion: true, child: Text(status)),
              ],
            );
          },
        ),
      ),
    );
  }
}
