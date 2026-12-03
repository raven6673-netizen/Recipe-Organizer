import 'package:flutter/material.dart';

import 'household_share_plan.dart';
import 'household_sync_client.dart';

class HouseholdShareReviewDemo extends StatefulWidget {
  const HouseholdShareReviewDemo({super.key});

  @override
  State<HouseholdShareReviewDemo> createState() => _HouseholdShareReviewDemoState();
}

class _HouseholdShareReviewDemoState extends State<HouseholdShareReviewDemo> {
  final _samples = ShareReviewSamples();
  final _selected = <String>{};
  ShareSource? _source;
  ShareDestination? _destination;
  String? _result;

  bool get _ready => _source != null && _destination != null && _selected.isNotEmpty;

  void _chooseSource(ShareSource? source) {
    setState(() {
      _source = source;
      _selected.clear();
      _result = null;
    });
  }

  void _chooseDestination(ShareDestination? destination) {
    setState(() {
      _destination = destination;
      _selected.clear();
      _result = null;
    });
  }

  Future<void> _review() async {
    if (!_ready) return;
    final plan = HouseholdSharePlan(
      source: _source!, destination: _destination!, selections: _selected,
    );
    final approved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _ShareReviewScreen(plan: plan)),
    );
    if (!mounted || approved != true) return;
    final result = _samples.copy(plan);
    setState(() {
      _selected.clear();
      final copied = result.copied == 1 ? '1 sample record' : '${result.copied} sample records';
      _result = 'Copied $copied. ${result.skipped} already present and not overwritten.';
    });
  }

  Widget _picker<T>({
    required Key key,
    required String label,
    required T? value,
    required List<T> items,
    required String Function(T) title,
    required ValueChanged<T?> onChanged,
  }) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        key: key,
        value: value,
        isExpanded: true,
        hint: const Text('Choose one'),
        items: [
          for (final item in items)
            DropdownMenuItem<T>(
              value: item,
              child: Text(title(item), overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onChanged,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final destination = _destination;
    final received = destination == null
        ? const <ShareRecord>[]
        : _samples.recordsAt(destination);
    return Scaffold(
      appBar: AppBar(title: const Text('Share review demo')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Sample data only. Nothing leaves this device.'),
          const SizedBox(height: 12),
          _picker<ShareSource>(
            key: const ValueKey('share-source'),
            label: 'Copy from',
            value: source, items: _samples.sources,
            title: (item) => item.name, onChanged: _chooseSource,
          ),
          const SizedBox(height: 12),
          _picker<ShareDestination>(
            key: const ValueKey('share-destination'),
            label: 'Copy to',
            value: destination, items: _samples.destinations,
            title: (item) => item.name, onChanged: _chooseDestination,
          ),
          const SizedBox(height: 16),
          if (source != null && destination != null) ...[
            Text('Choose records', style: Theme.of(context).textTheme.titleMedium),
            for (final record in source.records)
              CheckboxListTile(
                key: ValueKey('share-${record.key}'),
                contentPadding: EdgeInsets.zero,
                title: Text(record.title),
                subtitle: Text(record.kind == SyncKind.recipe ? 'Recipe' : 'Pantry item'),
                value: _selected.contains(record.key),
                onChanged: (selected) => setState(() {
                  if (selected == true) {
                    _selected.add(record.key);
                  } else {
                    _selected.remove(record.key);
                  }
                  _result = null;
                }),
              ),
            Text('${_selected.length} selected'),
          ] else
            const Text('Choose both households before selecting records.'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _ready ? _review : null,
            child: const Text('Review selected records'),
          ),
          if (_result case final result?)
            Semantics(liveRegion: true, child: Text(result)),
          if (destination != null) ...[
            const SizedBox(height: 20),
            Text('Sample destination contents', style: Theme.of(context).textTheme.titleMedium),
            if (received.isEmpty) const Text('No sample records copied yet.'),
            for (final record in received) ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check_circle_outline),
              title: Text(record.title),
            ),
          ],
        ],
      ),
    );
  }
}

class _ShareReviewScreen extends StatefulWidget {
  const _ShareReviewScreen({required this.plan});
  final HouseholdSharePlan plan;

  @override
  State<_ShareReviewScreen> createState() => _ShareReviewScreenState();
}

class _ShareReviewScreenState extends State<_ShareReviewScreen> {
  bool _confirmed = false;

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    return Scaffold(
      appBar: AppBar(title: const Text('Review sample copy')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('From: ${plan.source.name}'),
          Text('To: ${plan.destination.name}'),
          Text('Records selected: ${plan.records.length}'),
          const SizedBox(height: 12),
          const Text('Only the fields shown below are included. Photos, scanned labels, allergen settings, and unselected records are excluded. Your source stays unchanged.'),
          for (final record in plan.records) _ExactFields(record: record),
          CheckboxListTile(
            key: const ValueKey('share-confirm'),
            contentPadding: EdgeInsets.zero,
            title: const Text('I reviewed the destination and these exact records'),
            value: _confirmed,
            onChanged: (value) => setState(() => _confirmed = value == true),
          ),
          FilledButton(
            onPressed: _confirmed ? () => Navigator.pop(context, true) : null,
            child: const Text('Copy selected sample records'),
          ),
        ],
      ),
    );
  }
}

class _ExactFields extends StatelessWidget {
  const _ExactFields({required this.record});
  final ShareRecord record;

  @override
  Widget build(BuildContext context) {
    final fields = record.value.payload!;
    final isRecipe = record.kind == SyncKind.recipe;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(record.title, style: Theme.of(context).textTheme.titleMedium),
            if (isRecipe) ...[
              const Text('Ingredients'),
              for (final line in fields['ingredients']! as List) Text(line as String),
              const Text('Steps'),
              for (final line in fields['steps']! as List) Text(line as String),
            ] else ...[
              Text('Quantity: ${fields['quantity']}'),
              Text('Unit: ${fields['unit']}'),
            ],
          ],
        ),
      ),
    );
  }
}
