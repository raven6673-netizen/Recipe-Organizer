import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/grocery_checklist.dart';
import 'package:recipe_organizer/grocery_checklist_page.dart';
import 'package:recipe_organizer/meal_plan.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:recipe_organizer/dietary_watch.dart';
import 'package:recipe_organizer/grocery_store_review.dart';
import 'package:recipe_organizer/pantry_web_product.dart';
import 'package:recipe_organizer/grocery_store_availability.dart';
import 'package:recipe_organizer/pantry_manufacturer_dialog.dart';
import 'package:recipe_organizer/pantry_manufacturer_import.dart';
import 'package:sqlite3/sqlite3.dart';

const out = PantryItem(
  name: 'Example oats', quantity: 0, brand: 'Sample brand', packageSize: '18 oz',
  printedLabel: {PantryLabelField.claims: 'Gluten-Free'},
);
const inStock = PantryItem(name: 'Example rice', quantity: 3);

RecipeDatabase cookbook() {
  final result = RecipeDatabase(sqlite3.openInMemory());
  addTearDown(result.close);
  return result;
}

PantryDatabase pantry() {
  final result = PantryDatabase(sqlite3.openInMemory())..put(out)..put(inStock);
  addTearDown(result.close);
  return result;
}

void main() {
  final monday = DateTime.utc(2027, 1, 4);

  test('manual groceries are deduplicated and stay scoped to week and household', () async {
    final meals = MealPlanStore(database: cookbook());
    final store = GroceryChecklistStore(meals);
    expect(await store.addManual(monday, '  2   lemons  '), isTrue);
    final entry = (await store.load(monday)).extras.single;
    expect(entry.text, '2 lemons');
    await store.checkExtra(monday, entry.id, true);
    expect(await store.addManual(monday, '2 LEMONS'), isFalse);
    expect((await GroceryChecklistStore(meals).load(monday)).extras.single.checked, isTrue);
    final nextWeek = monday.add(const Duration(days: 7));
    expect((await store.load(nextWeek)).extras, isEmpty);
    await store.removeExtra(nextWeek, entry.id);
    expect((await store.load(monday)).extras, hasLength(1));
    final other = GroceryChecklistStore(MealPlanStore(householdId: 2, database: cookbook()));
    expect((await other.load(monday)).extras, isEmpty);
    await expectLater(store.addManual(monday, 'item\nanother item'), throwsFormatException);
    await store.removeExtra(monday, entry.id);
    expect((await store.load(monday)).extras, isEmpty);
  });

  test('adds only selected zero-stock identities and leaves pantry records alone', () async {
    final p = pantry();
    final store = GroceryChecklistStore(
      MealPlanStore(householdId: 2, database: cookbook()),
      openPantry: (id) async {
        expect(id, 2);
        return p;
      },
    );
    final choices = await store.restockChoices();
    expect(choices.single.name, out.name);
    expect(await store.addRestock(monday, choices), 1);
    expect(await store.addRestock(monday, choices), 0);
    final extras = (await store.load(monday)).extras;
    expect(extras.single.text, 'Example oats · Sample brand · 18 oz');
    expect(extras.single.fromPantry, isTrue);
    final unchanged = p.load().singleWhere((row) => row.name == out.name);
    expect(unchanged.quantity, 0);
    expect(unchanged.printedLabel[PantryLabelField.claims], 'Gluten-Free');
    p.put(PantryItem(id: unchanged.id, name: out.name, quantity: 1));
    await expectLater(store.addRestock(monday, choices), throwsStateError);
    expect((await store.load(monday)).extras, hasLength(1));
  });

  testWidgets('adds, checks, and removes extras without a scheduled recipe', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1050);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final p = pantry();
    final store = GroceryChecklistStore(MealPlanStore(database: cookbook()),
        openPantry: (_) async => p);
    await tester.pumpWidget(MaterialApp(home: GroceryChecklistPage(monday: monday, store: store)));
    await tester.pumpAndSettle();
    Future<void> tap(Finder control) async {
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }
    await tap(find.text('Add grocery'));
    await tester.enterText(find.byType(TextField), 'Bag of apples');
    await tester.pumpAndSettle();
    await tap(find.text('Add to checklist'));
    await tap(find.text('Bag of apples'));
    final apple = find.widgetWithText(CheckboxListTile, 'Bag of apples');
    expect(tester.widget<CheckboxListTile>(apple).value, isTrue);

    await tap(find.text('Pick from pantry'));
    expect(find.text(inStock.name), findsNothing);
    expect(find.text('Gluten-Free'), findsNothing);
    const label = 'Example oats · Sample brand · 18 oz';
    await tap(find.text(label));
    await tap(find.text('Add selected to checklist'));
    expect(find.text(label), findsOneWidget);
    await tap(find.byTooltip('Remove Bag of apples from checklist'));
    expect(find.text('Bag of apples'), findsNothing);
    expect((await store.load(monday)).extras.single.text, label);
    expect(p.load().singleWhere((item) => item.name == out.name).quantity, 0);
  });
  testWidgets('store review hides household warnings and keeps missing labels unknown', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(660, 1280);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    PantryManufacturerImport.testFetch = (page) async => page.path.endsWith('flagged')
        ? '<h1>Flagged sauce</h1><h2>Allergens</h2><p>May contain: Milk.</p>'
        : '<script type="application/ld+json">{"@type":"Product","name":"Sauce with no label"}</script>';
    addTearDown(() => PantryManufacturerImport.testFetch = null);
    await tester.pumpWidget(const MaterialApp(home: GroceryStoreReview(
      ingredient: '2 cups sauce',
      watches: {DietaryWatch.dairy},
    )));
    Future<void> check(String url) async {
      final input = find.widgetWithText(TextField, 'Exact store product page URL');
      await tester.ensureVisible(input);
      await tester.enterText(input, url);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check listing'));
      await tester.pumpAndSettle();
    }
    await check('https://grocer.example/products/flagged');
    expect(find.text('Flagged sauce'), findsNothing);
    expect(find.text('Show flagged listings (1)'), findsOneWidget);
    await check('https://grocer.example/products/unknown');
    expect(find.text('Sauce with no label'), findsOneWidget);
    expect(find.text('No dairy-free claim recorded'), findsOneWidget);
    await tester.tap(find.text('Show flagged listings (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Flagged sauce'), findsOneWidget);
    expect(find.text('Dairy / milk: warning flagged'), findsOneWidget);
  });
  test('stock is tied to the exact product, store, and postal code', () {
    const urls = [
      'https://www.walmart.com/store/1781-cortland-ny',
      'https://www.walmart.com/store/5240-ithaca-ny',
    ];
    const walmart = GroceryLocalStore.walmart;
    GroceryAvailability? stock(String offers) => parsePantryWebProduct(
      """
<script type="application/ld+json">{
"@type":"Product","name":"Example sauce","offers":[$offers]
}</script>
""",
      store: walmart,
    ).storeAvailability;
    String offer(String status, [String? branch]) =>
      '{"@type":"Offer","availability":"https://schema.org/$status"'
      '${branch == null ? '' : ',"availableAtOrFrom":{"url":"$branch"}'}}';

    expect(GroceryLocalStore.forListing(Uri.parse('https://walmart.com/ip/123'), '13045'), walmart);
    expect(GroceryLocalStore.forListing(Uri.parse('https://walmart.com/ip/123'), '14850'), isNull);
    expect(stock(offer('InStock')), isNull);
    expect(stock(offer('InStock', urls[1])), isNull);
    expect(stock(offer('InStock', urls[0])), GroceryAvailability.inStock);
    expect(stock('${offer('InStock', urls[1])},${offer('OutOfStock', urls[0])}'),
      GroceryAvailability.outOfStock);
    expect(stock('${offer('InStock', urls[0])},${offer('OutOfStock', urls[0])}'), isNull);
  });
  testWidgets('Cortland pickup opens the retailer and the exact listing', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(650, 1150);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final opened = <Uri>[];
    PantryManufacturerLinks.testOpen = (url) async {
      opened.add(url);
      return true;
    };
    addTearDown(() => PantryManufacturerLinks.testOpen = null);
    await tester.pumpWidget(const MaterialApp(home: GroceryStoreReview(
      ingredient: '2 cups sauce',
      watches: {},
    )));
    await tester.enterText(find.widgetWithText(TextField, 'ZIP or postal code'), '13045');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pickup at Price Chopper Cortland'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pickup at Walmart Cortland'));
    await tester.pumpAndSettle();
    const listing = 'https://www.walmart.com/ip/12345';
    await tester.enterText(find.widgetWithText(TextField, 'Exact store product page URL'), listing);
    await tester.pumpAndSettle();
    final checkPickup = find.text('Check pickup on retailer site');
    await tester.ensureVisible(checkPickup);
    await tester.tap(checkPickup);
    await tester.pumpAndSettle();
    expect(opened.map((url) => url.toString()), [
      'https://shop.pricechopper.com/store/price-chopper-ny/pages/flyers',
      'https://www.walmart.com/',
      listing,
    ]);
  });

}
