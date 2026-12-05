import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_recipe_match.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('combines compatible stock without counting expired or empty entries',
      () {
    final matcher = PantryRecipeMatcher([
      const PantryItem(name: 'Rice', quantity: 0.5, unit: 'kg'),
      const PantryItem(name: 'rice', quantity: 50, unit: 'grams'),
      const PantryItem(
          name: 'rice', quantity: 2, unit: 'kg', expiry: '2026-01-01'),
      const PantryItem(name: 'eggs', quantity: 0),
      const PantryItem(name: 'milk', quantity: 2, unit: 'lb'),
      const PantryItem(name: 'tomatoes', quantity: 4, unit: 'each'),
      const PantryItem(name: 'salt', quantity: 1, unit: 'bag'),
    ], DateTime(2026, 12, 4));

    List<PantryIngredientStatus> statuses(List<String> lines) =>
        matcher.match(lines).map((match) => match.status).toList();
    expect(
        statuses([
          'For serving:',
          '400 g rice',
          '200 g rice',
          '2 eggs',
          '1 cup milk',
          '1 tomato, diced',
          'salt to taste',
        ]),
        [
          PantryIngredientStatus.onHand,
          PantryIngredientStatus.needMore,
          PantryIngredientStatus.missing,
          PantryIngredientStatus.checkAmount,
          PantryIngredientStatus.onHand,
          PantryIngredientStatus.checkAmount,
        ]);
    expect(statuses(['550 g rice']), [PantryIngredientStatus.onHand]);
    expect(statuses(['1 g rice flour']), [PantryIngredientStatus.missing]);
  });

  test('finds longer product names but not different foods', () {
    final matcher = PantryRecipeMatcher([
      const PantryItem(name: 'Extra Light Olive Oil', quantity: 1),
      const PantryItem(name: 'Coarse Kosher Salt', quantity: 1),
      const PantryItem(name: 'Mccormick Pure Ground Black Pepper', quantity: 1, brand: 'McCormick'),
      const PantryItem(name: 'Oregano', quantity: 1),
      const PantryItem(name: 'Great Value Paprika, 2.5 oz', quantity: 1, brand: 'Great Value'),
      const PantryItem(name: 'Basil Leaves', quantity: 1),
      const PantryItem(name: 'Garlic Powder', quantity: 1),
      const PantryItem(name: 'Kosher Minced Onion', quantity: 1),
      const PantryItem(name: 'Rice flour', quantity: 1),
      const PantryItem(name: 'Chicken Broth Classic', quantity: 1),
      const PantryItem(name: 'Whole Cloves', quantity: 0),
      const PantryItem(name: 'Wild Caught Light Tuna in Water', quantity: 1),
    ], DateTime(2026, 12, 5));
    String found(String line) => matcher.match([line]).single.status.name;
    // Found: every word of the line is in the product, and they share the main word.
    expect(found('2 tablespoons olive oil (divided)'), 'checkAmount');
    expect(found('1 teaspoon kosher salt (divided)'), 'checkAmount');
    expect(found('Freshly ground black pepper'), 'checkAmount');
    expect(found('½ teaspoon dried oregano'), 'checkAmount');
    expect(found('1 tsp paprika'), 'checkAmount');
    expect(found('¼ cup julienned fresh basil or chopped Italian parsley'), 'checkAmount');
    expect(found('1 cup chicken broth'), 'checkAmount');
    expect(found('2 cups water'), 'onHand');
    expect(matcher.pantryNameFor('2 cups water'), isNull, reason: 'water is not a pantry product');
    // Not found: a different food that shares a word, or an extra word the product lacks.
    expect(found('3 garlic cloves (minced)'), 'missing');
    expect(found('½ teaspoon onion powder'), 'missing');
    expect(found('1 cup rice'), 'missing');
    expect(found('½ teaspoon smoked paprika'), 'missing');
    expect(found('1 cup low-sodium chicken bone broth'), 'missing');
    expect(found('4 whole cloves'), 'missing', reason: 'out of stock');
    expect(found('1 can tuna'), 'onHand', reason: 'one can wanted, one counted');
    expect(matcher.pantryNameFor('1 cup cold water'), isNull);
  });

  test('product and recipe words drop brands, sizes and preparation words', () {
    expect(PantryRecipeMatcher.productWords('Great Value Italian Seasoning, 0.95 Oz', brand: 'Great Value'),
        ['italian', 'seasoning']);
    expect(PantryRecipeMatcher.headWord(['sea', 'salt', 'grinder']), 'salt');
    expect(PantryRecipeMatcher.headWord(['basil', 'leaf']), 'basil');
    expect(PantryRecipeMatcher.recipeWords('olives, pitted'), {'olive'});
    expect(PantryRecipeMatcher.recipeWords('cloves garlic'), {'clove', 'garlic'});
    expect(PantryRecipeMatcher.recipeWords('heaping tablespoons tomato paste'), {'tomato', 'paste'});
  });

  testWidgets('counts pantry items whose amount needs checking', (tester) async {
    final cookbook = RecipeDatabase(sqlite3.openInMemory());
    final pantry = PantryDatabase(sqlite3.openInMemory());
    RecipeStore.testDatabase = cookbook;
    PantryStore.testDatabase = pantry;
    addTearDown(() {
      RecipeStore.testDatabase = null;
      PantryStore.testDatabase = null;
      cookbook.close();
      pantry.close();
    });
    pantry.put(const PantryItem(name: 'Coarse Kosher Salt', quantity: 1));
    pantry.put(const PantryItem(name: 'Extra Light Olive Oil', quantity: 1));
    cookbook.put(const Recipe(id: 'dressing', title: 'Dressing',
        ingredients: ['1 tsp kosher salt', '2 tbsp olive oil', '1 lemon'], steps: ['Whisk.']).toJson());
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Cookbook()))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cook from pantry'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 3 ingredients on hand · 2 more in your pantry, check the amounts'), findsOneWidget);
  });

  testWidgets(
      'opens pantry suggestions from Recipes and ranks a complete match first',
      (tester) async {
    final cookbook = RecipeDatabase(sqlite3.openInMemory());
    final pantry = PantryDatabase(sqlite3.openInMemory());
    RecipeStore.testDatabase = cookbook;
    PantryStore.testDatabase = pantry;
    addTearDown(() {
      RecipeStore.testDatabase = null;
      PantryStore.testDatabase = null;
      cookbook.close();
      pantry.close();
    });
    pantry.put(
        const PantryItem(name: 'eggs', quantity: 4, location: 'Private shelf'));
    pantry.put(
        const PantryItem(name: 'old milk', quantity: 1, expiry: '2020-01-01'));
    for (final recipe in [
      const Recipe(
          id: 'toast',
          title: 'Egg toast',
          ingredients: ['1 egg', '1 slice bread'],
          steps: ['Toast.']),
      const Recipe(
          id: 'eggs',
          title: 'Scrambled eggs',
          ingredients: ['2 eggs'],
          steps: ['Scramble.']),
      const Recipe(
          id: 'soup',
          title: 'Tomato soup',
          ingredients: ['3 tomatoes'],
          steps: ['Simmer.']),
    ]) {
      cookbook.put(recipe.toJson());
    }

    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
      body: SingleChildScrollView(child: Cookbook()),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cook from pantry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Look up recipes with AI'));
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField);
    final prompt = tester.widget<TextFormField>(field).initialValue!;
    expect(prompt, contains('- eggs'));
    expect(prompt, isNot(contains('Private shelf')));
    expect(prompt, isNot(contains('old milk')));
    expect(find.text('Copy and open ChatGPT'), findsOneWidget);
    expect(find.text('Copy and open Claude'), findsOneWidget);
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Copy and open Claude'))
            .onPressed,
        isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    final complete = find.text('Scrambled eggs');
    final partial = find.text('Egg toast');
    expect(tester.getTopLeft(complete).dy,
        lessThan(tester.getTopLeft(partial).dy));
    expect(find.text('All ingredients on hand'), findsOneWidget);
    expect(find.text('Tomato soup'), findsNothing);
    await tester.tap(partial);
    await tester.pumpAndSettle();
    expect(find.text('Missing'), findsOneWidget);
    expect(find.text('1 slice bread'), findsOneWidget);
    final open = find.text('Open recipe');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Recipe card'), findsOneWidget);
    expect(find.text('Egg toast'), findsOneWidget);
    expect(
        pantry.load().singleWhere((item) => item.name == 'eggs').quantity, 4);
  });
}
