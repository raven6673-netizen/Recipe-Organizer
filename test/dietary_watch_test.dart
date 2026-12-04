import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/dietary_preferences.dart';
import 'package:recipe_organizer/dietary_watch.dart';
import 'package:recipe_organizer/main.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

DietaryStatus label(
  DietaryWatch watch, {
  String claims = '',
  String ingredients = '',
  String nutrition = '',
}) => DietaryCheck.fromLabel(
  watch,
  claims: claims,
  ingredients: ingredients,
  nutrition: nutrition,
).status;

void main() {
  test(
    'all chart categories are covered, with wheat and tree nuts distinct',
    () {
      const samples = <DietaryWatch, String>{
        DietaryWatch.gluten: 'barley',
        DietaryWatch.dairy: 'whey protein',
        DietaryWatch.wheat: 'wheat starch',
        DietaryWatch.treeNuts: 'almond flour',
        DietaryWatch.nutOil: 'peanut oil',
        DietaryWatch.peanuts: 'groundnuts',
        DietaryWatch.soy: 'soybean oil',
        DietaryWatch.egg: 'powdered egg',
        DietaryWatch.lactose: 'lactose',
        DietaryWatch.seafood: 'shrimp',
        DietaryWatch.crustacean: 'lobster',
        DietaryWatch.mollusc: 'mussels',
        DietaryWatch.fish: 'anchovies',
        DietaryWatch.sesame: 'tahini',
        DietaryWatch.lupin: 'lupin flour',
        DietaryWatch.celery: 'celeriac',
        DietaryWatch.mustard: 'mustard seed',
        DietaryWatch.sulfite: 'potassium metabisulphite',
        DietaryWatch.corn: 'maize starch',
        DietaryWatch.mushroom: 'shiitake',
        DietaryWatch.honey: 'wildflower honey',
        DietaryWatch.palmOil: 'palm kernel oil',
        DietaryWatch.sodium: 'sea salt',
        DietaryWatch.alcohol: 'red wine',
        DietaryWatch.sugar: 'glucose',
        DietaryWatch.transFat: 'partially hydrogenated soybean oil',
        DietaryWatch.meat: 'bacon',
        DietaryWatch.caffeine: 'guarana',
      };
      expect(samples.keys.toSet(), DietaryWatch.values.toSet());
      for (final entry in samples.entries) {
        expect(
          label(entry.key, ingredients: entry.value),
          DietaryStatus.ingredient,
          reason: entry.key.name,
        );
      }
      expect(
        label(DietaryWatch.wheat, ingredients: 'barley'),
        DietaryStatus.unknown,
      );
      expect(
        label(DietaryWatch.treeNuts, ingredients: 'groundnuts'),
        DietaryStatus.unknown,
      );
    },
  );

  test('free-from badges require a product claim, never recipe wording', () {
    expect(
      label(DietaryWatch.gluten, claims: 'Certified Gluten‑Free'),
      DietaryStatus.printedFree,
    );
    expect(
      label(DietaryWatch.gluten, claims: 'Made with gluten-free oats'),
      DietaryStatus.unknown,
    );
    expect(
      label(DietaryWatch.gluten, claims: 'Not\nGluten free'),
      DietaryStatus.advisory,
    );
    expect(
      label(DietaryWatch.dairy, claims: 'Lactose free', ingredients: 'Milk'),
      DietaryStatus.ingredient,
    );
    expect(
      label(DietaryWatch.lactose, claims: 'Lactose free', ingredients: 'Milk'),
      DietaryStatus.printedFree,
    );
    expect(
      label(DietaryWatch.dairy, ingredients: 'coconut milk, cocoa butter'),
      DietaryStatus.unknown,
    );
    expect(
      DietaryCheck.fromRecipe(DietaryWatch.gluten, [
        'gluten-free flour mix',
      ]).status,
      DietaryStatus.unknown,
    );
  });

  test(
    'keeps positive nutrients, ingredient matches, and advisories distinct',
    () {
      expect(
        label(DietaryWatch.sodium, nutrition: 'Sodium 120mg 5%'),
        DietaryStatus.ingredient,
      );
      expect(
        label(DietaryWatch.transFat, nutrition: 'Trans Fat 0g'),
        DietaryStatus.unknown,
      );
      expect(
        label(DietaryWatch.alcohol, ingredients: 'sugar alcohol'),
        DietaryStatus.unknown,
      );
      expect(
        label(DietaryWatch.sesame, claims: 'May contain\nsesame.'),
        DietaryStatus.advisory,
      );
      expect(
        label(
          DietaryWatch.peanuts,
          claims: 'Peanut free. May contain peanuts.',
        ),
        DietaryStatus.conflict,
      );
      expect(
        label(DietaryWatch.fish, ingredients: 'fish sauce'),
        DietaryStatus.ingredient,
      );
      expect(
        label(DietaryWatch.fish, ingredients: 'fish-free sauce'),
        DietaryStatus.unknown,
      );
      expect(
        PantryPrintedLabel.frontClaims(
          'EXAMPLE\nPEANUT FREE\nMAY CONTAIN\nSESAME\n12 OZ',
        ),
        'PEANUT FREE\nMAY CONTAIN\nSESAME',
      );
    },
  );

  test(
    'OCR preserves qualifiers broken across lines before a free-from phrase',
    () {
      final front = PantryPrintedLabel.frontClaims(
        'EXAMPLE\nNOT\nGLUTEN FREE\n12 OZ',
      );
      expect(front, 'NOT GLUTEN FREE');
      expect(label(DietaryWatch.gluten, claims: front), DietaryStatus.advisory);
      expect(
        PantryPrintedLabel.frontClaims('Produced in a\nDairy-free\nFacility'),
        isEmpty,
      );
    },
  );

  test('preferences persist even when every selection is cleared', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = DietaryPreferences();
    await prefs.load();
    expect(prefs.selected, DietaryWatch.defaults);
    await prefs.save({});
    prefs.dispose();
    final reopened = DietaryPreferences();
    await reopened.load();
    expect(reopened.selected, isEmpty);
    reopened.dispose();
  });

  testWidgets('same settings across household, Pantry, and recipe card', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(550, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final pantry = PantryDatabase(sqlite3.openInMemory());
    final cookbook = RecipeDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = pantry;
    RecipeStore.testDatabase = cookbook;
    addTearDown(() {
      PantryStore.testDatabase = null;
      RecipeStore.testDatabase = null;
      pantry.close();
      cookbook.close();
    });
    pantry.put(
      const PantryItem(
        name: 'Test jar',
        quantity: 1,
        printedLabel: {PantryLabelField.claims: 'May contain sesame.'},
      ),
    );
    await RecipeStore().save(const [
      Recipe(
        id: 'test-oats',
        title: 'Test oats',
        ingredients: ['1 tbsp tahini'],
        steps: ['Mix.'],
      ),
    ]);
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();

    Future<void> navigate(String name) async {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(name),
        ),
      );
      await tester.pumpAndSettle();
    }

    await navigate('Household');
    await tester.tap(find.text('Allergens & sensitivities'));
    await tester.pumpAndSettle();
    final sesame = find.byKey(const ValueKey('watch-sesame'));
    await tester.scrollUntilVisible(
      sesame,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(sesame);
    await tester.tap(find.text('Save selections'));
    await tester.pumpAndSettle();
    expect(find.byType(DietarySetupPage), findsNothing);

    await navigate('Pantry');
    expect(find.byTooltip('Sesame: warning flagged · Package'), findsOneWidget);
    await tester.tap(find.byTooltip('Allergen preferences'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      sesame,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.widget<CheckboxListTile>(sesame).value, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await navigate('Recipes');
    expect(find.text('Sesame: ingredient flagged'), findsOneWidget);
    await tester.tap(find.text('Test oats'));
    await tester.pumpAndSettle();
    expect(find.text('Sesame: ingredient flagged'), findsOneWidget);
    expect(find.text('Gluten: not verified'), findsOneWidget);
    expect(find.byTooltip('Allergen preferences'), findsOneWidget);
  });
}
