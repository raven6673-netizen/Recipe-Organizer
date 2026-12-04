import 'dart:convert';
import 'dart:typed_data';

import 'local_households.dart';
import 'local_pantry_copy.dart';
import 'pantry_database.dart';

class PantryTransferFile {
  static const kind = 'recipe-organizer-pantry-restock';
  static const fileName = 'recipe-organizer-restock.json';
  static const maxProducts = 30;
  static const maxBytes = 64 * 1024;
  static final _unsafeText = RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');

  static Map<String, Object?> fields(PantryCopyProduct item) => {
    'name': item.name, 'brand': item.brand, 'packageSize': item.packageSize,
    'unit': item.unit, 'barcode': item.barcode,
  };

  static PantryCopyProduct parse(Object? value) {
    const keys = {'name', 'brand', 'packageSize', 'unit', 'barcode'};
    if (value is! Map<String, dynamic> ||
        value.length != keys.length || !keys.every(value.containsKey)) {
      throw const FormatException('Invalid product fields.');
    }
    String text(String field, int max, {bool required = false}) {
      final raw = value[field];
      if (raw is! String || raw != raw.trim() || raw.length > max ||
          (required && raw.isEmpty) || _unsafeText.hasMatch(raw)) {
        throw const FormatException('Invalid product text.');
      }
      return raw;
    }
    final barcode = value['barcode'];
    if (barcode != null &&
        (barcode is! String || barcode != barcode.trim() ||
            pantryBarcodeKey(barcode) == null)) {
      throw const FormatException('Invalid product barcode.');
    }
    return (
      id: 0,
      name: text('name', 120, required: true),
      brand: text('brand', 80),
      packageSize: text('packageSize', 80),
      unit: text('unit', 40),
      barcode: barcode as String?,
    );
  }

  static Uint8List encode(Iterable<PantryCopyProduct> products) {
    final entries = products.take(maxProducts + 1).map((item) => fields(parse(fields(item)))).toList();
    _validateCount(entries.length);
    final bytes = utf8.encode(jsonEncode({'format': kind, 'version': 1, 'products': entries}));
    if (bytes.length > maxBytes) throw const FormatException('Restock file is too large.');
    return bytes;
  }

  static List<PantryCopyProduct> decode(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Restock file is empty or too large.');
    }
    final root = jsonDecode(utf8.decode(bytes));
    if (root is! Map<String, dynamic> || root.length != 3 ||
        root['format'] != kind || root['version'] is! int ||
        root['version'] != 1 || root['products'] is! List) {
      throw const FormatException('Not a supported pantry transfer file.');
    }
    final entries = root['products'] as List;
    _validateCount(entries.length);
    return List.unmodifiable(entries.map(parse));
  }

  static void _validateCount(int count) {
    if (count < 1 || count > maxProducts) {
      throw const FormatException('Choose between 1 and 30 products.');
    }
  }
}

typedef PantryTransferCatalog = ({List<PantryCopyProduct> products, int unavailable});

class PantryTransferStore {
  const PantryTransferStore(this.households, {this.openDatabase});
  final LocalHouseholds households;
  final Future<PantryDatabase> Function(int)? openDatabase;

  Future<PantryDatabase> _open(LocalHousehold profile) async {
    void check() {
      if (!households.ready || households.busy || !identical(profile, households.active)) {
        throw StateError('The active local household changed.');
      }
    }
    check();
    final db = await (openDatabase?.call(profile.id) ??
        PantryStore.open(householdId: profile.id));
    check();
    return db;
  }

  Future<PantryTransferCatalog> catalog(LocalHousehold profile) async {
    final db = await _open(profile);
    final eligible = <PantryCopyProduct>[];
    var unavailable = 0;
    for (final product in LocalPantryCopy.readIdentities(db)) {
      try {
        PantryTransferFile.parse(PantryTransferFile.fields(product));
        eligible.add(product);
      } on FormatException {
        unavailable++;
      }
    }
    return (
      products: List<PantryCopyProduct>.unmodifiable(eligible),
      unavailable: unavailable,
    );
  }

  Future<Uint8List> prepareExport(
    LocalHousehold profile, List<PantryCopyProduct> reviewed,
  ) async {
    final latest = {for (final item in (await catalog(profile)).products) item.id: item};
    if (reviewed.any((item) => latest[item.id] != item)) {
      throw StateError('A reviewed product changed.');
    }
    return PantryTransferFile.encode(reviewed);
  }

  Future<PantryCopyResult> importReviewed(LocalHousehold profile, Uint8List reviewedFile) async {
    final reviewed = PantryTransferFile.decode(reviewedFile);
    final dest = await _open(profile);
    final db = dest.database;
    var copied = 0;
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute('''
        CREATE TABLE IF NOT EXISTS pantry_transfer_receipts (
          product_key TEXT PRIMARY KEY
        )
      ''');
      final known = LocalPantryCopy.readIdentities(dest).map(pantryProductCopyKey).toSet();
      for (final item in reviewed) {
        final key = pantryProductCopyKey(item);
        if (!known.add(key) || db.select(
          'SELECT 1 FROM pantry_transfer_receipts WHERE product_key=?', [key],
        ).isNotEmpty) {
          continue;
        }
        dest.put(PantryItem(
          name: item.name, brand: item.brand, packageSize: item.packageSize,
          unit: item.unit, barcode: item.barcode, quantity: 0,
        ));
        db.execute('INSERT INTO pantry_transfer_receipts VALUES (?)', [key]);
        copied++;
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return (copied: copied, skipped: reviewed.length - copied);
  }
}
