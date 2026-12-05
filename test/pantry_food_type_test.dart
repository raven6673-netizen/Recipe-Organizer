import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/dietary_preferences.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_food_type.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/pantry_recipe_match.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

// Brands seen across the owner's real pantry, including ones that are food words.
const brands = {'McCormick', 'Great Value', 'Boss Sauce', 'Taco Bell', 'Spice Supreme', 'Clover Valley', 'Old Bay', 'Goya'};

String? typeOf(String name, {String brand = '', String category = '', String ingredients = ''}) =>
    PantryFoodTypes.of(PantryItem(
      name: name, quantity: 1, brand: brand, category: category,
      printedLabel: {if (ingredients.isNotEmpty) PantryLabelField.ingredients: ingredients},
    ), knownBrands: brands)?.type;

void main() {
  test('works out what real pantry products are', () {
    expect(typeOf('Mccormick Pure Ground Black Pepper', ingredients: 'Black Pepper'), 'black pepper');
    expect(typeOf('Extra Light Olive Oil', ingredients: 'OLIVE OIL.'), 'olive oil');
    expect(typeOf('Coarse Kosher Salt', ingredients: 'SALT, YELLOW PRUSSIATE OF SODA (ANTICAKING AGENT).'), 'kosher salt');
    expect(typeOf('Great Value Paprika, 2.5 oz', brand: 'Great Value'), 'paprika');
    expect(typeOf('Chicken Broth Classic'), 'chicken broth');
    expect(typeOf('Wild Caught Light Tuna in Water'), 'tuna');
    expect(typeOf('Basil Leaves', brand: 'McCormick'), 'basil');
    expect(typeOf('CINNAMON GROUND', brand: 'McCormick'), 'cinnamon');
    expect(typeOf('organic great value celery seed'), 'celery seed');
  });

  test('removes brands as whole phrases, and keeps one that is the food', () {
    expect(typeOf('Soy Sauce', brand: 'Kikkoman'), 'soy sauce', reason: '"Boss Sauce" is another brand');
    expect(typeOf('Taco Seasoning Mix Original'), 'taco seasoning mix', reason: 'not every "taco" is Taco Bell');
    expect(typeOf('Taco Bell Mild Taco Sauce 7.5oz', brand: 'Taco Bell'), 'mild taco sauce');
    expect(typeOf('Pumpkin pie spice'), 'pumpkin pie spice');
    expect(typeOf('hidden valley mashed potatoes'), 'hidden valley mashed potatoes');
    expect(typeOf('Old Bay Seasoning Less Sodium', brand: 'Old Bay'), 'old bay seasoning');
    expect(typeOf('Goya, adobo all purpose seasoning', brand: 'Goya'), 'adobo seasoning');
  });

  test('handles free-from phrases, accents, long names and branded blends', () {
    expect(typeOf('Sugar Free Teriyaki Marinade'), 'teriyaki marinade');
    expect(typeOf('Sazón Con Culantro Y Achiote', category: 'Spices & seasonings'),
        'sazón con culantro y achiote seasoning');
    expect(typeOf('CHEDDAR BROCCOLI Spiral Pasta with Broccoli in a Cheesy Cheddar Sauce'),
        'cheddar broccoli spiral pasta');
    expect(typeOf('Birria Bomb', category: 'Seasonings'), 'birria seasoning');
    expect(typeOf("LIL' HOT", ingredients: 'Granulated Garlic, Minced Onion, Onion Powder, Paprika, Salt'), 'seasoning');
  });

  test('a label with one food the name does not mention wins', () {
    final type = PantryFoodTypes.of(const PantryItem(name: 'Grandma jar', quantity: 1,
        printedLabel: {PantryLabelField.ingredients: 'Ingredients: Cumin.'}));
    expect(type, (type: 'cumin', source: PantryFoodTypeSource.label));
    expect(PantryFoodTypes.singleIngredient('WATER, SOYBEANS, WHEAT, SALT'), isNull);
  });

  test('the household correction wins and survives editing the item', () {
    final db = PantryDatabase(sqlite3.openInMemory());
    addTearDown(db.close);
    db.put(const PantryItem(name: 'Champion chicken', quantity: 2, brand: 'Example'));
    final id = db.load().single.id!;
    expect(PantryFoodTypes.of(db.load().single)?.type, 'champion chicken');
    db.setFoodType(id, '  poultry   seasoning ');
    expect(PantryFoodTypes.of(db.load().single), (type: 'poultry seasoning', source: PantryFoodTypeSource.household));
    // The item editor saves with put(), which must not clear the correction.
    final edited = db.load().single;
    db.put(PantryItem(id: edited.id, name: edited.name, quantity: 1, brand: edited.brand));
    expect(db.load().single.foodType, 'poultry seasoning');
    expect(db.load().single.quantity, 1);
    db.setFoodType(id, '');
    expect(PantryFoodTypes.of(db.load().single)?.source, PantryFoodTypeSource.name);
    expect(() => db.setFoodType(id, 'x' * 61), throwsFormatException);
  });

  test('recipes find an item by its corrected food type', () {
    final matcher = PantryRecipeMatcher(const [
      PantryItem(name: 'Champion chicken', quantity: 1, foodType: 'poultry seasoning'),
    ], DateTime(2026, 12, 5));
    expect(matcher.pantryNameFor('1 tsp poultry seasoning'), 'Champion chicken');
    expect(matcher.pantryNameFor('1 whole chicken'), isNull);
  });

  testWidgets('cards show the brand and what the item counts as, and it can be corrected', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() {
      PantryStore.testDatabase = null;
      db.close();
    });
    db.put(const PantryItem(name: 'Smoked paprika', quantity: 2, brand: 'Great Value',
        printedLabel: {PantryLabelField.ingredients: 'PAPRIKA'}));
    db.put(const PantryItem(name: 'Champion chicken', quantity: 1));
    await tester.pumpWidget(MaterialApp(home: DietaryScope(
      preferences: DietaryPreferences(),
      child: const Scaffold(body: SingleChildScrollView(child: Pantry())),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Great Value'), findsOneWidget);
    expect(find.text('Counts as smoked paprika · label agrees'), findsOneWidget);
    expect(find.text('Counts as champion chicken'), findsOneWidget);

    await tester.tap(find.text('Counts as champion chicken'));
    await tester.pumpAndSettle();
    expect(find.text('What is Champion chicken?'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('food-type-field')), 'poultry seasoning');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Counts as poultry seasoning · you set this'), findsOneWidget);
    expect(db.load().firstWhere((item) => item.name == 'Champion chicken').foodType, 'poultry seasoning');

    await tester.tap(find.text('Counts as poultry seasoning · you set this'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work it out again'));
    await tester.pumpAndSettle();
    expect(find.text('Counts as champion chicken'), findsOneWidget);
  });
}
