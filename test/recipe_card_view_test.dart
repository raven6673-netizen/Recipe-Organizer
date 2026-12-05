import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

const fullName = 'Roasted Pepper & Bean Bowls';
const original = '$fullName\nA savory weeknight dinner.\n4 servings · 35 min\n\nIngredients\n1 cup beans\nSteps\nRoast peppers.';
const recipe = Recipe(id: 'fixture', title: 'Pepper', ingredients: ['1 cup beans'],
    steps: ['Roast peppers.'], originalSource: original);

void main() {
  test('extracts the whole heading above a PDF-style recipe body', () {
    final draft = RecipeTextDraft.parse(original);
    expect(draft.title, fullName);
    expect(draft.ingredients, ['1 cup beans']);
    expect(draft.steps, ['Roast peppers.']);
    expect(RecipeTextDraft.parse('4 servings\nIngredients\n1 cup beans').title, isNull);
    expect(RecipeTextDraft.parse('$fullName\nNo headings').title, isNull);
  });

  testWidgets('opens a read-only card and returns to the updated card after Save', (tester) async {
    final db = RecipeDatabase(sqlite3.openInMemory());
    RecipeStore.testDatabase = db;
    addTearDown(() { RecipeStore.testDatabase = null; db.close(); });
    await RecipeStore().save([recipe]);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Cookbook()),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pepper'));
    await tester.pumpAndSettle();
    expect(find.text('Recipe card'), findsOneWidget);
    expect(find.text('• 1 cup beans'), findsOneWidget);
    expect(find.text('1. Roast peppers.'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit recipe'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Recipe name'), fullName);
    final save = find.text('Save recipe');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Recipe card'), findsOneWidget);
    expect(find.text(fullName), findsOneWidget);
    expect((await RecipeStore().load()).single.title, fullName);
  });

  testWidgets('favorite and delete write only the recipe that changed', (tester) async {
    final db = RecipeDatabase(sqlite3.openInMemory());
    RecipeStore.testDatabase = db;
    addTearDown(() { RecipeStore.testDatabase = null; db.close(); });
    const soup = Recipe(id: 'soup', title: 'Soup', ingredients: ['1 onion'], steps: ['Simmer.']);
    await RecipeStore().save([recipe, soup]);
    db.db.execute("UPDATE recipes SET updated_at='untouched'");
    String stamp(String id) => db.db.select('SELECT updated_at FROM recipes WHERE id=?', [id]).single['updated_at'] as String;
    // Rewritten ingredient rows get new rowids; untouched rows keep theirs.
    List<Object?> fixtureRows() => db.db.select("SELECT rowid FROM ingredients WHERE recipe_id='fixture'").map((r) => r['rowid']).toList();
    final fixtureIngredients = fixtureRows();

    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Cookbook()),
    )));
    await tester.pumpAndSettle();
    final soupCard = find.ancestor(of: find.text('Soup'), matching: find.byType(Card));
    await tester.tap(find.descendant(of: soupCard, matching: find.byTooltip('Toggle favorite')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: soupCard, matching: find.byIcon(Icons.favorite)), findsOneWidget);
    expect(stamp('fixture'), 'untouched');
    expect(fixtureRows(), fixtureIngredients);
    expect(stamp('soup'), isNot('untouched'));
    expect(db.loadActiveRecipe('soup')!['favorite'], isTrue);

    db.db.execute("UPDATE recipes SET updated_at='untouched'");
    await tester.tap(find.descendant(of: soupCard, matching: find.byTooltip('Delete recipe')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Soup'), findsNothing);
    expect(stamp('fixture'), 'untouched');
    expect(fixtureRows(), fixtureIngredients);
    expect((await RecipeStore().load()).single.id, 'fixture');
    expect((await RecipeStore().load(deleted: true)).single.id, 'soup');
  });

  testWidgets('review never silently overwrites an existing name', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RecipeEditor(recipe: recipe)));
    final extract = find.text('Extract recipe details');
    await tester.ensureVisible(extract);
    await tester.tap(extract);
    await tester.pumpAndSettle();
    expect(find.text('Use recipe name: $fullName'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    await tester.tap(find.text('Apply draft'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Recipe name'))
        .controller!.text, 'Pepper');
    await tester.tap(extract);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use recipe name: $fullName'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply draft'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Recipe name'))
        .controller!.text, fullName);
  });
}
