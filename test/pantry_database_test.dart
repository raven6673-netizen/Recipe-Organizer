import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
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
