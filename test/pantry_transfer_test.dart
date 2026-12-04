import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/local_households.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/pantry_transfer.dart';
import 'package:recipe_organizer/pantry_transfer_page.dart';
import 'package:recipe_organizer/recipe_transfer_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

const product = PantryItem(
  name: 'Sample soup', quantity: 5, unit: 'cans', brand: 'Example brand',
  packageSize: '12 oz', barcode: '036000291452',
  expiry: '2030-01-05', location: 'Example shelf',
  manufacturerUrl: 'https://example.com/sample',
  manufacturerLabel: {PantryLabelField.nutrition: 'Example nutrition text'},
  printedLabel: {PantryLabelField.claims: 'Gluten-Free'},
);

const fields = {
  'name': 'Sample soup', 'brand': 'Example brand', 'packageSize': '12 oz',
  'unit': 'cans', 'barcode': '036000291452',
};

Future<LocalHouseholds> registry() async {
  SharedPreferences.setMockInitialValues({
    LocalHouseholds.storageKey: '{"active":0,"names":["My kitchen","Weekend kitchen"]}',
  });
  final h = LocalHouseholds();
  await h.load();
  addTearDown(h.dispose);
  return h;
}

PantryDatabase memoryPantry() {
  final db = PantryDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

class MemoryFiles extends RecipeTransferIO {
  Uint8List? bytes;

  @override
  Future<Uint8List?> open() async => bytes;

  @override
  Future<bool> save(Uint8List bytes) async {
    this.bytes = Uint8List.fromList(bytes);
    return true;
  }
}

void main() {
  test('rejects unsupported versions, stock fields, claims, and invalid barcodes', () {
    Uint8List pack(List<Object> products, {int version = 1}) => utf8.encode(jsonEncode({
      'format': PantryTransferFile.kind, 'version': version, 'products': products,
    }));
    final decoded = PantryTransferFile.decode(pack([fields])).single;
    expect(PantryTransferFile.fields(decoded), fields);
    expect(decoded.id, 0);
    for (final bad in [
      pack([fields], version: 2),
      pack([{...fields, 'quantity': 5}]),
      pack([{...fields, 'claims': 'Gluten-Free'}]),
      pack([{...fields, 'barcode': '036000291453'}]),
      pack([{...fields, 'name': 'Line one\nLine two'}]),
      pack(List.filled(PantryTransferFile.maxProducts + 1, fields)),
      Uint8List(PantryTransferFile.maxBytes + 1),
    ]) {
      expect(() => PantryTransferFile.decode(bad), throwsFormatException);
    }
  });

  test('exports identities only and imports new rows as out of stock', () async {
    final h = await registry();
    final source = memoryPantry()..put(product);
    final dest = memoryPantry();
    final service = PantryTransferStore(h, openDatabase: (id) async => id == 0 ? source : dest);
    final list = (await service.catalog(h.active)).products;
    final bytes = await service.prepareExport(h.active, list);
    expect(PantryTransferFile.fields(PantryTransferFile.decode(bytes).single), fields);
    expect(utf8.decode(bytes), isNot(contains('Example shelf')));
    expect(utf8.decode(bytes), isNot(contains('Gluten-Free')));
    await h.select(1);
    await expectLater(service.prepareExport(h.profiles.first, list), throwsStateError);
    expect(await service.importReviewed(h.active, bytes), (copied: 1, skipped: 0));
    final imported = dest.load().single;
    expect(imported.quantity, 0);
    expect(imported.expiry, isNull);
    expect(imported.barcode, product.barcode);
    expect(imported.manufacturerLabel, isEmpty);
    expect(imported.printedLabel, isEmpty);
    dest.put(PantryItem(id: imported.id, name: 'Destination name', quantity: 2,
      barcode: '0036000291452'));
    expect(await service.importReviewed(h.active, bytes), (copied: 0, skipped: 1));
    expect(dest.load().single.quantity, 2);
    dest.remove(imported.id!);
    expect(await service.importReviewed(h.active, bytes), (copied: 0, skipped: 1));
    expect(dest.load(), isEmpty);
    expect(source.load().single.quantity, 5);
    await h.select(0);
    source.put(PantryItem(id: list.single.id, name: 'Changed', quantity: 1));
    await expectLater(service.prepareExport(h.active, list), throwsStateError);
  });

  testWidgets('reviews exact pantry fields before export and import', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final h = (await tester.runAsync(registry))!;
    final source = memoryPantry()..put(product);
    final dest = memoryPantry();
    final service = PantryTransferStore(h, openDatabase: (id) async => id == 0 ? source : dest);
    final files = MemoryFiles();

    Widget screen() => MaterialApp(home: PantryTransferPage(
      households: h, store: service, files: files,
    ));
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final finder = find.text(label);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap('Choose pantry products to export');
    await tap(product.name);
    await tap('Review export');
    expect(find.text('Barcode: 036000291452'), findsOneWidget);
    expect(find.text('Gluten-Free'), findsNothing);
    expect(files.bytes, isNull);
    await tap('Save pantry restock file');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => h.select(1));
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    await tap('Open pantry restock file');
    expect(find.text('Import to: Weekend kitchen'), findsOneWidget);
    expect(dest.load(), isEmpty);
    await tap('Cancel');
    expect(dest.load(), isEmpty);
    await tap('Open pantry restock file');
    await tap('Import as out of stock');
    expect(dest.load().single.quantity, 0);
    expect(dest.load().single.printedLabel, isEmpty);
  });
}
