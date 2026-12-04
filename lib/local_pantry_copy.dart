import 'dart:convert';

import 'local_households.dart';
import 'pantry_database.dart';

typedef PantryCopyProduct = ({
  int id,
  String name,
  String brand,
  String packageSize,
  String unit,
  String? barcode,
});

typedef PantryCopyResult = ({int copied, int skipped});

String pantryProductCopyKey(PantryCopyProduct product) {
  final barcode = pantryBarcodeKey(product.barcode ?? '');
  if (barcode != null) return 'barcode:$barcode';
  String normalized(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return 'text:${jsonEncode([
    normalized(product.name),
    normalized(product.brand),
    normalized(product.packageSize),
    normalized(product.unit),
  ])}';
}

class LocalPantryCopyPlan {
  LocalPantryCopyPlan(this.source, this.destination, Iterable<PantryCopyProduct> products)
      : products = List.unmodifiable(products) {
    if (source.id == destination.id ||
        this.products.isEmpty ||
        this.products.length > LocalPantryCopy.maxSelection ||
        this.products.map((item) => item.id).toSet().length != this.products.length) {
      throw const FormatException('Choose a destination and distinct pantry products.');
    }
  }

  final LocalHousehold source, destination;
  final List<PantryCopyProduct> products;
}

/// Copies product identity only. Quantity and all label evidence stay local
/// to the package and household where they were originally recorded.
class LocalPantryCopy {
  const LocalPantryCopy(this.households, {this.openDatabase});

  static const maxSelection = 30;
  final LocalHouseholds households;
  final Future<PantryDatabase> Function(int)? openDatabase;

  Future<PantryDatabase> _db(int id) =>
      openDatabase?.call(id) ?? PantryStore.open(householdId: id);

  void _checkSource(LocalHousehold source) {
    if (!households.ready || households.busy || !identical(households.active, source)) {
      throw StateError('The active local household changed.');
    }
  }

  void _checkPlan(LocalPantryCopyPlan plan) {
    _checkSource(plan.source);
    if (!households.profiles.any((profile) => identical(profile, plan.destination))) {
      throw StateError('Unknown destination household.');
    }
  }

  static List<PantryCopyProduct> readIdentities(PantryDatabase db) => [
    for (final row in db.productCopyFields())
      (
        id: row['id'] as int,
        name: row['name'] as String,
        brand: row['brand'] as String,
        packageSize: row['package_size'] as String,
        unit: row['unit'] as String,
        barcode: row['barcode'] as String?,
      ),
  ];

  Future<List<PantryCopyProduct>> load(LocalHousehold source) async {
    _checkSource(source);
    final db = await _db(source.id);
    _checkSource(source);
    return readIdentities(db);
  }

  Future<PantryCopyResult> copy(LocalPantryCopyPlan plan) async {
    _checkPlan(plan);
    final from = await _db(plan.source.id);
    final to = await _db(plan.destination.id);
    _checkPlan(plan);
    final latest = {for (final product in readIdentities(from)) product.id: product};
    if (plan.products.any((item) => latest[item.id] != item)) {
      throw StateError('A selected product changed after review.');
    }
    final db = to.database;
    var copied = 0;
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute('''
        CREATE TABLE IF NOT EXISTS local_pantry_copy_receipts (
          source_household INTEGER NOT NULL,
          source_item INTEGER NOT NULL,
          PRIMARY KEY(source_household,source_item)
        )
      ''');
      final known = readIdentities(to).map(pantryProductCopyKey).toSet();
      for (final item in plan.products) {
        final sourceKey = [plan.source.id, item.id];
        if (db.select('''
          SELECT 1 FROM local_pantry_copy_receipts
          WHERE source_household=? AND source_item=?
        ''', sourceKey).isNotEmpty || !known.add(pantryProductCopyKey(item))) {
          continue;
        }
        to.put(PantryItem(
          name: item.name, brand: item.brand, packageSize: item.packageSize,
          unit: item.unit, barcode: item.barcode, quantity: 0,
        ));
        db.execute('INSERT INTO local_pantry_copy_receipts VALUES (?,?)', sourceKey);
        copied++;
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return (copied: copied, skipped: plan.products.length - copied);
  }
}
