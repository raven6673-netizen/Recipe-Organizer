import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/pantry_cooked_update.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const pasta = Recipe(id: 'pasta', title: 'Test pasta', ingredients: [
  '2 tablespoons olive oil', '1 teaspoon kosher salt', '1 cup rice', 'Sauce:', '2 cups water',
], steps: ['Boil.', 'Serve.']);

PantryDatabase pantryWith(List<PantryItem> items) {
  final db = PantryDatabase(sqlite3.openInMemory());
  for (final item in items) {
    db.put(item);
  }
  addTearDown(db.close);
  return db;
}

int idOf(PantryDatabase db, String name) => db.load().firstWhere((item) => item.name == name).id!;
double countOf(PantryDatabase db, String name) => db.load().firstWhere((item) => item.name == name).quantity;

void main() {
  test('lists in-stock products the recipe uses, each jar on its own', () {
    final db = pantryWith(const [
      PantryItem(name: 'Extra Light Olive Oil', quantity: 1),
      PantryItem(name: 'Coarse Kosher Salt', quantity: 2, location: 'Pantry'),
      PantryItem(name: 'Coarse Kosher Salt', quantity: 1, location: 'Spice rack'),
      PantryItem(name: 'Rice flour', quantity: 1),
      PantryItem(name: 'Brown rice', quantity: 0),
    ]);
    final uses = pantryUsedBy(pasta.ingredients, db.load(), DateTime(2026, 12, 5));
    expect(uses.map((use) => '${use.item.name}@${use.item.location}'),
        ['Extra Light Olive Oil@', 'Coarse Kosher Salt@Pantry', 'Coarse Kosher Salt@Spice rack']);
    expect(uses.first.lines, ['2 tablespoons olive oil']);
  });

  test('useSome lowers only the count and never below zero', () {
    final db = pantryWith(const [
      PantryItem(name: 'Coarse Kosher Salt', quantity: 1, brand: 'Example', printedLabel: {PantryLabelField.claims: 'Iodine-free'}),
    ]);
    final id = idOf(db, 'Coarse Kosher Salt');
    expect(db.useSome(id), isTrue);
    expect(db.useSome(id), isFalse, reason: 'already at zero');
    expect(db.useSome(9999), isFalse);
    final item = db.load().single;
    expect(item.quantity, 0);
    expect(item.brand, 'Example');
    expect(item.printedLabel[PantryLabelField.claims], 'Iodine-free');
    expect(() => db.useSome(id, by: 0), throwsArgumentError);
  });

  Future<PantryDatabase> cookToTheEnd(WidgetTester tester, {required bool finish}) async {
    final db = pantryWith(const [
      PantryItem(name: 'Extra Light Olive Oil', quantity: 2),
      PantryItem(name: 'Coarse Kosher Salt', quantity: 1),
    ]);
    await tester.pumpWidget(MaterialApp(home: RecipeCardPage(recipe: pasta, openPantry: () async => db)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start cooking'));
    await tester.pumpAndSettle();
    if (finish) {
      await tester.tap(find.text('Next step'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish cooking'));
    } else {
      await tester.pageBack();
    }
    await tester.pumpAndSettle();
    return db;
  }

  testWidgets('finishing offers to lower only what the cook ticks', (tester) async {
    final db = await cookToTheEnd(tester, finish: true);
    expect(find.text('Update your pantry?'), findsOneWidget);
    expect(find.text('Extra Light Olive Oil'), findsOneWidget);
    expect(find.text('Coarse Kosher Salt'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Update pantry');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull, reason: 'nothing ticked yet');
    await tester.tap(find.text('Extra Light Olive Oil'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lower 1 by one'));
    await tester.pumpAndSettle();
    expect(countOf(db, 'Extra Light Olive Oil'), 1);
    expect(countOf(db, 'Coarse Kosher Salt'), 1);
    expect(find.text('Pantry updated: 1 item lowered by one.'), findsOneWidget);
  });

  testWidgets('"Not now" and leaving early change nothing', (tester) async {
    var db = await cookToTheEnd(tester, finish: true);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(countOf(db, 'Extra Light Olive Oil'), 2);

    db = await cookToTheEnd(tester, finish: false);
    expect(find.text('Update your pantry?'), findsNothing);
    expect(countOf(db, 'Extra Light Olive Oil'), 2);
  });
}
