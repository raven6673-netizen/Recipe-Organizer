import 'package:flutter/material.dart';

import 'grocery_checklist.dart';

class GroceryChecklistPage extends StatefulWidget {
  const GroceryChecklistPage({super.key, required this.monday, required this.store});
  final DateTime monday;
  final GroceryChecklistStore store;

  @override
  State<GroceryChecklistPage> createState() => _GroceryChecklistPageState();
}

class _GroceryChecklistPageState extends State<GroceryChecklistPage> {
  late Future<GroceryWeek> _items = widget.store.load(widget.monday);
  bool _busy = false;

  void _reload() => setState(() => _items = widget.store.load(widget.monday));

  Future<void> _mark(GroceryLine item, bool checked) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.store.mark(widget.monday, item.key, checked);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t update this checkmark. The list was reloaded.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _items = widget.store.load(widget.monday);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final last = widget.monday.add(const Duration(days: 6));
    return Scaffold(
      appBar: AppBar(title: const Text('Grocery checklist')),
      body: FutureBuilder<GroceryWeek>(
        future: _items,
        builder: (context, snapshot) {
          final result = snapshot.data;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('${dates.formatShortDate(widget.monday)} to ${dates.formatShortDate(last)}',
                  style: Theme.of(context).textTheme.titleLarge),
              const Text('Amounts are kept as written. Repeated lines show the number of uses; pantry stock is not subtracted.'),
              const SizedBox(height: 12),
              if (_busy || snapshot.connectionState != ConnectionState.done)
                const LinearProgressIndicator(),
              if (snapshot.hasError) ...[
                const Text('Could not read planned ingredients.'),
                TextButton(onPressed: _reload, child: const Text('Retry')),
              ] else if (result != null) ...[
                if (result.unavailableMeals != 0)
                  Text('${result.unavailableMeals} planned meals are missing a recipe.'),
                if (result.mealsWithoutIngredients != 0)
                  Text('${result.mealsWithoutIngredients} planned meals list no ingredients.'),
                if (result.lines.isEmpty)
                  const Text('No ingredients yet. Schedule a recipe with ingredients in Planner.')
                else ...[
                  Text('${result.lines.where((item) => item.checked).length} of ${result.lines.length} checked'),
                  for (final item in result.lines)
                    CheckboxListTile(
                      key: ValueKey(item.key),
                      title: Text(item.text),
                      subtitle: Text([
                        if (item.uses > 1) '${item.uses} uses',
                        ...item.recipes,
                      ].join(' · ')),
                      contentPadding: EdgeInsets.zero,
                      value: item.checked,
                      onChanged: _busy ? null : (checked) => _mark(item, checked == true),
                    ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}
