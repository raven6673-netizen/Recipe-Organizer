import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/grocery_checklist.dart';
import 'package:recipe_organizer/meal_plan.dart';
import 'package:recipe_organizer/meal_planner.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

const soup = Recipe(id: 'soup', title: 'Example soup',
  ingredients: ['1 cup beans', 'Salt to taste'], steps: ['Simmer.']);
const rice = Recipe(id: 'rice', title: 'Example rice',
  ingredients: ['1 CUP  BEANS', '2 cups beans'], steps: ['Cook.']);
const empty = Recipe(id: 'empty', title: 'Empty recipe', ingredients: [], steps: []);

RecipeDatabase cookbook() {
  final db = RecipeDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

void main() {
  final monday = DateTime.utc(2027, 1, 4);

  test('groups equal lines without combining or converting different quantities', () async {
    final db = cookbook()..put(soup.toJson())..put(rice.toJson())..put(empty.toJson());
    final meals = MealPlanStore(database: db);
    final list = GroceryChecklistStore(meals);
    await meals.assign(monday, MealSlot.dinner, soup.id);
    await meals.assign(monday, MealSlot.lunch, rice.id);
    await meals.assign(monday, MealSlot.breakfast, empty.id);
    await meals.assign(monday.add(const Duration(days: 7)), MealSlot.dinner, soup.id);
    final week = await list.load(monday.add(const Duration(days: 2)));
    final first = week.lines.singleWhere((line) => line.text == '1 CUP  BEANS');
    expect(first.uses, 2);
    expect(first.recipes, ['Example rice', 'Example soup']);
    expect(week.lines.singleWhere((line) => line.text == '2 cups beans').uses, 1);
    expect(week.lines.singleWhere((line) => line.text == 'Salt to taste').uses, 1);
    expect(week.mealsWithoutIngredients, 1);
    db.save([soup.toJson(), empty.toJson()]);
    final changed = await list.load(monday);
    expect(changed.unavailableMeals, 1);
    expect(changed.lines.singleWhere((line) => line.text == '1 cup beans').uses, 1);
  });

  test('checkmarks persist per plan and do not hide new uses or changed amounts', () async {
    final db = cookbook()..put(soup.toJson());
    final meals = MealPlanStore(database: db);
    final list = GroceryChecklistStore(meals);
    final next = monday.add(const Duration(days: 7));
    await meals.assign(monday, MealSlot.dinner, soup.id);
    await meals.assign(next, MealSlot.dinner, soup.id);
    final original = (await list.load(monday)).lines.first;
    await list.mark(monday, original.key, true);
    expect((await GroceryChecklistStore(meals).load(monday)).lines.first.checked, isTrue);
    expect((await list.load(next)).lines.first.checked, isFalse);
    final other = GroceryChecklistStore(MealPlanStore(householdId: 1, database: cookbook()));
    expect((await other.load(monday)).lines, isEmpty);
    await meals.assign(monday, MealSlot.lunch, soup.id);
    expect((await list.load(monday)).lines.first.checked, isFalse);
    await expectLater(list.mark(monday, original.key, true), throwsStateError);
    final grouped = (await list.load(monday)).lines.first;
    await list.mark(monday, grouped.key, true);
    db.put({...soup.toJson(), 'ingredients': ['3 cups beans', 'Salt to taste']});
    final changed = (await list.load(monday)).lines.first;
    expect(changed.text, '3 cups beans');
    expect(changed.checked, isFalse);
  });

  testWidgets('opens the viewed week from Planner and remembers checkmarks on reopen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final db = cookbook()..put(soup.toJson());
    final meals = MealPlanStore(database: db);
    await meals.assign(monday, MealSlot.dinner, soup.id);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: MealPlanner(store: meals, today: () => monday)),
    )));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final control = find.text(label);
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await tap('Grocery checklist');
    expect(find.text('0 of 2 checked'), findsOneWidget);
    await tap('1 cup beans');
    expect(find.text('1 of 2 checked'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('Grocery checklist');
    expect(find.text('1 of 2 checked'), findsOneWidget);
    final checked = find.widgetWithText(CheckboxListTile, '1 cup beans');
    expect(tester.widget<CheckboxListTile>(checked).value, isTrue);
    await tap('1 cup beans');
    expect(find.text('0 of 2 checked'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final nextWeek = find.byTooltip('Next week');
    await tester.ensureVisible(nextWeek);
    await tester.pumpAndSettle();
    await tester.tap(nextWeek, warnIfMissed: true);
    await tester.pumpAndSettle();
    await tap('Grocery checklist');
    expect(find.textContaining('No ingredients yet'), findsOneWidget);
  });
}
