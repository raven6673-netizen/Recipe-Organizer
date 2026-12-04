import 'dart:convert';
import 'dart:io';

import 'pantry_database.dart';
import 'pantry_manufacturer_import.dart';
import 'pantry_manufacturer_source.dart';

class PantryUpcDetails {
  const PantryUpcDetails({
    required this.title, required this.brand,
    required this.description, required this.ingredients,
  });

  final String title, brand, description, ingredients;
}

class PantryUpcCatalog {
  static Future<PantryUpcDetails?> Function(String)? testLookup;
  static final _heading = RegExp(
    r'(?:^|\r?\n)\s*ingredients\s*:\s*', caseSensitive: false,
  );
  static final _end = RegExp(
    r'\r?\n\s*(?:nutrition facts|directions|description|warning)\b',
    caseSensitive: false,
  );
  static const _limit = 256 * 1024;
  static const _timeout = Duration(seconds: 8);

  static Future<PantryUpcDetails?> lookup(String barcode) async {
    if (pantryBarcodeKey(barcode) == null) return null;
    final stub = testLookup;
    if (stub != null) return stub(barcode);
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      return await _get(client, barcode).timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  }

  static Future<PantryUpcDetails?> _get(HttpClient client, String barcode) async {
    final uri = Uri.https('api.upcitemdb.com', '/prod/trial/lookup', {'upc': barcode});
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok || response.contentLength > _limit ||
        response.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('Barcode catalog unavailable.');
    }
    final bytes = <int>[];
    await for (final part in response) {
      if (bytes.length + part.length > _limit) {
        throw const FormatException('Barcode catalog response is too large.');
      }
      bytes.addAll(part);
    }
    return parse(jsonDecode(utf8.decode(bytes)), barcode);
  }

  static PantryUpcDetails? parse(Object? data, String barcode) {
    final key = pantryBarcodeKey(barcode);
    if (key == null || data is! Map || data['code'] != 'OK' || data['items'] is! List) {
      throw const FormatException('Invalid barcode catalog response.');
    }
    final items = data['items'] as List;
    if (items.isEmpty) return null;
    final matches = items.whereType<Map>().where((item) {
      final codes = [item['upc'], item['ean'], item['gtin']]
          .whereType<String>().where((code) => code.trim().isNotEmpty).toList();
      return codes.isNotEmpty &&
          codes.every((code) => pantryBarcodeKey(code.trim()) == key);
    }).toList();
    if (matches.length != 1) {
      throw const FormatException('Barcode catalog did not return a single matching product.');
    }
    final row = matches.single;
    final title = _clean(row['title'], 200);
    final brand = _clean(row['brand'], 80);
    final raw = row['description'] is String ? row['description'] as String : '';
    var ingredients = _clean(row['ingredients'], 4000);
    final heading = _heading.firstMatch(raw);
    final description = _clean(heading == null ? raw : raw.substring(0, heading.start), 4000);
    if (ingredients.isEmpty && heading != null) {
      final body = raw.substring(heading.end);
      final end = _end.firstMatch(body);
      ingredients = _clean(end == null ? body : body.substring(0, end.start), 4000);
    }
    final shown = description.isEmpty ? title : description;
    if (shown.isEmpty && ingredients.isEmpty) return null;
    return PantryUpcDetails(
      title: title, brand: brand, description: shown, ingredients: ingredients,
    );
  }

  static String _clean(Object? value, int limit) {
    if (value is! String || value.length > 8000) return '';
    final cleaned = value
        .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.length <= limit ? cleaned : '';
  }
}

typedef PantryOfficialMatch = ({Uri page, PantryManufacturerDraft label});
typedef PantryBarcodeResearchResult = ({
  PantryUpcDetails? catalog,
  bool catalogUnavailable,
  PantryOfficialMatch? official,
  PantryProductIdentity searchProduct,
});

class PantryBarcodeResearch {
  static Future<PantryBarcodeResearchResult> lookup(PantryItem item) async {
    final barcode = item.barcode?.trim() ?? '';
    final key = pantryBarcodeKey(barcode);
    if (key == null) throw const FormatException('A valid barcode is required.');
    PantryUpcDetails? catalog;
    var catalogUnavailable = false;
    try {
      catalog = await PantryUpcCatalog.lookup(barcode);
    } on Object {
      catalogUnavailable = true;
    }
    final product = PantryManufacturerSource.identity(
      name: catalog?.title.isNotEmpty == true ? catalog!.title : item.name,
      brand: item.brand.isNotEmpty ? item.brand : catalog?.brand ?? '',
      packageSize: item.packageSize,
    );
    final known = PantryManufacturerImport.knownKikkomanPageForBarcode(barcode);
    final saved = PantryManufacturerImport.supportedPage(item.manufacturerUrl);
    final hint = PantryManufacturerSource.parentHint(product);
    final candidates = <Uri>{
      if (known != null) known,
      if (key == '00051000292421')
        Uri.parse('https://www.campbells.com/products/kids-soup/pokemon-shaped-pasta-with-chicken-in-chicken-broth/'),
      if (saved != null) saved,
      // A first-version US SmartLabel page is a candidate, not proof.
      // The returned product barcode must match, and the user must review.
      if (hint?.labelSite == 'smartlabel.pepsico.info' && key.startsWith('00'))
        Uri.https('smartlabel.pepsico.info', '/${key.substring(2)}-0001-en-US/index.html'),
    };
    PantryOfficialMatch? match;
    for (final page in candidates.take(2)) {
      try {
        final label = await PantryManufacturerImport.load(page.toString());
        if (pantryBarcodeKey(label.barcode) == key) {
          match = (page: page, label: label);
          break;
        }
      } on Object {
        // A missing/changed page isn't a reason to substitute a retail label.
      }
    }
    return (
      catalog: catalog, catalogUnavailable: catalogUnavailable,
      official: match, searchProduct: product,
    );
  }
}
