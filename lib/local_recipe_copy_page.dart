import 'package:flutter/material.dart';

import 'household_share_plan.dart';
import 'local_households.dart';
import 'local_recipe_copy.dart';

class LocalRecipeCopyPage extends StatefulWidget {
  const LocalRecipeCopyPage({super.key, required this.households, this.service});

  final LocalHouseholds households;
  final LocalRecipeCopy? service;

  @override
  State<LocalRecipeCopyPage> createState() => _LocalRecipeCopyPageState();
}

class _LocalRecipeCopyPageState extends State<LocalRecipeCopyPage> {
  late final _service = widget.service ?? LocalRecipeCopy(widget.households);
  late final _source = widget.households.active;
  late Future<LocalRecipeSnapshot> _snapshot = _service.load(_source.id);
  final _selected = <String>{};
  LocalHousehold? _destination;
  bool _busy = false;
  String? _status;

  void _refresh() {
    setState(() {
      _selected.clear();
      _snapshot = _service.load(_source.id);
    });
  }

  Future<void> _review(ShareSource source) async {
    final target = _destination;
    if (_busy || target == null || _selected.isEmpty) return;
    final plan = HouseholdSharePlan(
      source: source,
      destination: ShareDestination(target.id.toString(), target.name),
      selections: _selected,
    );
    final approved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _RecipeCopyReview(plan: plan)),
    );
    if (!mounted || approved != true) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final result = await _service.copy(plan);
      if (!mounted) return;
      setState(() {
        _selected.clear();
        _status = 'Copied ${result.copied} to ${target.name}. '
            '${result.skipped} previously copied and left unchanged.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _status =
          'No recipes copied. Reload the source and review again.');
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
        appBar: AppBar(title: const Text('Copy recipes on this device')),
        body: FutureBuilder<LocalRecipeSnapshot>(
          future: _snapshot,
          builder: (context, snapshot) {
            final data = snapshot.data;
            final records = data?.source.records ?? const <ShareRecord>[];
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text('From: ${_source.name}'),
                const Text('This copies recipe text on this device only. Nothing is uploaded.'),
                const SizedBox(height: 12),
                if (targets.isEmpty)
                  const Text('Add another profile in Local households, then switch back to the source household before copying.')
                else
                  InputDecorator(
                    decoration: const InputDecoration(labelText: 'Destination household'),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<LocalHousehold>(
                        key: const ValueKey('local-copy-destination'),
                        isExpanded: true,
                        hint: const Text('Choose a local household'),
                        value: _destination,
                        items: [
                          for (final target in targets)
                            DropdownMenuItem(
                              value: target,
                              child: Text(target.name, overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: _busy ? null : (target) => setState(() {
                          _destination = target;
                          _selected.clear();
                          _status = null;
                        }),
                      ),
                    ),
                  ),
                if (snapshot.connectionState != ConnectionState.done)
                  const Center(child: CircularProgressIndicator())
                else if (snapshot.hasError)
                  TextButton(onPressed: _refresh, child: const Text('Retry reading recipes'))
                else if (data != null) ...[
                  if (data.unavailable != 0)
                    Text('${data.unavailable} recipes could not be copied within the text limits.'),
                  if (records.isEmpty) const Text('No recipes available to copy.'),
                  if (_destination != null && records.isNotEmpty) ...[
                    Text('${_selected.length} selected. Choose up to ${LocalRecipeCopy.maxSelection}.'),
                    for (final record in records)
                      CheckboxListTile(
                        key: ValueKey('local-copy-${record.id}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(record.title),
                        value: _selected.contains(record.key),
                        onChanged: _busy ||
                                (_selected.length >= LocalRecipeCopy.maxSelection &&
                                    !_selected.contains(record.key))
                            ? null
                            : (selected) => setState(() {
                                  if (selected == true) {
                                    _selected.add(record.key);
                                  } else {
                                    _selected.remove(record.key);
                                  }
                                  _status = null;
                                }),
                      ),
                    FilledButton(
                      onPressed: _busy || _selected.isEmpty
                          ? null : () => _review(data.source),
                      child: const Text('Review selected recipes'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _refresh,
                      child: const Text('Reload source recipes'),
                    ),
                  ],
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

class _RecipeCopyReview extends StatefulWidget {
  const _RecipeCopyReview({required this.plan});
  final HouseholdSharePlan plan;

  @override
  State<_RecipeCopyReview> createState() => _RecipeCopyReviewState();
}

class _RecipeCopyReviewState extends State<_RecipeCopyReview> {
  bool _confirmed = false;

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    return Scaffold(
      appBar: AppBar(title: const Text('Review recipe copy')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('From: ${plan.source.name}'),
          Text('To: ${plan.destination.name}'),
          const Text('Only the displayed titles, ingredients, and steps are copied. Photos, PDFs, notes, timings, and pantry data stay in the source.'),
          for (final record in plan.records)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(record.title, style: Theme.of(context).textTheme.titleMedium),
                    for (final field in ['ingredients', 'steps']) ...[
                      Text(field == 'ingredients' ? 'Ingredients' : 'Steps'),
                      for (final line in record.value.payload![field]! as List)
                        Text(line as String),
                    ],
                  ],
                ),
              ),
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('I reviewed the destination and these recipes'),
            value: _confirmed,
            onChanged: (checked) => setState(() => _confirmed = checked == true),
          ),
          FilledButton(
            onPressed: _confirmed ? () => Navigator.pop(context, true) : null,
            child: const Text('Copy selected recipes'),
          ),
        ],
      ),
    );
  }
}
