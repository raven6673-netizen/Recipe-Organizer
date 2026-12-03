import 'package:flutter/material.dart';

import 'pantry_nutrition.dart';

/// A visual view of reviewed label text; it never fills an absent daily value.
class PantryNutritionRows extends StatelessWidget {
  const PantryNutritionRows({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final table = PantryNutritionTable.parse(text);
    if (table.rows.isEmpty && !table.unmatchedPercent) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (table.rows.isNotEmpty) ...[
          Row(children: [
            const Expanded(child: Text('Nutrient / amount')),
            Text('% Daily Value', style: Theme.of(context).textTheme.labelLarge),
          ]),
          const Divider(),
          for (final row in table.rows)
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
