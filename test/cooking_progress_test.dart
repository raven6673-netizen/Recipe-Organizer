import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

const recipe = Recipe(
  id: 'soup',
  title: 'Soup',
  ingredients: ['1 cup beans'],
  steps: ['Rinse.', '', 'Simmer for 10 seconds.', 'Serve.'],
);

void main() {
  final revision = RecipeDatabase.cookingRevision(recipe.ingredients, recipe.steps);

  test('survives reopening and is independent per cookbook and recipe', () {
    final dir = Directory.systemTemp.createTempSync('cooking_progress_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final filename = '${dir.path}${Platform.pathSeparator}cookbook.sqlite';
    final original = RecipeDatabase(sqlite3.open(filename));
    try {
      original.put(recipe.toJson());
      expect(original.setCookingStep(recipe.id, revision, 1), isTrue);
      expect(original.setCookingStep(recipe.id, revision, 3), isFalse);
      // Metadata changes do not invalidate the text-based bookmark.
      original.put(recipe.toggleFavorite().toJson());
    } finally {
      original.close();
    }
    final reopened = RecipeDatabase(sqlite3.open(filename));
    final other = RecipeDatabase(sqlite3.openInMemory());
    addTearDown(reopened.close);
    addTearDown(other.close);
    other.put(recipe.toJson());
    expect(other.cookingStep(recipe.id, revision, 3), isNull);
    expect(reopened.cookingStep(recipe.id, revision, 3), 1);
    expect(reopened.cookingStep('another-recipe', revision, 3), isNull);
    expect(reopened.load().single, recipe.toggleFavorite().toJson());
  });

  test('edits and deletion invalidate a bookmark; a stale card cannot recreate it', () {
    final db = RecipeDatabase(sqlite3.openInMemory())..put(recipe.toJson());
    addTearDown(db.close);
    expect(db.setCookingStep(recipe.id, revision, 2), isTrue);
    final edited = recipe.toJson()..['ingredients'] = ['2 cups beans'];
    final editedRevision = RecipeDatabase.cookingRevision(edited['ingredients'] as List, recipe.steps);
    db.put(edited);
    expect(db.cookingStep(recipe.id, revision, 3), isNull);
    expect(db.cookingStep(recipe.id, editedRevision, 3), isNull);
    expect(db.setCookingStep(recipe.id, revision, 1), isFalse);
    db.put(recipe.toJson());
    expect(db.cookingStep(recipe.id, revision, 3), isNull);
    expect(db.setCookingStep(recipe.id, revision, 1), isTrue);
    db.save([]);
    expect(db.setCookingStep(recipe.id, revision, 2), isFalse);
    db.restore(recipe.id);
    expect(db.cookingStep(recipe.id, revision, 3), isNull);
  });

  testWidgets('leaving keeps the step but not the timer, finishing and restarting clear it', (tester) async {
    final db = RecipeDatabase(sqlite3.openInMemory())..put(recipe.toJson());
    addTearDown(db.close);

    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return Scaffold(body: TextButton(
        onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => RecipeCardPage(recipe: recipe, cookingDatabase: () async => db),
        )),
        child: const Text('Open soup'),
      ));
    })));

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tap('Open soup');
    await tap('Start cooking');
    await tap('Next step');
    expect(find.text('Step 2 of 3'), findsOneWidget);
    await tap('Set timer');
    await tap('Start timer');
    await back();
    await tap('Leave and stop timer');
    await back();
    await tap('Open soup');
    await tap('Resume cooking: step 2');
    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(find.text('Set timer'), findsOneWidget);
    await tap('Next step');
    await tap('Finish cooking');
    expect(find.text('Start cooking'), findsOneWidget);
    expect(db.cookingStep(recipe.id, revision, 3), isNull);

    await tap('Start cooking');
    await tap('Next step');
    await back();
    await tap('Start over');
    expect(find.text('Step 1 of 3'), findsOneWidget);
    await back();
    expect(find.text('Start cooking'), findsOneWidget);
    expect(db.load().single, recipe.toJson());
  });
}
