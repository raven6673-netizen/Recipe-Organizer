import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/main.dart';
import 'package:recipe_organizer/meal_plan.dart';
import 'package:recipe_organizer/meal_planner.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

const soup = Recipe(id: 'soup', title: 'Example soup',
  ingredients: ['1 cup beans'], steps: ['Simmer.']);
const salad = Recipe(id: 'salad', title: 'Example salad',
  ingredients: ['2 carrots'], steps: ['Chop.']);

RecipeDatabase memoryCookbook() {
  final db = RecipeDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

void main() {
  test('uses Monday and date-only arithmetic across year and DST boundaries', () {
    expect(mealWeekStart(DateTime(2027, 1, 1, 23, 30)), DateTime.utc(2026, 12, 28));
    final sunday = DateTime(2027, 3, 14, 23, 30);
    final monday = mealWeekStart(sunday);
    expect(monday, DateTime.utc(2027, 3, 8));
    expect(monday.add(const Duration(days: 6)), mealDate(sunday));
  });

  test('slots persist, replace without changing recipes, and stay between their week boundaries', () async {
    final db = memoryCookbook()..put(soup.toJson())..put(salad.toJson());
    final store = MealPlanStore(database: db);
    final monday = DateTime.utc(2026, 12, 28);
    final next = monday.add(const Duration(days: 7));
    await store.assign(monday, MealSlot.dinner, soup.id);
    await store.assign(monday, MealSlot.lunch, soup.id);
    await store.assign(monday, MealSlot.dinner, salad.id);
    await store.assign(next, MealSlot.breakfast, soup.id);
    final reopened = MealPlanStore(database: db);
    final week = await reopened.week(monday);
    expect(week.entries, hasLength(2));
    expect(MealPlanStore.at(week, monday, MealSlot.dinner)?.id, salad.id);
    expect(MealPlanStore.at(week, monday, MealSlot.lunch)?.id, soup.id);
    expect((await reopened.week(next)).entries, hasLength(1));
    await reopened.clear(monday, MealSlot.dinner);
    expect((await reopened.week(monday)).entries, hasLength(1));
    expect(db.load(), hasLength(2));
  });

  test('recipe changes update the plan and a deleted reference can still be cleared', () async {
    final db = memoryCookbook()..put(soup.toJson());
    final store = MealPlanStore(database: db);
    final day = DateTime.utc(2027, 1, 5);
    await store.assign(day, MealSlot.lunch, soup.id);
    db.put({...soup.toJson(), 'title': 'Renamed soup'});
    expect(MealPlanStore.at(await store.week(day), day, MealSlot.lunch)?.title,
        'Renamed soup');
    db.save([]);
    final week = await store.week(day);
    expect(week.cookbook, isEmpty);
    expect(MealPlanStore.at(week, day, MealSlot.lunch)?.available, isFalse);
    await expectLater(store.assign(day, MealSlot.dinner, soup.id), throwsStateError);
    expect(MealPlanStore.at(await store.week(day), day, MealSlot.dinner), isNull);
    await store.clear(day, MealSlot.lunch);
    expect((await store.week(day)).entries, isEmpty);
  });

  test('one profile never sees or assigns another profile’s recipe', () async {
    final primary = MealPlanStore(database: memoryCookbook()..put(soup.toJson()));
    final other = MealPlanStore(householdId: 1, database: memoryCookbook());
    final day = DateTime.utc(2026, 12, 4);
    await primary.assign(day, MealSlot.dinner, soup.id);
    expect((await other.week(day)).entries, isEmpty);
    expect((await other.week(day)).cookbook, isEmpty);
    await expectLater(other.assign(day, MealSlot.dinner, soup.id), throwsStateError);
    expect((await primary.week(day)).entries, hasLength(1));
  });

  test('migrates existing slots and sets cooked only on the expected meal', () async {
    final db = memoryCookbook()..put(soup.toJson())..put(salad.toJson());
    db.db.execute('''
      CREATE TABLE meal_plan (
        plan_date TEXT NOT NULL, slot TEXT NOT NULL, recipe_id TEXT NOT NULL,
        last_known_title TEXT NOT NULL, PRIMARY KEY(plan_date,slot)
      )
    ''');
    db.db.execute("INSERT INTO meal_plan VALUES ('2027-01-05','dinner','soup','Old title')");
    final day = DateTime.utc(2027, 1, 5);
    final store = MealPlanStore(database: db);
    Future<PlannedMeal?> dinner() async =>
        MealPlanStore.at(await store.week(day), day, MealSlot.dinner);
    expect((await dinner())?.title, soup.title);
    expect((await dinner())?.cooked, isFalse);
    await store.assign(day, MealSlot.lunch, soup.id);
    await store.setCooked(day, MealSlot.dinner, soup.id, true);
    expect((await dinner())?.cooked, isTrue);
    expect(MealPlanStore.at(await store.week(day), day, MealSlot.lunch)?.cooked, isFalse);
    await store.assign(day, MealSlot.dinner, soup.id);
    expect((await dinner())?.cooked, isTrue);
    await store.assign(day, MealSlot.dinner, salad.id);
    expect((await dinner())?.cooked, isFalse);
    await expectLater(store.setCooked(day, MealSlot.dinner, soup.id, true), throwsStateError);
    expect((await dinner())?.cooked, isFalse);
    await store.setCooked(day, MealSlot.dinner, salad.id, true);
    final reopened = MealPlanStore(database: db);
    expect(MealPlanStore.at(await reopened.week(day), day, MealSlot.dinner)?.cooked, isTrue);
    db.save([soup.toJson()]);
    await expectLater(store.setCooked(day, MealSlot.dinner, salad.id, true), throwsStateError);
    await store.setCooked(day, MealSlot.dinner, salad.id, false);
    expect((await dinner())?.cooked, isFalse);
  });

  test('reviews and copies only matching, available previous-week meals into empty slots', () async {
    final spare = Recipe(id: 'spare', title: 'Spare soup', ingredients: [], steps: ['Serve.']);
    final gone = Recipe(id: 'gone', title: 'Removed recipe', ingredients: [], steps: ['Serve.']);
    final db = memoryCookbook()
      ..put(soup.toJson())..put(salad.toJson())..put(spare.toJson())..put(gone.toJson());
    final store = MealPlanStore(database: db);
    final prior = DateTime.utc(2026, 12, 28);
    final week = DateTime.utc(2027, 1, 4);
    final priorTuesday = prior.add(const Duration(days: 1));
    final tuesday = week.add(const Duration(days: 1));
    await store.assign(prior, MealSlot.breakfast, soup.id);
    await store.assign(prior, MealSlot.lunch, soup.id);
    await store.assign(prior, MealSlot.dinner, gone.id);
    await store.assign(priorTuesday, MealSlot.breakfast, soup.id);
    await store.assign(priorTuesday, MealSlot.dinner, spare.id);
    await store.setCooked(prior, MealSlot.breakfast, soup.id, true);
    await store.assign(week, MealSlot.lunch, salad.id);
    await store.setCooked(week, MealSlot.lunch, salad.id, true);
    db.save([soup.toJson(), salad.toJson(), spare.toJson()]);
    final preview = await store.previewPreviousWeek(week);
    expect(preview.meals.map((m) => (m.day, m.slot)), [
      (week, MealSlot.breakfast),
      (tuesday, MealSlot.breakfast),
      (tuesday, MealSlot.dinner),
    ]);
    expect(preview.occupied, 1);
    expect(preview.unavailable, 1);
    await store.assign(tuesday, MealSlot.breakfast, salad.id);
    db.put({...spare.toJson(), 'title': 'Changed after review'});
    expect(await store.copyPreviousWeek(week, preview.meals), 1);
    expect(await store.copyPreviousWeek(week, preview.meals), 0);
    final destination = await store.week(week);
    expect(MealPlanStore.at(destination, week, MealSlot.breakfast)?.cooked, isFalse);
    expect(MealPlanStore.at(destination, week, MealSlot.lunch)?.cooked, isTrue);
    expect(MealPlanStore.at(destination, tuesday, MealSlot.breakfast)?.id, salad.id);
    expect(MealPlanStore.at(destination, tuesday, MealSlot.dinner), isNull);
    expect(MealPlanStore.at(await store.week(prior), prior, MealSlot.breakfast)?.cooked, isTrue);
    final other = MealPlanStore(householdId: 1, database: memoryCookbook()..put(soup.toJson()));
    expect(await other.copyPreviousWeek(week, preview.meals), 0);
  });

  testWidgets('reviews and confirms copying last week from Planner', (tester) async {
    final db = memoryCookbook()..put(soup.toJson());
    final store = MealPlanStore(database: db);
    final week = DateTime.utc(2027, 1, 4);
    await store.assign(week.subtract(const Duration(days: 7)), MealSlot.dinner, soup.id);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: MealPlanner(store: store, today: () => week),
    ))));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    final copy = find.text('Copy previous week');
    await tap(copy);
    expect(find.textContaining('Dinner: Example soup'), findsOneWidget);
    await tap(find.text('Cancel'));
    expect((await store.week(week)).entries, isEmpty);
    await tap(copy);
    await tap(find.text('Copy 1 meal'));
    expect(find.text('Copied 1 meal.'), findsOneWidget);
    expect(MealPlanStore.at(await store.week(week), week, MealSlot.dinner)?.id, soup.id);
  });

  testWidgets('opens Planner from the app and persists a choice across tab visits', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final cookbook = memoryCookbook()..put(soup.toJson())..put(salad.toJson());
    RecipeStore.testDatabase = cookbook;
    addTearDown(() => RecipeStore.testDatabase = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();

    Future<void> tap(Finder control) async {
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    Finder tab(String label) => find.descendant(
      of: find.byType(NavigationBar), matching: find.text(label),
    );

    await tap(tab('Planner'));
    expect(find.byType(MealPlanner), findsOneWidget);
    final monday = mealWeekStart(DateTime.now());
    final dinner = find.byKey(ValueKey((monday, MealSlot.dinner)));
    await tap(dinner);
    await tester.enterText(find.byType(TextField), 'soup');
    await tester.pumpAndSettle();
    expect(find.text(salad.title), findsNothing);
    await tap(find.text(soup.title));
    expect(find.descendant(of: dinner, matching: find.text(soup.title)), findsOneWidget);
    await tap(dinner);
    await tap(find.text('Mark cooked'));
    expect(find.descendant(of: dinner, matching: find.text('Cooked')), findsOneWidget);
    await tap(find.byTooltip('Next week'));
    expect(find.text(soup.title), findsNothing);
    await tap(find.text('This week'));
    expect(find.text(soup.title), findsOneWidget);
    await tap(tab('Home'));
    await tap(tab('Planner'));
    expect(find.text(soup.title), findsOneWidget);
    await tap(dinner);
    expect(find.descendant(of: dinner, matching: find.text('Cooked')), findsOneWidget);
    await tap(find.text('Undo cooked'));
    expect(find.text('Cooked'), findsNothing);
    await tap(dinner);
    await tap(find.text('Clear meal'));
    expect(find.text(soup.title), findsNothing);
    expect((await MealPlanStore(database: cookbook).week(monday)).entries, isEmpty);
  });
}
