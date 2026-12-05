import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/grocery_checklist.dart';
import 'package:recipe_organizer/grocery_checklist_page.dart';
import 'package:recipe_organizer/meal_plan.dart';
import 'package:recipe_organizer/meal_planner.dart';
import 'package:recipe_organizer/pantry_database.dart';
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

  test('plain text includes remaining groceries, not recipe names or checked items', () {
    final text = remainingGroceryText((
      extras: [
        (id: 1, text: 'Olive oil', fromPantry: true, checked: false),
        (id: 2, text: 'Soap', fromPantry: false, checked: true),
      ],
      lines: [
        (key: 'a', text: '1 cup\n beans', uses: 2, recipes: ['Private recipe title'], checked: false),
        (key: 'b', text: 'Salt', uses: 1, recipes: [], checked: true),
      ],
      unavailableMeals: 1,
      mealsWithoutIngredients: 1,
    ));
    expect(text, '• Olive oil\n• 1 cup beans (2 uses)');
  });

  testWidgets('copies unchecked items from the open week without changing checkmarks', (tester) async {
    final db = cookbook()..put(soup.toJson());
    final meals = MealPlanStore(database: db);
    final list = GroceryChecklistStore(meals);
    await meals.assign(monday, MealSlot.dinner, soup.id);
    await list.addManual(monday, 'Dish soap');
    await list.addManual(monday, 'Olive oil');
    await list.addManual(monday.add(const Duration(days: 7)), 'Next week only');
    final original = await list.load(monday);
    await list.mark(monday, original.lines.first.key, true);
    await list.checkExtra(monday, original.extras.last.id, true);

    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final copied = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(home: GroceryChecklistPage(monday: monday, store: list)));
    await tester.pumpAndSettle();
    expect(copied, isEmpty);
    final copy = find.text('Copy remaining groceries');
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copied, ['• Dish soap\n• Salt to taste']);
    expect(find.text('Remaining groceries copied.'), findsOneWidget);
    final after = await list.load(monday);
    expect(after.lines.first.checked, isTrue);
    expect(after.extras.first.checked, isFalse);
    expect(after.extras.last.checked, isTrue);
  });

  test('finds planned lines that the pantry has in stock', () async {
    final db = cookbook()..put(soup.toJson());
    final pantry = PantryDatabase(sqlite3.openInMemory())
      ..put(const PantryItem(name: 'Coarse Kosher Salt', quantity: 1))
      ..put(const PantryItem(name: 'Black beans', quantity: 0));
    addTearDown(pantry.close);
    final meals = MealPlanStore(database: db);
    final list = GroceryChecklistStore(meals, openPantry: (_) async => pantry);
    await meals.assign(monday, MealSlot.dinner, soup.id);
    final week = await list.load(monday);
    final found = await list.pantryMatches(week.lines, DateTime(2026, 12, 5));
    final salt = week.lines.singleWhere((line) => line.text == 'Salt to taste');
    expect(found, {salt.key: 'Coarse Kosher Salt'}, reason: 'beans are out of stock');
    expect(remainingGroceryText(week, skip: found.keys.toSet()), '• 1 cup beans');
    expect(remainingGroceryText(week), '• 1 cup beans\n• Salt to taste');
  });

  testWidgets('lists pantry items last and leaves them out of the copy', (tester) async {
    final db = cookbook()..put(soup.toJson());
    final pantry = PantryDatabase(sqlite3.openInMemory())
      ..put(const PantryItem(name: 'Coarse Kosher Salt', quantity: 1));
    addTearDown(pantry.close);
    final meals = MealPlanStore(database: db);
    final list = GroceryChecklistStore(meals, openPantry: (_) async => pantry);
    await meals.assign(monday, MealSlot.dinner, soup.id);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final copied = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(home: GroceryChecklistPage(monday: monday, store: list)));
    await tester.pumpAndSettle();
    final heading = find.text('Probably in your pantry');
    expect(heading, findsOneWidget);
    expect(find.textContaining('In pantry: Coarse Kosher Salt'), findsOneWidget);
    expect(tester.getTopLeft(find.text('1 cup beans')).dy, lessThan(tester.getTopLeft(heading).dy));
    expect(tester.getTopLeft(find.text('Salt to taste')).dy, greaterThan(tester.getTopLeft(heading).dy));
    expect(find.text('Copy leaves out 1 item found in your pantry.'), findsOneWidget);
    final copy = find.text('Copy remaining groceries');
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copied, ['• 1 cup beans']);
  });

  testWidgets('hides checked ingredients and extras without clearing them', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 950);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = cookbook()..put(soup.toJson());
    final meals = MealPlanStore(database: db);
    final list = GroceryChecklistStore(meals);
    await meals.assign(monday, MealSlot.dinner, soup.id);
    await list.addManual(monday, 'Dish soap');
    final initial = await list.load(monday);
    await list.mark(monday, initial.lines.first.key, true);
    await list.checkExtra(monday, initial.extras.single.id, true);
    await tester.pumpWidget(MaterialApp(home: GroceryChecklistPage(monday: monday, store: list)));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final finder = find.text(label);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    expect(find.text('2 of 3 checked'), findsOneWidget);
    await tap('Hide checked items');
    expect(find.text('Dish soap'), findsNothing);
    expect(find.text('1 cup beans'), findsNothing);
    expect(find.text('Salt to taste'), findsOneWidget);
    await tap('Salt to taste');
    expect(find.text('3 of 3 checked'), findsOneWidget);
    expect(find.textContaining('All listed groceries are checked'), findsOneWidget);
    expect(find.text('Salt to taste'), findsNothing);
    await tap('Hide checked items');
    expect(find.text('Dish soap'), findsOneWidget);
    expect(find.text('1 cup beans'), findsOneWidget);
    expect(find.text('Salt to taste'), findsOneWidget);
    final after = await list.load(monday);
    expect(after.lines.every((line) => line.checked), isTrue);
    expect(after.extras.single.checked, isTrue);
  });

  testWidgets('searches labels across both groups and combines with hiding checked groceries', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = cookbook()..put(soup.toJson());
    final meals = MealPlanStore(database: db);
    final list = GroceryChecklistStore(meals);
    await meals.assign(monday, MealSlot.dinner, soup.id);
    await list.addManual(monday, 'Canned black beans');
    final initial = await list.load(monday);
    await list.mark(monday, initial.lines.first.key, true);
    await tester.pumpWidget(MaterialApp(home: GroceryChecklistPage(monday: monday, store: list)));
    await tester.pumpAndSettle();

    final search = find.byType(TextField);
    await tester.enterText(search, '  BEANS  ');
    await tester.pumpAndSettle();
    expect(find.text('1 cup beans'), findsOneWidget);
    expect(find.text('Canned black beans'), findsOneWidget);
    expect(find.text('Salt to taste'), findsNothing);
    await tester.tap(find.text('Hide checked items'));
    await tester.pumpAndSettle();
    expect(find.text('1 cup beans'), findsNothing);
    expect(find.text('Canned black beans'), findsOneWidget);
    await tester.enterText(search, 'CANNED   beans');
    await tester.pumpAndSettle();
    expect(find.text('Canned black beans'), findsOneWidget);
    await tester.enterText(search, 'cup beans');
    await tester.pumpAndSettle();
    expect(find.text('No unchecked groceries match.'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear grocery search'));
    await tester.pumpAndSettle();
    expect(find.text('Salt to taste'), findsOneWidget);
    expect(find.text('1 cup beans'), findsNothing);
    expect((await list.load(monday)).lines.first.checked, isTrue);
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
