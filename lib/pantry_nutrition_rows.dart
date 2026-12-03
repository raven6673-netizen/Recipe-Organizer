import 'package:flutter/material.dart';

import 'pantry_nutrition.dart';

/// A visual view of reviewed label text; it never fills an absent daily value.
class PantryNutritionRows extends StatelessWidget {
  const PantryNutritionRows({super.key, required this.text, this.includeCalories = true});
  final String text;
  final bool includeCalories;

  @override
  Widget build(BuildContext context) {
    final table = PantryNutritionTable.parse(text);
    final rows = table.rows.where((row) => includeCalories || row.nutrient.toLowerCase() != 'calories').toList();
    if (rows.isEmpty && !table.unmatchedPercent) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (rows.isNotEmpty) ...[
          Row(children: [
            const Expanded(child: Text('Nutrient / amount')),
            Text('% Daily Value', style: Theme.of(context).textTheme.labelLarge),
          ]),
          const Divider(),
          for (final row in rows)
            Semantics(
              label: '${row.nutrient} ${row.amount}, ${row.dailyValue == null ? 'no daily value shown' : '${row.dailyValue} daily value'}',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text('${row.nutrient} ${row.amount}')),
                  if (row.dailyValue != null) ...[
                    const SizedBox(width: 8),
                    Text(row.dailyValue!),
                  ],
                ]),
              ),
            ),
        ],
        if (table.unmatchedPercent)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Some percentages could not be matched. Check the package and correct the label text.'),
          ),
      ]),
    );
  }
}


/// Formats the captured Nutrition Facts panel without inventing missing values.
class PantryNutritionFacts extends StatelessWidget {
  const PantryNutritionFacts({super.key, required this.text, this.showTitle = true});
  final String text;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    if (text.trim().isEmpty) return const Text('No Nutrition Facts recorded.');
    final serving = RegExp(r'^serving\s+size(?:\s*:\s*|\s+)\S', caseSensitive: false);
    final count = RegExp(r'^(?:about\s+)?\d+(?:[.,]\d+)?\s+servings?\s+per\s+',
        caseSensitive: false);
    final heading = text.split(RegExp(r'\r?\n')).map((line) => line.trim())
        .where((line) => serving.hasMatch(line) || count.hasMatch(line)).toList();
    final table = PantryNutritionTable.parse(text);
    final energyRows = table.rows.where((row) => row.nutrient.toLowerCase() == 'calories');
    final calories = energyRows.isEmpty ? null : energyRows.first;
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outline)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (showTitle)
            Text('Nutrition Facts', style: Theme.of(context).textTheme.titleLarge),
          for (final line in heading) Text(line),
          if (calories != null) ...[
            const Divider(thickness: 3),
            Row(children: [
              Expanded(child: Text('Calories', style: Theme.of(context).textTheme.titleMedium)),
              Text(calories.amount, style: Theme.of(context).textTheme.headlineSmall),
            ]),
          ],
          PantryNutritionRows(text: text, includeCalories: false),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Read all label text'),
            children: [SelectableText(text)],
          ),
        ]),
      ),
    );
  }
}
