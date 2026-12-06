import 'dart:io';

import 'local_households.dart';
import 'pantry_manufacturer_source.dart';
import 'pantry_printed_label.dart';

import 'package:sqlite3/sqlite3.dart';

/// Validates retail barcodes and normalizes equivalent UPC/EAN representations.
String? pantryBarcodeKey(String input) {
  final value = input.trim();
  if (!RegExp(r'^(?:[0-9]{8}|[0-9]{12,14})$').hasMatch(value)) {
    return null;
  }
  var sum = 0;
  var weight = 3;
  for (var i = value.length - 2; i >= 0; i--) {
    sum += (value.codeUnitAt(i) - 48) * weight;
    weight = 4 - weight;
  }
  if ((10 - sum % 10) % 10 != value.codeUnitAt(value.length - 1) - 48) {
    return null;
  }
  return value.padLeft(14, '0');
}

enum PantryExpiry { undated, fresh, soon, past }

enum PantryLabelOrigin { package, manufacturer }

typedef PantrySourcedLabel = ({String text, PantryLabelOrigin origin});

class PantryItem {
  const PantryItem({this.id, required this.name, required this.quantity,
    this.unit = '', this.location = '', this.expiry, this.barcode, this.packageSize = '', this.brand = '',
    this.manufacturerUrl = '', this.manufacturerLabel = const {}, this.printedLabel = const {},
    this.catalogTitle = '', this.category = '', this.webReviewPending = false, this.foodType = ''});

  final int? id;
  final String name, unit, location, packageSize, brand, manufacturerUrl;
  final double quantity;
  final String? expiry, barcode;
  final Map<PantryLabelField, String> printedLabel, manufacturerLabel;
  final String catalogTitle, category;
  final bool webReviewPending;
  /// What the household says this product is for recipes ("black pepper").
  /// Empty means the app works it out; see PantryFoodTypes.
  final String foodType;

  /// Keep both saved sources intact. A package scan can cover only one panel,
  /// so resolve Nutrition Facts and ingredients separately.
  PantrySourcedLabel? displayedLabel(PantryLabelField field) {
    final printed = printedLabel[field]?.trim() ?? '';
    if (printed.isNotEmpty) {
      return (text: printed, origin: PantryLabelOrigin.package);
    }
    if (field == PantryLabelField.nutrition || field == PantryLabelField.ingredients) {
      final website = manufacturerLabel[field]?.trim() ?? '';
      if (website.isNotEmpty) {
        return (text: website, origin: PantryLabelOrigin.manufacturer);
      }
    }
    return null;
  }

  static String dateKey(DateTime d) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
  }

  static bool validDateKey(String value) {
    final parsed = DateTime.tryParse(value);
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) &&
        parsed != null && dateKey(parsed) == value;
  }

  PantryExpiry expiryOn(DateTime now) {
    final value = expiry;
    if (value == null) return PantryExpiry.undated;
    final due = DateTime.parse('${value}T00:00:00Z');
    final today = DateTime.utc(now.year, now.month, now.day);
    final days = due.difference(today).inDays;
    if (days < 0) return PantryExpiry.past;
    return days <= 7 ? PantryExpiry.soon : PantryExpiry.fresh;
  }

  String get displayQuantity {
    final amount = quantity == quantity.truncateToDouble()
        ? quantity.toStringAsFixed(0)
        : quantity.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
    return unit.isEmpty ? amount : '$amount $unit';
  }

  bool matches(String query) {
    final text = '$name $brand $location $category $unit ${barcode ?? ''}'.toLowerCase();
    return query.trim().toLowerCase().split(RegExp(r'\s+')).every(text.contains);
  }
}

class PantryDatabase {
  PantryDatabase(this.database) {
    database.execute('''
      CREATE TABLE IF NOT EXISTS pantry_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL CHECK(length(trim(name)) > 0),
        quantity REAL NOT NULL CHECK(quantity >= 0),
        unit TEXT NOT NULL,
        location TEXT NOT NULL,
        expiry TEXT,
        barcode TEXT,
        barcode_key TEXT,
        package_size TEXT NOT NULL DEFAULT '',
        brand TEXT NOT NULL DEFAULT '',
        manufacturer_url TEXT NOT NULL DEFAULT '',
        manufacturer_label TEXT NOT NULL DEFAULT '{}',
        printed_label TEXT NOT NULL DEFAULT '{}',
        catalog_title TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        web_review_pending INTEGER NOT NULL DEFAULT 0
      )
    ''');
    database.execute('BEGIN IMMEDIATE');
    try {
      final columns = database.select('PRAGMA table_info(pantry_items)')
          .map((row) => row['name']).toSet();
      if (!columns.contains('barcode')) {
        database.execute('ALTER TABLE pantry_items ADD COLUMN barcode TEXT');
      }
      if (!columns.contains('barcode_key')) {
        database.execute('ALTER TABLE pantry_items ADD COLUMN barcode_key TEXT');
      }
      if (!columns.contains('package_size')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN package_size TEXT NOT NULL DEFAULT ''");
      }
      if (!columns.contains('brand')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN brand TEXT NOT NULL DEFAULT ''");
      }
      if (!columns.contains('manufacturer_url')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN manufacturer_url TEXT NOT NULL DEFAULT ''");
      }
      if (!columns.contains('manufacturer_label')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN manufacturer_label TEXT NOT NULL DEFAULT '{}'");
      }
      if (!columns.contains('printed_label')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN printed_label TEXT NOT NULL DEFAULT '{}'");
      }
      if (!columns.contains('catalog_title')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN catalog_title TEXT NOT NULL DEFAULT ''");
      }
      if (!columns.contains('category')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN category TEXT NOT NULL DEFAULT ''");
      }
      if (!columns.contains('food_type')) {
        database.execute("ALTER TABLE pantry_items ADD COLUMN food_type TEXT NOT NULL DEFAULT ''");
      }
      if (!columns.contains('web_review_pending')) {
        database.execute('ALTER TABLE pantry_items ADD COLUMN web_review_pending INTEGER NOT NULL DEFAULT 0');
        database.execute("""
          UPDATE pantry_items SET web_review_pending=1
          WHERE catalog_title<>'' OR manufacturer_label<>'{}'
        """);
      }
      database.execute("""
        CREATE TABLE IF NOT EXISTS pantry_categories (
          name TEXT PRIMARY KEY COLLATE NOCASE NOT NULL CHECK(length(trim(name)) BETWEEN 1 AND 60)
        )
      """);
      database.execute("""
        INSERT OR IGNORE INTO pantry_categories(name)
        SELECT trim(category) FROM pantry_items WHERE trim(category)<>'' ORDER BY id
      """);
      for (final (trigger, event) in [
        ('remember_inserted_pantry_category', 'INSERT'),
        ('remember_updated_pantry_category', 'UPDATE OF category'),
      ]) {
        database.execute("""
          CREATE TRIGGER IF NOT EXISTS $trigger AFTER $event ON pantry_items
          WHEN trim(NEW.category)<>''
          BEGIN
            INSERT OR IGNORE INTO pantry_categories(name) VALUES (trim(NEW.category));
          END
        """);
      }
      database.execute('CREATE INDEX IF NOT EXISTS pantry_barcode_lookup ON pantry_items(barcode_key)');
      database.execute('COMMIT');
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
  }

  final Database database;

  /// Saves what the household says an item is for recipes. Empty clears
  /// it, so the app works it out again. Only this column changes, and
  /// put() never writes it, so editing the item keeps the correction.
  void setFoodType(int id, String foodType) {
    final value = foodType.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (value.length > 60 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      throw const FormatException('Invalid food type.');
    }
    database.execute('UPDATE pantry_items SET food_type=? WHERE id=?', [value, id]);
  }

  /// Lowers one item's count by [by], never below zero. Only the quantity
  /// changes. Returns false if the item is gone or already at zero.
  bool useSome(int id, {double by = 1}) {
    if (!by.isFinite || by <= 0) throw ArgumentError.value(by, 'by');
    database.execute(
        'UPDATE pantry_items SET quantity = ROUND(MAX(quantity - ?, 0), 3) WHERE id = ? AND quantity > 0', [by, id]);
    return database.updatedRows > 0;
  }

  void put(PantryItem item) {
    final name = item.name.trim();
    final unit = item.unit.trim();
    final location = item.location.trim();
    final expiry = item.expiry;
    final packageSize = item.packageSize.trim();
    final brand = item.brand.trim();
    final category = item.category.trim();
    final catalogTitle = item.catalogTitle.trim();
    if (name.isEmpty || name.length > 120 || unit.length > 40 ||
        location.length > 80 || category.length > 60 || catalogTitle.length > 200 || packageSize.length > 80 || brand.length > 80 || !item.quantity.isFinite || item.quantity < 0 ||
        item.quantity > 1000000000 || (expiry != null && !PantryItem.validDateKey(expiry))) {
      throw const FormatException('Invalid pantry item.');
    }
    final barcode = item.barcode?.trim();
    final key = barcode == null || barcode.isEmpty ? null : pantryBarcodeKey(barcode);
    if (barcode != null && barcode.isNotEmpty && key == null) {
      throw const FormatException('Invalid product barcode.');
    }
    final manufacturer = item.manufacturerUrl.trim();
    final page = PantryManufacturerSource.productPage(manufacturer);
    if (manufacturer.isNotEmpty && page == null) {
      throw const FormatException('Invalid manufacturer product link.');
    }
    final web = page == null ? const <PantryLabelField, String>{} : item.manufacturerLabel;
    final values = [name, item.quantity, unit, location, expiry,
      if (key != null) barcode else null, key, packageSize, brand, page?.toString() ?? '',
      PantryPrintedLabel.encode(web), PantryPrintedLabel.encode(item.printedLabel),
      category, catalogTitle,
      item.webReviewPending && (catalogTitle.isNotEmpty || web.isNotEmpty) ? 1 : 0];
    if (item.id == null) {
      database.execute('INSERT INTO pantry_items (name,quantity,unit,location,expiry,barcode,barcode_key,package_size,brand,manufacturer_url,manufacturer_label,printed_label,category,catalog_title,web_review_pending) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)', values);
    } else {
      database.execute('''
        UPDATE pantry_items
          SET name=?,quantity=?,unit=?,location=?,expiry=?,barcode=?,barcode_key=?,
          package_size=?,brand=?,manufacturer_url=?,manufacturer_label=?,printed_label=?,
          category=?,
          catalog_title=CASE WHEN ?<>'' THEN ? WHEN barcode_key IS ? THEN catalog_title ELSE '' END,
          web_review_pending=CASE WHEN ?=1 THEN 1
            WHEN ?='' AND barcode_key IS ? AND manufacturer_label=? THEN web_review_pending ELSE 0 END
          WHERE id=?
      ''', [...values.take(13), catalogTitle, catalogTitle, key, values.last,
        catalogTitle, key, PantryPrintedLabel.encode(web), item.id]);
    }
  }

  void saveManufacturerLabel(int id, String link, Map<PantryLabelField, String> fields) {
    if (PantryPrintedLabel.encode(fields) == '{}') {
      throw const FormatException('Incomplete manufacturer label.');
    }
    database.execute('UPDATE pantry_items SET manufacturer_label=?,web_review_pending=1 WHERE id=? AND manufacturer_url=?',
        [PantryPrintedLabel.encode(fields), id, link]);
    if (database.select('SELECT changes() AS count').single['count'] != 1) {
      throw StateError('The product link changed before the website label was saved.');
    }
  }

  /// Write only explicitly accepted sources, without touching the package scan.
  void saveReviewedBarcodeDetails(
    int id, {
    required String barcode,
    required String existingLink,
    String? catalogTitle,
    ({String link, Map<PantryLabelField, String> fields})? manufacturer,
  }) {
    final key = pantryBarcodeKey(barcode);
    if (key == null || (catalogTitle == null && manufacturer == null)) {
      throw const FormatException('No reviewed barcode details.');
    }
    if (catalogTitle != null && (catalogTitle.trim().isEmpty || catalogTitle.length > 200)) {
      throw const FormatException('Invalid catalog title.');
    }
    if (manufacturer != null &&
        (PantryManufacturerSource.productPage(manufacturer.link) == null ||
          manufacturer.fields[PantryLabelField.nutrition]?.trim().isNotEmpty != true ||
          manufacturer.fields[PantryLabelField.ingredients]?.trim().isNotEmpty != true)) {
      throw const FormatException('Incomplete manufacturer label.');
    }
    database.execute('''
      UPDATE pantry_items SET
        catalog_title=COALESCE(?,catalog_title),
        manufacturer_url=COALESCE(?,manufacturer_url),
        manufacturer_label=COALESCE(?,manufacturer_label),web_review_pending=1
      WHERE id=? AND barcode_key=? AND manufacturer_url=?
    ''', [
      catalogTitle, manufacturer?.link,
      manufacturer == null ? null : PantryPrintedLabel.encode(manufacturer.fields),
      id, key, existingLink,
    ]);
    if (database.select('SELECT changes() AS count').single['count'] != 1) {
      throw StateError('The saved barcode or manufacturer link changed.');
    }
  }

  void confirmWebReview(PantryItem snapshot) {
    database.execute("""
      UPDATE pantry_items SET web_review_pending=0
      WHERE id=? AND web_review_pending=1 AND name=? AND brand=? AND package_size=?
        AND barcode IS ? AND manufacturer_url=? AND manufacturer_label=?
        AND printed_label=? AND catalog_title=?
    """, [snapshot.id, snapshot.name, snapshot.brand, snapshot.packageSize,
      snapshot.barcode, snapshot.manufacturerUrl, PantryPrintedLabel.encode(snapshot.manufacturerLabel),
      PantryPrintedLabel.encode(snapshot.printedLabel), snapshot.catalogTitle]);
    if (database.select('SELECT changes() AS count').single['count'] != 1) {
      throw StateError('The pantry item changed before the comparison was confirmed.');
    }
  }

  /// A local recipe/pantry copy should not load saved label evidence.
  ResultSet productCopyFields() => database.select(
    'SELECT id,name,brand,package_size,unit,barcode FROM pantry_items '
    'ORDER BY name COLLATE NOCASE,id',
  );

  ResultSet zeroStockIdentityRows() => database.select(
    'SELECT id,name,brand,package_size FROM pantry_items WHERE quantity=0 '
    'ORDER BY name COLLATE NOCASE,id',
  );

  int pendingWebCount() => database.select(
      'SELECT count(*) AS count FROM pantry_items WHERE web_review_pending=1').single['count'] as int;

  List<String> categories() => database.select(
    'SELECT name FROM pantry_categories ORDER BY name COLLATE NOCASE',
  ).map((row) => row['name'] as String).toList();

  List<PantryItem> load() => _items();

  List<PantryItem> findBarcode(String barcode) {
    final key = pantryBarcodeKey(barcode);
    return key == null ? [] : _items(key);
  }

  List<PantryItem> _items([String? key]) => database.select(
    'SELECT id,name,quantity,unit,location,expiry,barcode,package_size,brand,manufacturer_url,manufacturer_label,printed_label,catalog_title,category,web_review_pending,food_type FROM pantry_items'
    '${key == null ? '' : ' WHERE barcode_key=?'} ORDER BY name COLLATE NOCASE,id',
    key == null ? [] : [key],
  ).map((row) => PantryItem(
    id: row['id'] as int,
    name: row['name'] as String,
    quantity: (row['quantity'] as num).toDouble(),
    unit: row['unit'] as String,
    location: row['location'] as String,
    expiry: row['expiry'] as String?,
    barcode: row['barcode'] as String?,
    packageSize: row['package_size'] as String,
    brand: row['brand'] as String,
    manufacturerUrl: row['manufacturer_url'] as String,
    manufacturerLabel: PantryPrintedLabel.decode(row['manufacturer_label'] as String),
    printedLabel: PantryPrintedLabel.decode(row['printed_label'] as String),
    catalogTitle: row['catalog_title'] as String,
    category: row['category'] as String,
    webReviewPending: row['web_review_pending'] == 1,
    foodType: row['food_type'] as String,
  )).toList();

  void organize(Set<int> ids, {String? location, String? category}) {
    location = location?.trim();
    category = category?.trim();
    if ((location?.length ?? 0) > 80 || (category?.length ?? 0) > 60 ||
        (location == null && category == null)) {
      throw const FormatException('Invalid pantry location or category.');
    }
    if (ids.isEmpty) return;
    database.execute('BEGIN IMMEDIATE');
    try {
      for (final id in ids) {
        database.execute(
          'UPDATE pantry_items SET location=coalesce(?,location), '
          'category=coalesce(?,category) WHERE id=?',
          [location, category, id],
        );
        if (database.select('SELECT changes() AS count').single['count'] != 1) {
          throw StateError('A selected pantry item is no longer available.');
        }
      }
      database.execute('COMMIT');
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
  }

  void remove(int id) => database.execute('DELETE FROM pantry_items WHERE id=?', [id]);

  void close() => database.dispose();
}

class PantryStore {
  static PantryDatabase? testDatabase;
  static final _opening = <int, Future<PantryDatabase>>{};

  static Future<PantryDatabase> open({int householdId = 0}) async {
    final override = testDatabase;
    if (householdId == 0 && override != null) return override;
    if (HouseholdStorage.usingTestDirectory) return _openFile(householdId);
    final pending = _opening.putIfAbsent(
      householdId,
      () => _openFile(householdId),
    );
    try {
      return await pending;
    } catch (_) {
      if (identical(_opening[householdId], pending)) {
        _opening.remove(householdId);
      }
      rethrow;
    }
  }

  static Future<PantryDatabase> _openFile(int householdId) async {
    final directory = await HouseholdStorage.directory(householdId);
    final database = sqlite3.open('${directory.path}${Platform.pathSeparator}pantry.sqlite');
    try {
      return PantryDatabase(database);
    } catch (_) {
      database.dispose();
      rethrow;
    }
  }
}