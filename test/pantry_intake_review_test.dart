import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/dietary_symbols.dart';
import 'package:recipe_organizer/dietary_watch.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_barcode.dart';
import 'package:recipe_organizer/pantry_catalog.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_date_input.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/pantry_web_product.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('expiration keypad formats digits and rejects invalid calendar dates',
      () {
    final value = PantryDateFormatter().formatEditUpdate(
        TextEditingValue.empty,
        const TextEditingValue(
            text: '02292028', selection: TextSelection.collapsed(offset: 8)));
    expect(value.text, '02/29/2028');
    expect(value.selection.extentOffset, 10);
    expect(PantryDateFormatter.dateKey(value.text), '2028-02-29');
    expect(PantryDateFormatter.dateKey('02/29/2026'), isNull);
  });

  test('expands a small UPC-E and groups adjacent front-label words', () {
    expect(
        pantryScannedBarcode('04252614', compressedUpc: true), '042100005264');
    expect(pantryScannedBarcode('04252615', compressedUpc: true), isNull);
    final options = PantryLabelOptions.fromText(
        "STONEMILL\nESSENTIALS\nWILD BILLI'S\nLIL' HOT\nNET WT 4.75 OZ");
    expect(options.groupedLines, contains('STONEMILL ESSENTIALS'));
    expect(options.groupedLines, contains("WILD BILLI'S LIL' HOT"));
    expect(options.groupedLines, isNot(contains(contains('NET WT'))));
  });

  test('website import selects the exact product and preserves explicit claims',
      () {
    const page = '''
<script type="application/ld+json">[
{"@type":"Product","gtin12":"036000291452","name":"Test Gluten-Free Spice",
  "additionalProperty":[{"name":"net weight","value":"3 oz"},{"name":"Contains","value":"milk"},{"name":"nutrition facts","value":"Calories 4"}]},
{"@type":"Product","gtin12":"041390015403","name":"Another spice"}
]</script>
<h2>Ingredients</h2><p>Spices, milk.</p>
<h2>Nutrition Facts</h2><table><tr><td>Calories</td><td>4</td></tr></table>
''';
    final result = parsePantryWebProduct(page, expectedBarcode: '036000291452');
    expect(result.title, 'Test Gluten-Free Spice');
    expect(result.size, '3 oz');
    expect(result.fields[PantryLabelField.claims], contains('Gluten-free.'));
    expect(result.fields[PantryLabelField.claims], contains('Contains: milk'));
    expect(result.fields[PantryLabelField.nutrition], 'Calories 4');
    expect(result.fields[PantryLabelField.ingredients], isNull);
    expect(() => parsePantryWebProduct(page), throwsFormatException);
  });

  test('exact catalog matches import declared gluten and allergen information',
      () {
    final product = PantryCatalog.parseResponse({
      'status': 1,
      'product': {
        'code': '036000291452',
        'product_name': 'Sample seasoning',
        'labels_tags': ['en:gluten-free'],
        'allergens_tags': ['en:milk'],
        'traces_tags': ['en:mustard'],
      },
    }, '036000291452')!;
    expect(product.fields[PantryLabelField.claims],
        'Gluten-free.\nContains: milk.\nMay contain: mustard.');
  });

  testWidgets(
      'home review confirms the website and package together without changing stock',
      (tester) async {
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() {
      PantryStore.testDatabase = null;
      db.close();
    });
    db.put(const PantryItem(
        name: 'Test seasoning',
        quantity: 3,
        category: 'Spices & seasonings',
        manufacturerUrl: 'https://example.com/product/spice',
        webReviewPending: true,
        printedLabel: {
          PantryLabelField.ingredients: 'Spices.'
        },
        manufacturerLabel: {
          PantryLabelField.ingredients: 'Spices.',
          PantryLabelField.claims: 'Gluten-free.'
        }));
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: PantryWebReviewHome(householdId: 0))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review pantry website imports'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compare with package'));
    await tester.pumpAndSettle();
    expect(find.text('Gluten-free.'), findsOneWidget);
    await tester.tap(find.text('Confirm comparison'));
    await tester.pumpAndSettle();
    expect(db.pendingWebCount(), 0);
    expect(db.load().single.quantity, 3);
    expect(db.load().single.category, 'Spices & seasonings');
  });
  testWidgets('calendar mode can switch to the masked date field',
      (tester) async {
    String? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          result = await showDialog<String>(
            context: context,
            builder: (_) => const PantryDateInput(
              current: '2026-12-04',
              startWithCalendar: true,
            ),
          );
        },
        child: const Text('Open date'),
      );
    })));
    await tester.tap(find.text('Open date'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDatePicker), findsOneWidget);
    await tester.tap(find.text('Type date'));
    await tester.pumpAndSettle();
    expect(find.text('12/04/2026'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '02292028');
    expect(find.text('02/29/2028'), findsOneWidget);
    await tester.tap(find.text('Use calendar'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
            .initialDate,
        DateTime(2028, 2, 29));
    await tester.tap(find.text('Use date'));
    await tester.pumpAndSettle();
    expect(result, '2028-02-29');
  });

  testWidgets(
      'bulk changes keep the same item selection and preserve other fields',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(780, 1150);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() {
      PantryStore.testDatabase = null;
      db.close();
    });
    db.put(const PantryItem(
        name: 'Seasoning A', quantity: 2, expiry: '2030-12-04'));
    db.put(const PantryItem(name: 'Seasoning B', quantity: 3));
    db.put(const PantryItem(name: 'Rice', quantity: 1, location: 'Cupboard'));
    final original = db.load();
    expect(() => db.organize({original.first.id!, 999999}, location: 'Wrong'),
        throwsStateError);
    expect(db.load().first.location, 'Cupboard');
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), 'Seasoning');
    await tester.pumpAndSettle();
    final firstItem = find.text('Seasoning A');
    await tester.ensureVisible(firstItem);
    await tester.longPress(firstItem);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byWidgetPredicate(
      (widget) => widget is Checkbox && widget.semanticLabel == 'Select Seasoning A',
    )).value, isTrue);
    await tap('Select visible');
    expect(find.text('2 selected'), findsOneWidget);
    await tap('Change location');
    await tester.enterText(
        find.widgetWithText(TextField, 'Location'), 'Spice rack');
    await tester.pumpAndSettle();
    await tap('Apply');
    expect(find.text('Group by: Location'), findsOneWidget);
    await tap('Change category');
    await tester.enterText(
        find.widgetWithText(TextField, 'Category'), 'Seasonings');
    await tester.pumpAndSettle();
    await tap('Apply');
    expect(find.text('Group by: Category'), findsOneWidget);
    final items = db.load();
    expect(items.first.location, 'Cupboard');
    expect(items.skip(1).map((item) => item.location),
        ['Spice rack', 'Spice rack']);
    expect(items.skip(1).map((item) => item.category),
        ['Seasonings', 'Seasonings']);
    expect(items[1].quantity, 2);
    expect(items[1].expiry, '2030-12-04');
    await tap('Done selecting');
    expect(find.text('Select items'), findsOneWidget);
  });

  testWidgets(
      'website certifications have a verified icon and declared allergens warn',
      (tester) async {
    const website = """
<script type="application/ld+json">{"@type":"Product","name":"Seasoning",
"contains":["Sesame","Soy","Buckwheat"],"certifications":["Certified Gluten-Free"]}</script>
<h2>Certifications</h2><ul><li>Certified Peanut-Free</li><li>Not certified egg-free</li></ul>
""";
    final fields = parsePantryWebProduct(website).fields;
    final claims = fields[PantryLabelField.claims]!;
    expect(DietaryCheck.websiteCertifications(claims).keys,
        unorderedEquals([DietaryWatch.gluten, DietaryWatch.peanuts]));
    expect(claims, contains('Contains: Sesame, Soy, Buckwheat'));
    expect(DietaryCheck.otherWebsiteAllergens(claims), {'Buckwheat'});
    expect(
        DietaryCheck.websiteCertifications(
            'This product is not certified egg-free.'),
        isEmpty);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() {
      PantryStore.testDatabase = null;
      db.close();
    });
    db.put(PantryItem(
      name: 'A Seasoning',
      quantity: 1,
      manufacturerUrl: 'https://example.com/products/seasoning',
      manufacturerLabel: fields,
    ));
    db.put(const PantryItem(
      name: 'B Conflicting Seasoning',
      quantity: 1,
      manufacturerUrl: 'https://example.com/products/conflicting',
      manufacturerLabel: {
        PantryLabelField.claims: 'Certified Gluten-Free\nContains: Wheat.'
      },
    ));
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Certified gluten-free · Verified website claim'),
        findsOneWidget);
    expect(find.byTooltip('Gluten: conflicting label text · Website'),
        findsOneWidget);
    final warnings =
        tester.widgetList<DietarySymbol>(find.byType(DietarySymbol));
    expect(
        warnings.any((symbol) =>
            symbol.category == DietaryWatch.sesame &&
            symbol.status == DietaryStatus.ingredient),
        isTrue);
  });
  testWidgets('a typed category can be picked on another pantry item', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(660, 1150);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() { PantryStore.testDatabase = null; db.close(); });
    db.put(const PantryItem(name: 'Example one', quantity: 1));
    db.put(const PantryItem(name: 'Example two', quantity: 1));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    final input = find.widgetWithText(TextFormField, 'Category');
    await tap(find.text('Example one'));
    await tester.ensureVisible(input);
    await tester.enterText(input, 'Grill spices');
    await tap(find.text('Save item'));
    expect(db.categories(), ['Grill spices']);

    await tap(find.text('Example two'));
    await tap(find.byTooltip('Choose saved category'));
    await tap(find.text('Grill spices'));
    await tap(find.text('Save item'));
    expect(db.load().map((item) => item.category), ['Grill spices', 'Grill spices']);

    db.organize(db.load().map((item) => item.id!).toSet(), category: 'Cooking spices');
    expect(db.categories(), ['Cooking spices', 'Grill spices']);
    for (final item in db.load()) {
      db.remove(item.id!);
    }
    expect(db.categories(), ['Cooking spices', 'Grill spices']);
  });

}
