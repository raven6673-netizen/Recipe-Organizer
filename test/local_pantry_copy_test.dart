import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/local_households.dart';
import 'package:recipe_organizer/local_pantry_copy.dart';
import 'package:recipe_organizer/local_pantry_copy_page.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

const product = PantryItem(
  name: 'Example beans',
  brand: 'Example pantry',
  quantity: 8,
  unit: 'cans',
  packageSize: '12 oz',
  barcode: '036000291452',
  expiry: '2030-01-12',
  location: 'Upstairs cabinet',
  manufacturerUrl: 'https://example.com/beans',
  manufacturerLabel: {PantryLabelField.ingredients: 'Synthetic ingredients'},
  printedLabel: {PantryLabelField.claims: 'Gluten-Free'},
);

Future<LocalHouseholds> registry() async {
  SharedPreferences.setMockInitialValues({
    LocalHouseholds.storageKey: '{"active":0,"names":["My kitchen","Weekend kitchen"]}',
  });
  final households = LocalHouseholds();
  await households.load();
  addTearDown(households.dispose);
  return households;
}

PantryDatabase pantry() {
  final db = PantryDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

void main() {
  test('copies product identity only and remembers a prior copy after deletion', () async {
    final h = await registry();
    final source = pantry()..put(product);
    final dest = pantry();
    final service = LocalPantryCopy(h, openDatabase: (id) async => id == 0 ? source : dest);
    final selected = await service.load(h.active);
    final plan = LocalPantryCopyPlan(h.active, h.profiles[1], selected);
    expect(await service.copy(plan), (copied: 1, skipped: 0));

    final copy = dest.load().single;
    expect(copy.name, product.name);
    expect(copy.barcode, product.barcode);
    expect(copy.brand, product.brand);
    expect(copy.packageSize, product.packageSize);
    expect(copy.unit, product.unit);
    expect(copy.quantity, 0);
    expect(copy.expiry, isNull);
    expect(copy.location, isEmpty);
    expect(copy.manufacturerUrl, isEmpty);
    expect(copy.manufacturerLabel, isEmpty);
    expect(copy.printedLabel, isEmpty);
    expect(source.load().single.quantity, 8);
    expect(source.load().single.printedLabel[PantryLabelField.claims], 'Gluten-Free');
    expect(await service.copy(plan), (copied: 0, skipped: 1));
    dest.remove(copy.id!);
    expect(await service.copy(plan), (copied: 0, skipped: 1));
    expect(dest.load(), isEmpty);
  });

  test('matches equivalent barcodes and refuses a stale reviewed item', () async {
    final h = await registry();
    final source = pantry()..put(product);
    final dest = pantry()..put(const PantryItem(
      name: 'Existing product', quantity: 4, barcode: '0036000291452',
    ));
    final service = LocalPantryCopy(h, openDatabase: (id) async => id == 0 ? source : dest);
    final selected = await service.load(h.active);
    final plan = LocalPantryCopyPlan(h.active, h.profiles[1], selected);
    expect(await service.copy(plan), (copied: 0, skipped: 1));
    expect(dest.load().single.quantity, 4);
    source.put(PantryItem(id: selected.single.id, name: 'Changed product', quantity: 9));
    await expectLater(service.copy(plan), throwsStateError);
    await h.select(1);
    await expectLater(service.copy(plan), throwsStateError);
    expect(dest.load().single.name, 'Existing product');
  });

  test('rolls back the whole selection if an insert fails', () async {
    final h = await registry();
    final source = pantry()
      ..put(product)
      ..put(const PantryItem(name: 'Z item', quantity: 4));
    final dest = pantry();
    dest.database.execute("""
      CREATE TRIGGER test_reject BEFORE INSERT ON pantry_items
      WHEN NEW.name = 'Z item'
      BEGIN
        SELECT RAISE(ABORT, 'test only');
      END;
    """);
    final service = LocalPantryCopy(h, openDatabase: (id) async => id == 0 ? source : dest);
    final plan = LocalPantryCopyPlan(h.active, h.profiles[1], await service.load(h.active));
    await expectLater(service.copy(plan), throwsA(isA<SqliteException>()));
    expect(dest.load(), isEmpty);
    dest.database.execute('DROP TRIGGER test_reject');
    expect(await service.copy(plan), (copied: 2, skipped: 0));
  });

  testWidgets('displays the exact product fields before copying to the other pantry', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 950);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final h = (await tester.runAsync(registry))!;
    final source = pantry()..put(product);
    final dest = pantry();
    final service = LocalPantryCopy(h, openDatabase: (id) async => id == 0 ? source : dest);
    await tester.pumpWidget(MaterialApp(home: LocalPantryCopyPage(households: h, service: service)));
    await tester.pumpAndSettle();
    Future<void> tap(Finder control) async {
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }
    await tap(find.byKey(const ValueKey('pantry-copy-destination')));
    await tap(find.text('Weekend kitchen').last);
    await tap(find.text(product.name));
    await tap(find.text('Review selected pantry products'));
    expect(find.text('To: Weekend kitchen'), findsOneWidget);
    expect(find.textContaining('Barcode: 036000291452'), findsOneWidget);
    expect(find.textContaining('quantity 0'), findsOneWidget);
    expect(find.text('Gluten-Free'), findsNothing);
    expect(dest.load(), isEmpty);
    await tap(find.text('Cancel'));
    expect(dest.load(), isEmpty);
    await tap(find.text('Review selected pantry products'));
    await tap(find.text('Copy as out of stock'));
    expect(dest.load().single.quantity, 0);
    expect(find.textContaining('Copied 1 to Weekend kitchen'), findsOneWidget);
  });
}
