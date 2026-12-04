import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const side = 'Example Mills\nNutrition Facts\n3 servings per container\nServing size 40 g\n'
    'Calories 150\nTotal Fat 1 g 2%\nIngredients: oats,\nsea salt.\n'
    'May contain milk.\nMade in the USA.\nVisit example.invalid';

void main() {
  test('separates nutrition, ingredients and printed warnings', () {
    final parsed = PantryPrintedLabel.suggest(PantryPackagePanel.nutrition, side);
    expect(parsed[PantryLabelField.nutrition], contains('Serving size 40 g'));
    expect(parsed[PantryLabelField.nutrition], contains('Total Fat 1 g 2%'));
    expect(parsed[PantryLabelField.ingredients], 'oats,\nsea salt.');
    expect(parsed[PantryLabelField.claims], 'May contain milk.');
    expect(PantryPrintedLabel.frontClaims('PRODUCT\nCertified Gluten Free\nNet wt 7 oz'),
        'Certified Gluten Free');
  });

  test('directions keep the printed timing but not the promotional footer', () {
    final fields = PantryPrintedLabel.suggest(PantryPackagePanel.directions,
        'Example Mills\nBring water to a boil.\nCook for 4–5 minutes.\nDrain.\nProduct sold by weight.');
    expect(fields[PantryLabelField.directions],
        'Bring water to a boil.\nCook for 4–5 minutes.\nDrain.');
  });

  test('adds printed-label storage without resetting existing stock', () {
    final connection = sqlite3.openInMemory();
    connection.execute('CREATE TABLE pantry_items (id INTEGER PRIMARY KEY, name TEXT, '
        'quantity REAL, unit TEXT, location TEXT, expiry TEXT, barcode TEXT, barcode_key TEXT, '
        'package_size TEXT NOT NULL, brand TEXT NOT NULL)');
    connection.execute("INSERT INTO pantry_items VALUES (1,'Oats',3,'bags','Shelf',null,null,null,'200 g','Example Mills')");
    final db = PantryDatabase(connection);
    addTearDown(db.close);
    expect(db.load().single.printedLabel, isEmpty);
    final prior = db.load().single;
    db.put(PantryItem(id: prior.id, name: prior.name, quantity: prior.quantity, unit: prior.unit,
      location: prior.location, packageSize: prior.packageSize, brand: prior.brand, printedLabel: const {
        PantryLabelField.ingredients: 'oats, salt',
        PantryLabelField.directions: 'Boil 4 min.',
      }));
    final saved = db.load().single;
    expect([saved.quantity, saved.brand, saved.packageSize], [3, 'Example Mills', '200 g']);
    expect(saved.printedLabel[PantryLabelField.ingredients], 'oats, salt');
    expect(saved.printedLabel[PantryLabelField.directions], 'Boil 4 min.');
  });

  testWidgets('panel suggestions can be corrected before approval', (tester) async {
    Map<PantryLabelField, String>? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return TextButton(
        onPressed: () async => result = await showDialog<Map<PantryLabelField, String>>(
          context: context, builder: (_) => const PantryPanelReview(
            panel: PantryPackagePanel.nutrition, recognized: side,
          ),
        ),
        child: const Text('Review side'),
      );
    })));
    await tester.tap(find.text('Review side'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    final ingredients = find.widgetWithText(TextFormField, 'Ingredients as printed');
    await tester.ensureVisible(ingredients);
    await tester.enterText(ingredients, 'oats, sea salt');
    await tester.tap(find.text('Use reviewed label text'));
    await tester.pumpAndSettle();
    expect(result?[PantryLabelField.ingredients], 'oats, sea salt');
    expect(result?[PantryLabelField.claims], 'May contain milk.');
  });
}
