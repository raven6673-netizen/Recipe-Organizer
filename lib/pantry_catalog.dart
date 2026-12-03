import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'pantry_database.dart';

class PantryProductSuggestion {
  const PantryProductSuggestion({this.name = '', this.packageSize = '', this.brand = ''});

  final String name;
  final String packageSize;
  final String brand;
}

class PantryCatalogUnavailable implements Exception {
  const PantryCatalogUnavailable();
}

class PantryCatalog {
  static Future<PantryProductSuggestion?> Function(String barcode)? testLookup;

  static const _limit = 32 * 1024;
  static const _deadline = Duration(seconds: 8);

  static Future<PantryProductSuggestion?> lookup(String input) async {
    final barcode = input.trim();
    if (pantryBarcodeKey(barcode) == null) return null;
    final override = testLookup;
    if (override != null) return override(barcode);
    final client = HttpClient()..connectionTimeout = _deadline;
    try {
      return await _get(client, barcode).timeout(_deadline);
    } on IOException {
      throw const PantryCatalogUnavailable();
    } on TimeoutException {
      throw const PantryCatalogUnavailable();
    } on FormatException {
      throw const PantryCatalogUnavailable();
    } finally {
      client.close(force: true);
    }
  }

  static Future<PantryProductSuggestion?> _get(HttpClient client, String barcode) async {
    final uri = Uri.https(
      'world.openfoodfacts.org',
      '/api/v2/product/$barcode.json',
      {'fields': 'code,product_name,quantity,brands'},
    );
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'RecipeOrganizer/0.3 (+https://github.com/raven6673-netizen/Recipe-Organizer)',
    );
    final response = await request.close();
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok || response.contentLength > _limit) {
      throw const PantryCatalogUnavailable();
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _limit) {
        throw const PantryCatalogUnavailable();
      }
      bytes.addAll(chunk);
    }
    return parseResponse(jsonDecode(utf8.decode(bytes)), barcode);
  }

  static PantryProductSuggestion? parseResponse(Object? payload, String barcode) {
    if (payload is! Map) throw const FormatException('Invalid product response');
    if (payload['status'] == 0) return null;
    final product = payload['product'];
    if (payload['status'] != 1 || product is! Map) {
      throw const FormatException('Invalid product response');
    }
    final code = product['code'] ?? payload['code'];
    final expected = pantryBarcodeKey(barcode);
    if (expected == null || code is! String || pantryBarcodeKey(code) != expected) {
      throw const FormatException('Barcode mismatch');
    }
    final name = _displayText(product['product_name'], 120);
    final size = _displayText(product['quantity'], 80);
    final brand = _displayText(product['brands'], 80);
    if (name.isEmpty && size.isEmpty && brand.isEmpty) return null;
    return PantryProductSuggestion(name: name, packageSize: size, brand: brand);
  }

  static String _displayText(Object? value, int limit) {
    if (value is! String) return '';
    final cleaned = value
        .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.length <= limit ? cleaned : '';
  }
}
