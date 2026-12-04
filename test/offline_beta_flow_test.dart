import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/meal_plan.dart';
import 'package:recipe_organizer/meal_planner.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

const recipe = Recipe(
  id: 'sample-beans',
  title: 'Sample beans',
  ingredients: ['1 cup beans', '2 cups water'],
  steps: ['Rinse beans.', 'Stir for 10 seconds.', 'Serve.'],
);

void main() {
  testWidgets('offline Planner connects groceries, a resumable recipe, and cooked status', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(550, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = RecipeDatabase(sqlite3.openInMemory())..put(recipe.toJson());
    addTearDown(db.close);
    final monday = DateTime.utc(2027, 1, 4);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: MealPlanner(
        store: MealPlanStore(database: db), today: () => monday,
      )),
    )));
    await tester.pumpAndSettle();

    Future<void> tap(Finder control) async {
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    final dinner = find.byKey(ValueKey((monday, MealSlot.dinner)));
    await tap(dinner);
    await tap(find.text(recipe.title));
    await tap(find.text('Grocery checklist'));
    await tap(find.text('1 cup beans'));
    expect(find.text('1 of 2 checked'), findsOneWidget);
    await back();

    await tap(dinner);
    await tap(find.text('Open recipe card'));
    await tap(find.text('Start cooking'));
    await tap(find.text('Next step'));
    await back();
    expect(find.text('Resume cooking: step 2'), findsOneWidget);
    await tap(find.text('Resume cooking: step 2'));
    expect(find.text('Stir for 10 seconds.'), findsOneWidget);
    await tap(find.text('Next step'));
    await tap(find.text('Finish cooking'));
    expect(find.text('Start cooking'), findsOneWidget);
    await back();

    await tap(dinner);
    await tap(find.text('Mark cooked'));
    expect(find.descendant(of: dinner, matching: find.text('Cooked')), findsOneWidget);
    await tap(find.text('Grocery checklist'));
    expect(find.text('1 of 2 checked'), findsOneWidget);
    expect(db.load().single, recipe.toJson());
  });
}
