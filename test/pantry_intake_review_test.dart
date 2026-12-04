import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
