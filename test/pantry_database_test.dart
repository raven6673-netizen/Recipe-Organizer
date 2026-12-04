import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('brand migration preserves existing label size and quantity', () {
    final engine = sqlite3.openInMemory();
    engine.execute('CREATE TABLE pantry_items (id INTEGER PRIMARY KEY, name TEXT, '
        'quantity REAL, unit TEXT, location TEXT, expiry TEXT, barcode TEXT, barcode_key TEXT, '
        'package_size TEXT NOT NULL)');
    engine.execute('INSERT INTO pantry_items VALUES (7, ?, ?, ?, ?, ?, ?, ?, ?)',
        ['Oats', 3, 'bags', 'Shelf', null, '036000291452', '00036000291452', '12 oz (340 g)']);
    final db = PantryDatabase(engine);
    addTearDown(db.close);
    final prior = db.findBarcode('036000291452').single;
    expect([prior.brand, prior.quantity, prior.packageSize], ['', 3, '12 oz (340 g)']);
    db.put(PantryItem(id: prior.id, name: prior.name, quantity: prior.quantity, unit: prior.unit,
        barcode: prior.barcode, packageSize: prior.packageSize, brand: ' Example Mills '));
    final updated = db.findBarcode('036000291452').single;
    expect(updated.brand, 'Example Mills');
    expect(updated.matches('example mills'), isTrue);
    expect(updated.packageSize, '12 oz (340 g)');
  });

  test('package size migrates without changing barcode stock or unit', () {
    final engine = sqlite3.openInMemory();
    engine.execute('CREATE TABLE pantry_items (id INTEGER PRIMARY KEY, name TEXT, '
        'quantity REAL, unit TEXT, location TEXT, expiry TEXT, barcode TEXT, barcode_key TEXT)');
    engine.execute('INSERT INTO pantry_items VALUES (7, ?, ?, ?, ?, ?, ?, ?)',
        ['Oats', 3, 'bags', 'Shelf', '2026-12-10', '036000291452', '00036000291452']);
    final db = PantryDatabase(engine);
    addTearDown(db.close);
    final saved = db.findBarcode('036000291452').single;
    expect([saved.id, saved.quantity, saved.unit, saved.packageSize], [7, 3, 'bags', '']);
    db.put(PantryItem(id: saved.id, name: saved.name, quantity: saved.quantity,
        unit: saved.unit, expiry: saved.expiry, location: saved.location,
        barcode: saved.barcode, packageSize: ' 500 g '));
    final updated = db.findBarcode('036000291452').single;
    expect([updated.quantity, updated.unit, updated.packageSize], [3, 'bags', '500 g']);
  });

  test('barcode migration keeps old stock and groups equivalent codes', () {
    final engine = sqlite3.openInMemory();
    engine.execute(
      'CREATE TABLE pantry_items (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'name TEXT NOT NULL, quantity REAL NOT NULL, unit TEXT NOT NULL, '
      'location TEXT NOT NULL, expiry TEXT)',
    );
    engine.execute(
      "INSERT INTO pantry_items VALUES (42, 'Oats', 2.5, 'cups', 'Shelf', '2026-12-10')",
    );
    final db = PantryDatabase(engine);
    addTearDown(db.close);
    final old = db.load().single;
    expect([old.id, old.name, old.quantity, old.unit, old.location, old.expiry, old.barcode],
        [42, 'Oats', 2.5, 'cups', 'Shelf', '2026-12-10', null]);
    db.put(const PantryItem(id: 42, name: 'Oats', quantity: 2.5, barcode: '036000291452'));
    db.put(const PantryItem(name: 'Spare oats', quantity: 1, barcode: '0036000291452'));
    expect(db.findBarcode('036000291452').map((item) => item.name), ['Oats', 'Spare oats']);
    expect(db.findBarcode('0036000291452').first.barcode, '036000291452');
    expect(db.findBarcode('036000291453'), isEmpty);
    expect(() => db.put(const PantryItem(name: 'Bad', quantity: 1, barcode: '036000291453')),
        throwsFormatException);
    final reopened = PantryDatabase(engine);
    expect(reopened.load(), hasLength(2));
    db.put(const PantryItem(id: 42, name: 'Oats', quantity: 2.5));
    expect(db.findBarcode('036000291452').single.name, 'Spare oats');
  });

  test('retail barcode validator keeps leading zeroes and checks valid lengths', () {
    expect(pantryBarcodeKey(' 96385074 '), '00000096385074');
    expect(pantryBarcodeKey('036000291452'), '00036000291452');
    expect(pantryBarcodeKey('0036000291452'), '00036000291452');
    expect(pantryBarcodeKey('00036000291452'), '00036000291452');
    expect(pantryBarcodeKey('036000291453'), isNull);
    expect(pantryBarcodeKey('0360-00291452'), isNull);
    expect(pantryBarcodeKey('36000291452'), isNull);
  });

  test('pantry storage saves, updates and removes items without clearing other stock', () {
    final db = PantryDatabase(sqlite3.openInMemory());
    addTearDown(db.close);
    db.put(const PantryItem(name: ' Oats ', quantity: 2.5, unit: 'cups', location: 'Top shelf', expiry: '2026-12-10'));
    db.put(const PantryItem(name: 'Beans', quantity: 1, unit: 'can'));
    final list = db.load();
    expect(list.map((item) => item.name), ['Beans', 'Oats']);
    final oats = list.last;
    expect(oats.displayQuantity, '2.5 cups');
    expect(oats.matches('oats shelf'), isTrue);
    db.put(PantryItem(id: oats.id, name: oats.name, quantity: 0, unit: oats.unit));
    expect(db.load().last.quantity, 0);
    db.remove(oats.id!);
    expect(db.load().single.name, 'Beans');
  });

  test('expiry uses date-only boundaries and rejects invalid calendar dates', () {
    const item = PantryItem(name: 'Oats', quantity: 1, expiry: '2026-12-10');
    expect(item.expiryOn(DateTime(2026, 12, 2, 23)), PantryExpiry.fresh);
    expect(item.expiryOn(DateTime(2026, 12, 3)), PantryExpiry.soon);
    expect(item.expiryOn(DateTime(2026, 12, 10, 23)), PantryExpiry.soon);
    expect(item.expiryOn(DateTime(2026, 12, 11)), PantryExpiry.past);
    expect(PantryItem.validDateKey('2026-02-30'), isFalse);
    final db = PantryDatabase(sqlite3.openInMemory());
    addTearDown(db.close);
    expect(() => db.put(const PantryItem(name: 'Oats', quantity: -1)), throwsFormatException);
    expect(() => db.put(const PantryItem(name: 'Oats', quantity: 1, expiry: '2026-02-30')), throwsFormatException);
    expect(db.load(), isEmpty);
  });
}
