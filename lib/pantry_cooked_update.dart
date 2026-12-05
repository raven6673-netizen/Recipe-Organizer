import 'package:flutter/material.dart';

import 'pantry_database.dart';
import 'pantry_recipe_match.dart';

/// An in-stock pantry product and the recipe lines that use it.
typedef PantryUse = ({PantryItem item, List<String> lines});

/// The in-stock pantry products a recipe's ingredient lines refer to.
/// Products with the same name are listed separately, so the cook picks
/// which jar or box was used.
List<PantryUse> pantryUsedBy(Iterable<String> ingredients, Iterable<PantryItem> pantry, DateTime today) {
  final stocked = [
    for (final item in pantry)
      if (item.id != null && PantryRecipeMatcher.isOnHand(item, today)) item,
  ];
  final matcher = PantryRecipeMatcher(stocked, today);
  final linesByKey = <String, List<String>>{};
  final firstUse = <String, int>{};
  var index = 0;
  for (final line in ingredients) {
    index++;
    if (line.trim().isEmpty || line.trim().endsWith(':')) continue;
    final key = matcher.pantryKeyFor(line);
    if (key == null) continue;
    linesByKey.putIfAbsent(key, () => []).add(line.trim());
    firstUse.putIfAbsent(key, () => index);
  }
  // In recipe order, so the list reads like the ingredients.
  final order = [for (var i = 0; i < stocked.length; i++) i]..sort((a, b) {
    int first0(PantryItem item) => matcher.keysOf(item).map((key) => firstUse[key] ?? 1 << 30)
        .fold(1 << 30, (low, value) => value < low ? value : low);
    final first = first0(stocked[a]);
    final second = first0(stocked[b]);
    return first != second ? first.compareTo(second) : a.compareTo(b);
  });
  return [
    for (final i in order)
      if (_linesFor(matcher.keysOf(stocked[i]), linesByKey) case final lines?)
        (item: stocked[i], lines: lines),
  ];
}

/// After "Finish cooking": asks which pantry products were used up, then
/// lowers each chosen product's count by one. Nothing changes unless the
/// cook ticks a product and confirms.
Future<void> offerPantryUpdate(
  BuildContext context, {
  required List<String> ingredients,
  required Future<PantryDatabase> Function() openPantry,
}) async {
  final List<PantryUse> uses;
  final PantryDatabase pantry;
  try {
    pantry = await openPantry();
    uses = pantryUsedBy(ingredients, pantry.load(), DateTime.now());
  } catch (_) {
    return; // No readable pantry: cooking is still finished.
  }
  if (uses.isEmpty || !context.mounted) return;
  final chosen = await showDialog<Set<int>>(
    context: context,
    builder: (_) => PantryCookedDialog(uses: uses),
  );
  if (chosen == null || chosen.isEmpty || !context.mounted) return;
  var updated = 0;
  try {
    for (final id in chosen) {
      if (pantry.useSome(id)) updated++;
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Couldn’t update the pantry. Change the counts in Pantry.'),
      ));
    }
    return;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Pantry updated: $updated ${updated == 1 ? 'item' : 'items'} lowered by one.'),
    ));
  }
}

class PantryCookedDialog extends StatefulWidget {
  const PantryCookedDialog({super.key, required this.uses});
  final List<PantryUse> uses;

  @override
  State<PantryCookedDialog> createState() => _PantryCookedDialogState();
}

class _PantryCookedDialogState extends State<PantryCookedDialog> {
  final _chosen = <int>{};

  static String _count(double quantity) =>
      quantity == quantity.roundToDouble() ? quantity.toInt().toString() : quantity.toString();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Update your pantry?'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Tick what you used up. Each ticked item goes down by one.'),
          const SizedBox(height: 8),
          for (final use in widget.uses)
            CheckboxListTile(
              key: ValueKey('used-${use.item.id}'),
              contentPadding: EdgeInsets.zero,
              value: _chosen.contains(use.item.id),
              title: Text(use.item.name),
              subtitle: Text('On shelf: ${_count(use.item.quantity)} · for ${use.lines.join('; ')}'),
              onChanged: (value) => setState(() {
                if (value == true) {
                  _chosen.add(use.item.id!);
                } else {
                  _chosen.remove(use.item.id);
                }
              }),
            ),
        ],
      )),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not now')),
      FilledButton(
        onPressed: _chosen.isEmpty ? null : () => Navigator.pop(context, Set<int>.of(_chosen)),
        child: Text(_chosen.isEmpty ? 'Update pantry' : 'Lower ${_chosen.length} by one'),
      ),
    ],
  );
}

List<String>? _linesFor(Set<String> keys, Map<String, List<String>> linesByKey) {
  final lines = {for (final key in keys) ...?linesByKey[key]};
  return lines.isEmpty ? null : lines.toList();
}
