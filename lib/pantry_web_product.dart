import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'dietary_watch.dart';
import 'grocery_store_availability.dart';
import 'pantry_database.dart';
import 'pantry_printed_label.dart';

typedef PantryWebProduct = ({
  String title,
  String size,
  String barcode,
  Map<PantryLabelField, String> fields,
  GroceryAvailability? storeAvailability,
});

PantryWebProduct parsePantryWebProduct(String document,
    {String? expectedBarcode, GroceryLocalStore? store}) {
  final page = html.parse(document);
  final products = <Map<String, dynamic>>[];
  for (final script
      in page.querySelectorAll('script[type="application/ld+json"]').take(30)) {
    if (script.text.length > 512 * 1024) continue;
    try {
      products.addAll(_products(jsonDecode(script.text), 0));
    } on FormatException {
      continue;
    }
  }

  String codeOf(Map<String, dynamic> product) {
    for (final key in ['gtin', 'gtin8', 'gtin12', 'gtin13', 'gtin14']) {
      final code = _clean(product[key]);
      if (pantryBarcodeKey(code) != null) return code;
    }
    return '';
  }

  final singleProductPage = products
          .map((product) => (
                _clean(product['name']).toLowerCase(),
                pantryBarcodeKey(codeOf(product))
              ))
          .toSet()
          .length <=
      1;
  final expected = pantryBarcodeKey(expectedBarcode ?? '');
  final exact = products
      .where((product) =>
          expected != null && pantryBarcodeKey(codeOf(product)) == expected)
      .toList();
  final candidates = exact.isNotEmpty ? exact : products;
  final unique = <(String, String), Map<String, dynamic>>{};
  for (final product in candidates) {
    final key = (_clean(product['name']).toLowerCase(), codeOf(product));
    unique.putIfAbsent(key, () => product);
  }
  if (unique.length > 1) {
    throw const FormatException(
        'This page lists multiple products. Choose an exact product page.');
  }
  final product = unique.isEmpty ? <String, dynamic>{} : unique.values.single;
  final code = codeOf(product);
  if (expected != null &&
      code.isNotEmpty &&
      pantryBarcodeKey(code) != expected) {
    throw const FormatException('The page lists a different barcode.');
  }

  final title =
      _clean(product['name'] ?? page.querySelector('h1')?.text, limit: 120);
  if (title.isEmpty) {
    throw const FormatException('No product name found on the page.');
  }
  final properties = <String, String>{};
  if (product['additionalProperty'] case final List values) {
    for (final value in values.take(60).whereType<Map<String, dynamic>>()) {
      properties[_clean(value['name'], limit: 80).toLowerCase()] =
          _clean(value['value']);
    }
  }
  String find(List<String> keys) {
    for (final key in keys) {
      final raw = product[key];
      final value = raw is List
          ? raw
              .take(30)
              .map((entry) => _clean(entry))
              .where((entry) => entry.isNotEmpty)
              .join(', ')
          : _clean(raw);
      if (value.isNotEmpty) return value;
      final property = properties[key.toLowerCase()];
      if (property?.isNotEmpty == true) return property!;
    }
    return '';
  }

  final ingredients = find(['ingredients', 'ingredient list']);
  final nutrition = find(['nutrition facts', 'nutrition']);
  final contains = find(['contains']);
  final allergens = find(['allergens', 'allergen statement']);
  final traces = find(['may contain', 'allergen advisory']);
  final claimedDiet = [product['suitableForDiet'], product['dietaryClaims']]
      .expand((value) => value is List ? value.take(20) : [value])
      .map((value) =>
          value is Map ? _clean(value['name'] ?? value['@id']) : _clean(value))
      .any((value) => RegExp(
              r'^(?:https?://schema.org/)?(?:gluten[\s-]+free|glutenfreediet)\.?$',
              caseSensitive: false)
          .hasMatch(value));
  final productDetails = singleProductPage
      ? _section(page, {
          'product details',
          'dietary information',
          'dietary claims',
          'features'
        })
      : '';
  final description = _clean(product['description']);
  final certifications = DietaryCheck.websiteCertifications([
    find(['certifications', 'certification', 'hasCertification']),
    for (final key in ['certifications', 'hasCertification', 'dietaryClaims'])
      for (final entry in switch (product[key]) {
        final List entries => entries.take(20),
        final Object entry => [entry],
        null => const [],
      })
        if (entry is Map)
          _clean(entry['name'] ?? entry['certificationStatus'])
        else
          _clean(entry),
    find(['dietary claims', 'claims']),
    description,
    productDetails,
    if (singleProductPage)
      _section(
          page, {'certifications', 'certification', 'dietary certifications'}),
  ].join('\n'));
  final details = '$description $productDetails';
  final titleClaim =
      !RegExp(r'\bnot\b', caseSensitive: false).hasMatch(title) &&
          RegExp(r'\bgluten[\s-]+free\b', caseSensitive: false).hasMatch(title);
  final detailsClaim = !RegExp(
              r'\b(?:not|isn.t)\s+(?:certified\s+)?gluten[\s-]+free\b',
              caseSensitive: false)
          .hasMatch(details) &&
      RegExp(r'(?:^|[.:;]\s*|\bis\s+)gluten[\s-]+free(?:[.!;,]|\s+with\b|$)',
              caseSensitive: false)
          .hasMatch(details.trim());
  final claims = <String>[
    ...certifications.values,
    if (!certifications.containsKey(DietaryWatch.gluten) &&
        (titleClaim || claimedDiet || detailsClaim))
      'Gluten-free.',
    if (find(['dietary claims', 'claims']).isNotEmpty)
      find(['dietary claims', 'claims']),
    if (contains.isNotEmpty) 'Contains: $contains',
    if (allergens.isNotEmpty && allergens != contains) 'Allergens: $allergens',
    if (traces.isNotEmpty) 'May contain: $traces',
  ];
  final ingredientText = ingredients.isNotEmpty
      ? ingredients
      : singleProductPage
          ? _section(page, {'ingredients', 'ingredient list'})
          : '';
  final nutritionText = nutrition.isNotEmpty
      ? nutrition
      : singleProductPage
          ? _section(
              page, {'nutrition facts', 'nutrition information', 'nutrition'})
          : '';
  final advisory = singleProductPage
      ? _section(
          page, {'allergens', 'allergen information', 'allergen statement'})
      : '';
  if (advisory.isNotEmpty) {
    claims.add(RegExp(
                r'\b(?:contains?|may|free|facility|equipment|allergens?)\b',
                caseSensitive: false)
            .hasMatch(advisory)
        ? advisory
        : 'Allergens: $advisory');
  }
  final fields = <PantryLabelField, String>{
    if (ingredientText.isNotEmpty) PantryLabelField.ingredients: ingredientText,
    if (nutritionText.isNotEmpty) PantryLabelField.nutrition: nutritionText,
    if (claims.isNotEmpty) PantryLabelField.claims: claims.join('\n'),
  };
  if (fields.isEmpty && product.isEmpty) {
    throw const FormatException(
        'No published product details found on this page.');
  }
  return (
    title: title,
    size: _clean(find(['size', 'package size', 'net weight']), limit: 80),
    barcode: code,
    fields: PantryPrintedLabel.decode(PantryPrintedLabel.encode(fields)),
    storeAvailability: store?.readOffers(product['offers']),
  );
}

Iterable<Map<String, dynamic>> _products(Object? input, int depth) sync* {
  if (depth > 7) return;
  if (input is List) {
    for (final child in input.take(50)) {
      yield* _products(child, depth + 1);
    }
  } else if (input is Map<String, dynamic>) {
    final type = input['@type'];
    final types = type is List ? type : [type];
    if (types.any((entry) =>
        entry == 'Product' ||
        entry == 'https://schema.org/Product' ||
        entry == 'http://schema.org/Product')) {
      yield input;
    }
    for (final key in ['@graph', 'mainEntity']) {
      yield* _products(input[key], depth + 1);
    }
  }
}

String _section(Document page, Set<String> names) {
  for (final heading in page.querySelectorAll('h2,h3,h4,h5,h6').take(180)) {
    if (!names.contains(_clean(heading.text, limit: 80)
        .toLowerCase()
        .replaceFirst(RegExp(r':$'), ''))) {
      continue;
    }
    final lines = <String>[];
    for (var next = heading.nextElementSibling;
        next != null && lines.length < 8;
        next = next.nextElementSibling) {
      if (!{'p', 'ul', 'ol', 'table'}.contains(next.localName)) break;
      if (next.localName == 'table') {
        for (final row in next.querySelectorAll('tr').take(35)) {
          lines.add(row.children
              .map((cell) => _clean(cell.text))
              .where((text) => text.isNotEmpty)
              .join(' '));
        }
      } else if (next.localName == 'ul' || next.localName == 'ol') {
        lines.addAll(next.children
            .where((item) => item.localName == 'li')
            .take(8)
            .map((item) => _clean(item.text)));
      } else {
        lines.add(_clean(next.text));
      }
      if (lines.length >= 8 || next.localName != 'p') break;
    }
    final value = lines.where((line) => line.isNotEmpty).join('\n');
    if (value.isNotEmpty) return value;
  }
  return '';
}

String _clean(Object? input, {int limit = PantryPrintedLabel.maxLength}) {
  if (input is! String || input.length > limit * 3) return '';
  final fragment = html.parseFragment(input.replaceAll(
      RegExp(r'<br\s*/?>|</(?:p|li|div)\s*>', caseSensitive: false), ' '));
  for (final element in fragment.querySelectorAll('script,style,template')) {
    element.remove();
  }
  final value = (fragment.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return value.length <= limit ? value : '';
}
