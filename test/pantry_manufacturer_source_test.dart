import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_manufacturer_dialog.dart';
import 'package:recipe_organizer/pantry_manufacturer_source.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const productUrl = 'https://example.com/products/salted-beans-12oz';

void main() {
  test('accepts a specific HTTPS product link, not other targets', () {
    expect(PantryManufacturerSource.productPage(productUrl)?.host, 'example.com');
    for (final bad in [
      'javascript:alert(1)',
      'http://example.com/products/beans',
      'https://example.com',
      'https://localhost/products/beans',
      'https://192.168.1.1/beans',
      'https://example.com@other.example.com/products/beans',
      'https://example.com:1024/products/beans',
      'https://example.com/a b',
    ]) {
      expect(PantryManufacturerSource.productPage(bad), isNull, reason: bad);
    }
  });

  test('web search uses brand, exact product wording, and pack only', () {
    final search = PantryManufacturerSource.webSearch(
      PantryManufacturerSource.identity(
        name: 'Salted Beans', brand: 'Example Foods', packageSize: '12 oz',
        barcode: '036000291452',
      ),
    );
    expect(search?.host, 'www.google.com');
    expect(search?.queryParameters['q'],
        'Example Foods Salted Beans 12 oz manufacturer nutrition facts ingredients');
    expect(search.toString(), isNot(contains('036000291452')));
    expect(PantryManufacturerSource.webSearch(PantryManufacturerSource.identity()), isNull);
  });

  test('old pantry data migrates without requiring or overwriting a source link', () {
    final raw = sqlite3.openInMemory();
    raw.execute('''
      CREATE TABLE pantry_items (
        id INTEGER PRIMARY KEY, name TEXT, quantity REAL, unit TEXT,
        location TEXT, expiry TEXT, printed_label TEXT NOT NULL DEFAULT '{}'
      )
    ''');
    raw.execute('INSERT INTO pantry_items (id,name,quantity,unit,location,printed_label) '
        'VALUES (1, ?, 2, ?, ?, ?)', ['Test beans', 'cans', 'Shelf',
          '{"ingredients":"Beans, water."}']);
    final db = PantryDatabase(raw);
    addTearDown(db.close);
    final old = db.load().single;
    expect(old.manufacturerUrl, isEmpty);
    expect(old.printedLabel[PantryLabelField.ingredients], 'Beans, water.');
    db.put(PantryItem(id: old.id, name: old.name, quantity: old.quantity,
        manufacturerUrl: productUrl, printedLabel: old.printedLabel));
    final saved = db.load().single;
    expect(saved.manufacturerUrl, productUrl);
    expect(saved.printedLabel, old.printedLabel);
    expect(() => db.put(const PantryItem(name: 'Bad link', quantity: 1,
        manufacturerUrl: 'file:///tmp/data')), throwsFormatException);
  });

  testWidgets('links from Nutrition Facts only after explicit review and save',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(570, 1040);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = PantryDatabase(sqlite3.openInMemory());
    final opens = <Uri>[];
    PantryStore.testDatabase = db;
    PantryManufacturerLinks.testOpen = (uri) async {
      opens.add(uri);
      return true;
    };
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryManufacturerLinks.testOpen = null;
      db.close();
    });
    db.put(const PantryItem(name: 'Salted Beans', brand: 'Example Foods',
        quantity: 2, packageSize: '12 oz',
        printedLabel: {PantryLabelField.ingredients: 'Beans, water.'}));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tap('Nutrition Facts');
    await tap('Find or add manufacturer page');
    expect(opens, isEmpty);
    await tap('Search web for product page');
    expect(opens.single.queryParameters['q'], contains('Salted Beans 12 oz'));
    await tester.enterText(find.widgetWithText(TextField, 'Product page URL'), productUrl);
    final use = find.widgetWithText(FilledButton, 'Use product link');
    await tester.pump();
    expect(tester.widget<FilledButton>(use).onPressed, isNull);
    await tap('I checked the official page matches this product and package');
    await tap('Use product link');
    expect(db.load().single.manufacturerUrl, isEmpty);
    await tap('Save item');
    expect(db.load().single.manufacturerUrl, productUrl);
    expect(db.load().single.printedLabel[PantryLabelField.ingredients], 'Beans, water.');
    await tap('Nutrition Facts');
    await tap('Open manufacturer product page (example.com)');
    expect(opens.last.toString(), productUrl);
  });

  testWidgets('changing package details requires checking the link again',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(570, 1040);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() {
      PantryStore.testDatabase = null;
      db.close();
    });
    db.put(const PantryItem(name: 'Salted Beans', quantity: 2,
        packageSize: '12 oz', manufacturerUrl: productUrl));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salted Beans'));
    await tester.pumpAndSettle();
    final size = find.widgetWithText(TextFormField, 'Package size (optional)');
    await tester.ensureVisible(size);
    await tester.enterText(size, '16 oz');
    await tester.tap(find.text('Save item'));
    await tester.pumpAndSettle();
    expect(find.text('Product details changed. Recheck or remove the manufacturer link before saving.'),
        findsOneWidget);
    expect(db.load().single.packageSize, '12 oz');
  });
}
