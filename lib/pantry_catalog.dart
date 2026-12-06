import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dietary_watch.dart';
import 'pantry_database.dart';
import 'pantry_printed_label.dart';

class PantryProductSuggestion {
  const PantryProductSuggestion({this.name = '', this.packageSize = '', this.brand = '',
    this.fields = const {}});

  final String name;
  final String packageSize;
  final String brand;
  final Map<PantryLabelField, String> fields;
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
      {'fields': 'code,product_name,quantity,brands,ingredients_text_en,ingredients_text,labels_tags,allergens_tags,traces_tags,nutriments,serving_size'},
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
    final size = packageSizeOrEmpty(
      _displayText(product['quantity'], 80),
      serving: _displayText(product['serving_size'], 80),
    );
    final brand = _displayText(product['brands'], 80);
    if (name.isEmpty && size.isEmpty && brand.isEmpty) return null;
    final ingredients = _displayText(product['ingredients_text_en'] ?? product['ingredients_text'],
        PantryPrintedLabel.maxLength);
    final contains = _englishTags(product['allergens_tags']);
    final traces = _englishTags(product['traces_tags']);
    final labels = _englishTags(product['labels_tags']);
    final certifications = DietaryCheck.websiteCertifications(labels.join('\n'));
    final claims = [
      ...certifications.values,
      if (!certifications.containsKey(DietaryWatch.gluten) && labels.contains('gluten free'))
        'Gluten-free.',
      if (contains.isNotEmpty) 'Contains: ${contains.join(', ')}.',
      if (traces.isNotEmpty) 'May contain: ${traces.join(', ')}.',
    ].join('\n');
    final nutrition = _nutrition(product);
    return PantryProductSuggestion(name: name, packageSize: size, brand: brand, fields: {
      if (ingredients.isNotEmpty) PantryLabelField.ingredients: ingredients,
      if (claims.isNotEmpty) PantryLabelField.claims: claims,
      if (nutrition.isNotEmpty) PantryLabelField.nutrition: nutrition,
    });
  }

  static List<String> _englishTags(Object? tags) {
    if (tags is! List) return const [];
    return [
      for (final tag in tags.take(30))
        if (tag is String && RegExp(r'^en:[a-z]+(?:-[a-z]+)*$').hasMatch(tag))
          tag.substring(3).replaceAll('-', ' '),
    ];
  }

  static String _nutrition(Map product) {
    final data = product['nutriments'];
    if (data is! Map) return '';
    final serving = _displayText(product['serving_size'], 80);
    final kcal = data[serving.isEmpty ? 'energy-kcal_100g' : 'energy-kcal_serving'];
    if (kcal is! num || !kcal.isFinite || kcal < 0) return '';
    // Only display amounts whose unit and measurement basis are explicit.
    final suffix = serving.isEmpty ? '_100g' : '_serving';
    final lines = [
      'Serving size: ${serving.isEmpty ? '100 g' : serving}',
      'Calories ${kcal == kcal.roundToDouble() ? kcal.toInt() : kcal}',
    ];
    for (final (key, label, unit) in [
      ('fat', 'Total Fat', 'g'), ('saturated-fat', 'Saturated Fat', 'g'),
      ('carbohydrates', 'Total Carbohydrate', 'g'), ('fiber', 'Dietary Fiber', 'g'),
      ('sugars', 'Total Sugars', 'g'), ('proteins', 'Protein', 'g'),
    ]) {
      final amount = data['$key$suffix'];
      if (amount is num && amount.isFinite && amount >= 0 && data['${key}_unit'] == unit) {
        lines.add('$label $amount $unit');
      }
    }
    return lines.join('\n');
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

/// [size] as a package size, or empty when it cannot be one: a number with
/// no unit ("170"), or the serving size entered in its place ("15 ml" for
/// a bottle whose serving is "1 Tbsp (15 ml)"). A serving that is the whole
/// package ("1 portion (524 g)") leaves the size alone. Online product data is
/// entered by hand and often mixes the two up.
String packageSizeOrEmpty(String size, {String serving = ''}) {
  final amount = RegExp(
    r'(\d+(?:[.,]\d+)?|[.,]\d+)\s*(fl\.?\s*oz|oz|lbs?|kg|mg|g|ml|cl|l|ct|count|pack|pk)\b',
    caseSensitive: false,
  );
  String key(RegExpMatch match) =>
      '${double.tryParse(match[1]!.replaceAll(',', '.'))} ${match[2]!.toLowerCase().replaceAll(RegExp(r'[.\s]'), '')}';
  final sizes = amount.allMatches(size).toList();
  if (sizes.isEmpty) return '';
  // Only a serving in kitchen measures ("1 Tbsp (15 ml)") is a real
  // serving: "1 portion (524 g)" is the whole can entered as a serving.
  final measured = RegExp(
    r'\b(?:tsp|tbsp|teaspoons?|tablespoons?|cups?|slices?|pieces?|pcs?|sticks?|scoops?|crackers?|links?)\b',
    caseSensitive: false,
  ).hasMatch(serving);
  final servings = measured ? {for (final match in amount.allMatches(serving)) key(match)} : const <String>{};
  if (sizes.every((match) => servings.contains(key(match)))) return '';
  return size;
}
