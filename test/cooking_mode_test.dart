import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/meal_plan.dart';
import 'package:recipe_organizer/meal_planner.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

const recipe = Recipe(
  id: 'sample',
  title: 'Sample soup',
  ingredients: ['1 cup beans', '2 cups water'],
  steps: ['Rinse the beans.', 'Simmer gently.', 'Serve in bowls.'],
);

RecipeDatabase memoryCookbook() {
  final db = RecipeDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

void main() {
  testWidgets('numbered text stays whole from import to Cooking Mode', (tester) async {
    final draft = RecipeTextDraft.parse('''
Ingredients
2 onions, thinly sliced
Instructions
For the Pasta:
1. Boil the pasta.
2. Reserve
½ cup of water, then drain.
For the Sauce:
1. Stir well.
Notes
Try a different brand.
''');
    expect(draft.ingredients, ['2 onions, thinly sliced']);
    expect(draft.steps, [
      'For the Pasta: Boil the pasta.',
      'Reserve ½ cup of water, then drain.',
      'For the Sauce: Stir well.',
    ]);
    await tester.pumpWidget(MaterialApp(home: RecipeCardPage(
      recipe: Recipe(id: 'imported', title: 'Sample pasta',
        ingredients: draft.ingredients, steps: draft.steps),
    )));
    await tester.pumpAndSettle();
    final start = find.text('Start cooking');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 3'), findsOneWidget);
    await tester.tap(find.text('Next step'));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(find.text('Reserve ½ cup of water, then drain.'), findsOneWidget);
    expect(find.text('Try a different brand.'), findsNothing);
  });

  final monday = DateTime.utc(2027, 1, 4);

  test('opens only an active recipe from the selected cookbook', () async {
    final db = memoryCookbook()..put(recipe.toJson());
    final source = MealPlanStore(database: db);
    final other = MealPlanStore(householdId: 1, database: memoryCookbook());
    expect((await source.openRecipe(recipe.id))?.steps, recipe.steps);
    expect(await other.openRecipe(recipe.id), isNull);
    db.save([]);
    expect(await source.openRecipe(recipe.id), isNull);
    db.restore(recipe.id);
    expect((await source.openRecipe(recipe.id))?.title, recipe.title);
  });

  testWidgets('opens planned recipe read-only and cooks one step at a time', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(550, 975);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = memoryCookbook()..put(recipe.toJson());
    final store = MealPlanStore(database: db);
    await store.assign(monday, MealSlot.dinner, recipe.id);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: MealPlanner(store: store, today: () => monday)),
    )));
    await tester.pumpAndSettle();

    Future<void> tap(Finder control) async {
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await tap(find.byKey(ValueKey((monday, MealSlot.dinner))));
    await tap(find.text('Open recipe card'));
    expect(find.text('Recipe card'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    await tap(find.text('Start cooking'));
    expect(find.text('Step 1 of 3'), findsOneWidget);
    expect(find.text(recipe.steps.first), findsOneWidget);
    expect(find.text(recipe.steps[1]), findsNothing);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Previous step')).onPressed,
        isNull);

    await tap(find.text('Next step'));
    expect(find.text('Step 2 of 3'), findsOneWidget);
    await tap(find.text('Ingredients'));
    expect(find.text('• 1 cup beans'), findsOneWidget);
    await tap(find.byTooltip('Close ingredients'));
    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(find.text(recipe.steps[1]), findsOneWidget);
    await tap(find.text('Previous step'));
    expect(find.text('Step 1 of 3'), findsOneWidget);
    await tap(find.text('Next step'));
    await tap(find.text('Next step'));
    expect(find.text('Step 3 of 3'), findsOneWidget);
    await tap(find.text('Finish cooking'));
    expect(find.text('Recipe card'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(MealPlanStore.at(await store.week(monday), monday, MealSlot.dinner)?.id, recipe.id);
    expect(db.load().single, recipe.toJson());
  });

  testWidgets('recipe card without steps still allows authorized edits', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RecipeCardPage(
      recipe: const Recipe(id: 'blank', title: 'Notes only', ingredients: [], steps: []),
      save: (_) async => true,
    )));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Start cooking'), findsNothing);
  });
}
