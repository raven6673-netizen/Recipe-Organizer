import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry_nutrition.dart';
import 'package:recipe_organizer/pantry_nutrition_rows.dart';

void main() {
  test('pairs only printed nutrient rows with their own daily values', () {
    final table = PantryNutritionTable.parse(
        'Nutrition Facts\nCalories 150\nTotal Fat 2g 3%\nTrans Fat 0g\n'
        'Total Carbohydrate 32 g 12%\nIncludes 2g Added Sugars 4%\nProtein 3g\n'
        'Vitamin D 0mcg 0%\nIngredients: oats, salt');
    expect(table.rows.map((r) => r.nutrient), [
      'Calories', 'Total Fat', 'Trans Fat', 'Total Carbohydrate', 'Added Sugars',
      'Protein', 'Vitamin D',
    ]);
    expect(table.rows.map((r) => r.dailyValue), [null, '3%', null, '12%', '4%', null, '0%']);
    expect(table.unmatchedPercent, isFalse);
  });

  test('never assigns a detached daily value by text order', () {
    final table = PantryNutritionTable.parse('Total Fat 2g\nSodium 20mg\n3%\n1%');
    expect(table.rows.map((r) => r.dailyValue), [null, null]);
    expect(table.unmatchedPercent, isTrue);
  });

  test('joins OCR columns using their printed baselines only', () {
    const original = 'Total Fat 2g\nSodium 20mg\n3%\n1%\n7%';
    final aligned = PantryNutritionTable.alignLines(const [
      PantryNutritionLine('Total Fat 2g', 10, 12, 22),
      PantryNutritionLine('Sodium 20mg', 10, 32, 42),
      PantryNutritionLine('1%', 80, 32, 42),
      PantryNutritionLine('3%', 80, 13, 23),
      PantryNutritionLine('7%', 80, 51, 61),
    ]);
    final result = PantryNutritionTable.parse(PantryNutritionTable.preferAligned(original, aligned));
    expect(result.rows.map((r) => r.dailyValue), ['3%', '1%']);
    expect(result.unmatchedPercent, isTrue);
    expect(PantryNutritionTable.preferAligned('Total Fat 2g 3%',
        'Total Fat 2g 1%\nSodium 20mg 3%'), 'Total Fat 2g 3%');
  });

  testWidgets('lays out percentage across from the corresponding amount', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:
        PantryNutritionRows(text: 'Total Fat 2g 3%\nTrans Fat 0g'))));
    expect(find.text('% Daily Value'), findsOneWidget);
    expect(tester.getCenter(find.text('3%')).dy,
        tester.getCenter(find.text('Total Fat 2g')).dy);
    expect(find.text('0%'), findsNothing);
  });
}
