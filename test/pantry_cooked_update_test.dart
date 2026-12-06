import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/ingredient.dart';
import 'package:recipe_organizer/meal_plan.dart';
import 'package:recipe_organizer/meal_planner.dart';
import 'package:recipe_organizer/pantry_cooked_update.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

const pasta = Recipe(id: 'pasta', title: 'Test pasta', ingredients: [
  '2 tablespoons olive oil', '½ teaspoon smoked paprika', '2 eggs', '1 cup rice', 'Sauce:', '2 cups water',
], steps: ['Boil.', 'Serve.']);

PantryDatabase pantryWith(List<PantryItem> items) {
  final db = PantryDatabase(sqlite3.openInMemory());
  for (final item in items) {
    db.put(item);
  }
  addTearDown(db.close);
  return db;
}

double countOf(PantryDatabase db, String name) => db.load().firstWhere((item) => item.name == name).quantity;

PantryAmount? amount(String line, PantryItem item, {String food = ''}) =>
    PantryDeductions.amountFor(Ingredient.parse(line), item, food: food);

void main() {
  test('reads package sizes the way labels write them', () {
    expect(PantryDeductions.packageSize('2.5 oz'), (amount: 2.5, unit: 'oz'));
    expect(PantryDeductions.packageSize('3 oz. (85g)'), (amount: 3, unit: 'oz'));
    expect(PantryDeductions.packageSize('.95 oz'), (amount: 0.95, unit: 'oz'));
    expect(PantryDeductions.packageSize('15 fl oz'), (amount: 15, unit: 'fl oz'));
    expect(PantryDeductions.packageSize('510g'), (amount: 510, unit: 'g'));
    expect(PantryDeductions.packageSize('1 lb bag'), (amount: 1, unit: 'lb'));
    expect(PantryDeductions.packageSize('family size'), isNull);
    expect(PantryDeductions.packageSize('15 ml'), (amount: 15, unit: 'ml'));
    expect(PantryDeductions.packageSize('1.2 g'), isNull, reason: 'a serving size, not a package');
  });

  test('works out how much each line takes off', () {
    // Same kind of unit: exact.
    expect(amount('2 tbsp olive oil', const PantryItem(name: 'Olive oil', quantity: 500, unit: 'ml')),
        (amount: 29.57, estimate: false));
    expect(amount('1 cup broth', const PantryItem(name: 'Broth', quantity: 2, packageSize: '15 fl oz')),
        (amount: 0.53, estimate: false));
    // Counted the same way.
    expect(amount('2 eggs', const PantryItem(name: 'Eggs', quantity: 12)), (amount: 2, estimate: false));
    expect(amount('1 can tuna', const PantryItem(name: 'Tuna', quantity: 3, unit: 'cans')), (amount: 1, estimate: false));
    // Spoonfuls from a jar sold by weight: an estimate.
    final paprika = amount('½ tsp smoked paprika', const PantryItem(name: 'Smoked paprika', quantity: 1, packageSize: '2.5 oz'),
        food: 'smoked paprika');
    expect(paprika?.estimate, isTrue);
    expect(paprika?.amount, 0.02, reason: '½ tsp is about 1.2 g of a 71 g jar');
    expect(amount('1 pinch paprika', const PantryItem(name: 'Paprika', quantity: 1, packageSize: '2.5 oz')), isNull);
    expect(amount('⅛ tsp paprika', const PantryItem(name: 'Paprika', quantity: 1, packageSize: '2.5 oz'),
        food: 'paprika')?.amount, 0.01, reason: 'never shown as zero');
    final salt = amount('1 cup kosher salt', const PantryItem(name: 'Kosher salt', quantity: 1, packageSize: '3 lb'),
        food: 'kosher salt');
    expect(salt, (amount: 0.21, estimate: true));
    // Not knowable: cloves from a jar, or no size at all.
    expect(amount('3 garlic cloves', const PantryItem(name: 'Garlic powder', quantity: 1, packageSize: '3 oz')), isNull);
    expect(amount('1 tsp cumin', const PantryItem(name: 'Cumin', quantity: 1)), isNull);
    expect(amount('salt to taste', const PantryItem(name: 'Salt', quantity: 1, unit: 'g')), isNull);
  });

  test('more than a whole package is shown but not ticked', () {
    const basil = PantryItem(id: 1, name: 'Basil', quantity: 1, packageSize: '.50 oz');
    final rows = PantryDeductions.rows(['¼ cup fresh basil'], [basil], DateTime(2026, 12, 6));
    expect(rows.single.amount?.amount, greaterThan(1));
    expect(rows.single.selected, isFalse);
    final small = PantryDeductions.rows(['½ tsp dried basil'], [basil], DateTime(2026, 12, 6));
    expect(small.single.selected, isTrue);
  });

  test('builds a row per line, matched where the pantry has it', () {
    final db = pantryWith(const [
      PantryItem(name: 'Extra Light Olive Oil', quantity: 1, unit: 'cup'),
      PantryItem(name: 'Eggs', quantity: 6),
      PantryItem(name: 'Brown rice', quantity: 0),
    ]);
    final rows = PantryDeductions.rows(pasta.ingredients, db.load(), DateTime(2026, 12, 6));
    expect(rows.map((row) => row.line), [
      '2 tablespoons olive oil', '½ teaspoon smoked paprika', '2 eggs', '1 cup rice', '2 cups water',
    ]);
    expect(rows[0].item?.name, 'Extra Light Olive Oil');
    expect(rows[0].amount, (amount: 0.13, estimate: false));
    expect(rows[0].selected, isTrue);
    expect(rows[1].item, isNull);
    expect(rows[2].amount, (amount: 2, estimate: false));
    expect(rows[3].item, isNull, reason: 'out of stock');
    expect(rows[4].item, isNull, reason: 'water is not a pantry product');
  });

  Future<PantryDatabase> finishCooking(WidgetTester tester, {required bool finish}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = pantryWith(const [
      PantryItem(name: 'Extra Light Olive Oil', quantity: 2, unit: 'cup'),
      PantryItem(name: 'Eggs', quantity: 6),
      PantryItem(name: 'Jasmine rice', quantity: 4, unit: 'cups'),
      PantryItem(name: 'Butter', quantity: 8, unit: 'tbsp'),
      PantryItem(name: 'Smoked paprika', quantity: 1, packageSize: '2.5 oz',
          printedLabel: {PantryLabelField.ingredients: 'PAPRIKA'}),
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

  testWidgets('finishing fills in amounts and takes them off when confirmed', (tester) async {
    final db = await finishCooking(tester, finish: true);
    expect(find.text('Update your pantry'), findsOneWidget);
    expect(find.text('From: Extra Light Olive Oil · on shelf 2 cup'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('amount-0'))).controller!.text, '0.13');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('amount-2'))).controller!.text, '2');
    expect(find.textContaining('about'), findsOneWidget, reason: 'the paprika spoonful is an estimate');
    expect(find.text('From: Jasmine rice · on shelf 4 cups'), findsOneWidget);
    expect(find.text('Not found in your pantry'), findsOneWidget, reason: 'water');

    // Substitution: butter was used instead of the olive oil.
    await tester.tap(find.byKey(const ValueKey('substitute-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Butter'));
    await tester.pumpAndSettle();
    expect(find.text('Used instead: Butter · on shelf 8 tbsp'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('amount-0'))).controller!.text, '2');

    // The cook used more rice than the recipe says.
    await tester.enterText(find.byKey(const ValueKey('amount-3')), '1.5');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('update-pantry')));
    await tester.pumpAndSettle();
    expect(countOf(db, 'Extra Light Olive Oil'), 2, reason: 'not used');
    expect(countOf(db, 'Butter'), 6);
    expect(countOf(db, 'Eggs'), 4);
    expect(countOf(db, 'Jasmine rice'), 2.5);
    expect(countOf(db, 'Smoked paprika'), 0.98);
    expect(find.text('Pantry updated: 4 items adjusted.'), findsOneWidget);
  });

  testWidgets('"Not now" and leaving early change nothing', (tester) async {
    var db = await finishCooking(tester, finish: true);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(countOf(db, 'Eggs'), 6);
    db = await finishCooking(tester, finish: false);
    expect(find.text('Update your pantry'), findsNothing);
    expect(countOf(db, 'Eggs'), 6);
  });

  testWidgets('marking a planned meal cooked offers the same update', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final cookbook = RecipeDatabase(sqlite3.openInMemory())..put(pasta.toJson());
    addTearDown(cookbook.close);
    final pantry = pantryWith(const [PantryItem(name: 'Eggs', quantity: 6)]);
    final store = MealPlanStore(database: cookbook);
    final monday = DateTime.utc(2027, 1, 4);
    await store.assign(monday, MealSlot.dinner, pasta.id);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: MealPlanner(store: store, today: () => monday, openPantry: () async => pantry),
    ))));
    await tester.pumpAndSettle();
    final dinner = find.byKey(ValueKey((monday, MealSlot.dinner)));
    await tester.ensureVisible(dinner);
    await tester.tap(dinner);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark cooked'));
    await tester.pumpAndSettle();
    expect(find.text('Update your pantry'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('update-pantry')));
    await tester.pumpAndSettle();
    expect(countOf(pantry, 'Eggs'), 4);
  });

  test('useSome rounds and stops at zero, changing only the quantity', () {
    final db = pantryWith(const [PantryItem(name: 'Rice', quantity: 1, brand: 'Example')]);
    final id = db.load().single.id!;
    for (var i = 0; i < 3; i++) {
      db.useSome(id, by: 0.1);
    }
    expect(db.load().single.quantity, 0.7);
    expect(db.load().single.displayQuantity, '0.7');
    expect(db.useSome(id, by: 5), isTrue);
    expect(db.useSome(id), isFalse);
    expect(db.load().single.quantity, 0);
    expect(db.load().single.brand, 'Example');
  });
}
