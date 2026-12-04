import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/continue_cooking.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

Recipe example(String id, String title) => Recipe(
  id: id,
  title: title,
  ingredients: const ['1 cup beans'],
  steps: const ['Rinse.', '', 'Simmer gently.', 'Serve.'],
);

RecipeDatabase memoryCookbook() {
  final db = RecipeDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

String revision(Recipe recipe) => RecipeDatabase.cookingRevision(recipe.ingredients, recipe.steps);

void bookmark(RecipeDatabase db, Recipe recipe, int step) {
  db.put(recipe.toJson());
  expect(db.setCookingStep(recipe.id, revision(recipe), step), isTrue);
}

void main() {
  test('only lists active valid bookmarks and counts nonempty steps', () {
    final db = memoryCookbook();
    final soup = example('a', 'Soup');
    final beans = example('b', 'Beans');
    final salad = example('c', 'Salad');
    bookmark(db, soup, 1);
    bookmark(db, beans, 2);
    db.put(salad.toJson());
    expect(db.cookingBookmarks(), [
      (recipeId: 'b', title: 'Beans', step: 2, totalSteps: 3),
      (recipeId: 'a', title: 'Soup', step: 1, totalSteps: 3),
    ]);

    final edited = soup.toJson()..['steps'] = ['Serve.'];
    db.put(edited);
    expect(db.cookingBookmarks().single.recipeId, beans.id);
    db.save([edited, salad.toJson()]);
    expect(db.cookingBookmarks(), isEmpty);
    db.restore(beans.id);
    expect(db.cookingBookmarks(), isEmpty);
  });

  testWidgets('Home resumes directly, then refreshes and stays within the active household', (tester) async {
    final first = memoryCookbook();
    final other = memoryCookbook();
    final soup = example('same-id', 'Household A soup');
    final stew = example('same-id', 'Household B stew');
    bookmark(first, soup, 1);
    bookmark(other, stew, 2);

    Future<void> show(int id, RecipeDatabase db) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: ContinueCooking(householdId: id, openDatabase: () async => db),
      )));
      await tester.pumpAndSettle();
    }

    await show(0, first);
    expect(find.text('Continue cooking'), findsOneWidget);
    expect(find.text('Resume at step 2 of 3'), findsOneWidget);
    expect(find.text(stew.title), findsNothing);
    await tester.tap(find.text(soup.title));
    await tester.pumpAndSettle();
    expect(find.text('Cooking mode'), findsOneWidget);
    expect(find.text('Step 2 of 3'), findsOneWidget);
    await tester.tap(find.text('Next step'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Resume at step 3 of 3'), findsOneWidget);
    await tester.tap(find.text(soup.title));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish cooking'));
    await tester.pumpAndSettle();
    expect(find.text('Continue cooking'), findsNothing);

    await show(1, other);
    expect(find.text(stew.title), findsOneWidget);
    expect(find.text(soup.title), findsNothing);
    expect(other.cookingStep(stew.id, revision(stew), 3), 2);
  });

  testWidgets('a stale shortcut goes away instead of opening an invalid recipe', (tester) async {
    final db = memoryCookbook();
    final recipe = example('a', 'Soup');
    bookmark(db, recipe, 1);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: ContinueCooking(householdId: 0, openDatabase: () async => db),
    )));
    await tester.pumpAndSettle();
    db.save([]);
    await tester.tap(find.text(recipe.title));
    await tester.pumpAndSettle();
    expect(find.text('Cooking mode'), findsNothing);
    expect(find.text('Continue cooking'), findsNothing);
    expect(find.textContaining('Couldn’t open that saved step'), findsOneWidget);
  });
}
