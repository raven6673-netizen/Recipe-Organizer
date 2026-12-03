import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'pantry_database.dart';
import 'pantry_manufacturer_source.dart';
import 'pantry_printed_label.dart';

class PantryManufacturerDraft {
  const PantryManufacturerDraft({
    required this.title,
    required this.size,
    required this.barcode,
    required this.fields,
  });

  final String title, size, barcode;
  final Map<PantryLabelField, String> fields;
}

class PantryManufacturerImport {
  static Future<String> Function(Uri)? testFetch;
  static const _limit = 2 * 1024 * 1024;
  static final _path = RegExp(r'^/products/[a-z0-9-]+/[a-z0-9-]+/?$');
  static const _smartHost = 'smartlabel.pepsico.info';
  static const _smartDataHost = 'smartlabel.myproduct.info';
  static final _smartPath = RegExp(r'^/(\d{12})-(\d{4})-en-US/(?:index\.html)?$');
  static final _amount = RegExp(r'^<?\s*\d+(?:\.\d+)?$');
  static final _whitespace = RegExp(r'\s+');
  static final _ingredientHeading = RegExp(r'^ingredients\s*:?\s*', caseSensitive: false);
  static final _warnings = RegExp(
    r'(?:^|(?<=[.;]))\s*(?:contains|may\s+contain)\s*:',
    caseSensitive: false,
  );

  static Uri? supportedPage(String raw) {
    final uri = PantryManufacturerSource.productPage(raw);
    if (uri == null || uri.hasQuery) return null;
    if (uri.host == _smartHost) {
      final match = _smartPath.firstMatch(uri.path);
      if (match == null || pantryBarcodeKey(match[1]!) == null) return null;
      return Uri.https(_smartHost, '/${match[1]}-${match[2]}-en-US/index.html');
    }
    if (!const {'campbells.com', 'www.campbells.com'}.contains(uri.host)) {
      return null;
    }
    final path = uri.path.replaceFirst(RegExp(r'/\.$'), '/');
    if (!_path.hasMatch(path)) return null;
    return Uri.https('www.campbells.com', path.endsWith('/') ? path : '$path/');
  }

  static Future<PantryManufacturerDraft> load(String link) async {
    final uri = supportedPage(link);
    if (uri == null) throw const FormatException('This manufacturer is not supported for direct import yet.');
    final fixture = testFetch;
    final body = fixture != null ? await fixture(uri) : await _download(uri);
    if (uri.host != _smartHost) return parse(uri, body);
    final expected = uri.replace(host: _smartDataHost,
      path: uri.path.replaceFirst('index.html', 'product.json'));
    final advertised = html.parse(body)
        .querySelectorAll('link[rel="alternate"][type="application/json"]')
        .where((link) => link.attributes['href'] == expected.toString());
    if (advertised.length != 1) {
      throw const FormatException('No exact product data link on this SmartLabel page.');
    }
    final data = fixture != null ? await fixture(expected)
        : await _download(expected, mimeType: 'application/json');
    return parseSmartLabel(uri, data);
  }

  static Future<String> _download(Uri uri, {String mimeType = 'text/html'}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      return await _read(client, uri, mimeType).timeout(const Duration(seconds: 18));
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _read(HttpClient client, Uri uri, String mimeType) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, mimeType);
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok ||
        response.headers.contentType?.mimeType != mimeType ||
        response.contentLength > _limit) {
      throw const FormatException('The manufacturer page could not be read directly.');
    }
    final bytes = <int>[];
    await for (final part in response) {
      if (bytes.length + part.length > _limit) {
        throw const FormatException('The manufacturer page is too large.');
      }
      bytes.addAll(part);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static PantryManufacturerDraft parse(Uri page, String markup) {
    final doc = html.parse(markup);
    final canonical = doc.querySelector('link[rel="canonical"]')?.attributes['href'];
    if (canonical == null || supportedPage(canonical) != page) {
      throw const FormatException('The website did not return the selected product page.');
    }
    final title = _text(doc.querySelector('h1.pdp-hero-heading')?.text ?? '');
    final variants = doc.querySelectorAll('.varient-card');
    final sections = doc.querySelectorAll('.pdp-nutrition-ingredients-inner');
    if (title.isEmpty || variants.length > 1 || sections.length != 1) {
      throw const FormatException('Could not isolate one product and package size on this page.');
    }
    final section = sections.single;
    final tables = section.querySelectorAll('table.nfp-nutrition-facts-table');
    final ingredientBlocks = section.querySelectorAll('.nutrition-table-ingredients');
    if (tables.length != 1 || ingredientBlocks.length != 1) {
      throw const FormatException('A single Nutrition Facts table and ingredient list were not found.');
    }

    final lines = <String>[];
    for (final row in tables.single.querySelectorAll('thead tr, tbody tr')) {
      final values = row.children.where((child) =>
          child.localName == 'td' || child.localName == 'th')
          .map((cell) => _text(cell.text)).where((value) => value.isNotEmpty);
      if (values.isNotEmpty) lines.add(values.join(' '));
    }
    final nutrition = lines.join('\n');
    final hasServing = lines.any((line) => line.toLowerCase().startsWith('serving size '));
    final hasCalories = lines.any((line) => RegExp(r'^calories\s+\d+$', caseSensitive: false).hasMatch(line));
    if (!hasServing || !hasCalories || lines.length < 5) {
      throw const FormatException('The Nutrition Facts table is incomplete.');
    }
    final body = _text(_visibleText(ingredientBlocks.single));
    final ingredientMatch = _ingredientHeading.firstMatch(body);
    if (ingredientMatch == null) throw const FormatException('Could not isolate the ingredient list.');
    final content = body.substring(ingredientMatch.end).trim();
    final warningMatch = _warnings.firstMatch(content);
    final ingredients = warningMatch == null ? content : content.substring(0, warningMatch.start).trim();
    final warnings = warningMatch == null ? '' : content.substring(warningMatch.start).trim();
    if (ingredients.isEmpty ||
        [nutrition, ingredients, warnings].any((v) => v.length > PantryPrintedLabel.maxLength)) {
      throw const FormatException('The label text is missing or too long.');
    }

    final rawBarcode = variants.isEmpty ? '' : variants.single.attributes['data-mikmak-upc'] ?? '';
    final barcode = rawBarcode.length == 11 ? '0$rawBarcode' : rawBarcode;
    return PantryManufacturerDraft(
      title: title,
      size: variants.isEmpty ? '' : _text(variants.single.text),
      barcode: pantryBarcodeKey(barcode) == null ? '' : barcode,
      fields: {
        PantryLabelField.nutrition: nutrition,
        PantryLabelField.ingredients: ingredients,
        if (warnings.isNotEmpty) PantryLabelField.claims: warnings,
      },
    );
  }

  static PantryManufacturerDraft parseSmartLabel(Uri page, String json) {
    final identity = page.host == _smartHost ? _smartPath.firstMatch(page.path) : null;
    final data = jsonDecode(json);
    if (identity == null || data is! Map || data['status'] != 'Published' ||
        data['locale'] != 'en-US' || data['product_upc'] != identity[1] ||
        data['product_variant'] != identity[2]) {
      throw const FormatException('SmartLabel did not return the selected product version.');
    }
    final barcode = identity[1]!;
    final gtin = _labelString(data['gtin']);
    if (pantryBarcodeKey(barcode) == null || pantryBarcodeKey(gtin) != pantryBarcodeKey(barcode)) {
      throw const FormatException('SmartLabel product codes did not match.');
    }
    final title = _labelString(data['product_name']);
    final size = _labelString(data['descriptive_size']);
    final nutritionPanels = data['nutrition_information'];
    if (title.isEmpty || size.isEmpty || nutritionPanels is! List ||
        nutritionPanels.length != 1 || nutritionPanels.single is! Map) {
      throw const FormatException('Could not isolate one product and Nutrition Facts panel.');
    }
    final panel = nutritionPanels.single as Map;
    final serving = _labelString(panel['nutrient_serving_size']);
    final count = _labelString(panel['nutrient_serving_size_per']);
    final rows = panel['nutrition_details'];
    if (serving.isEmpty || rows is! List || rows.length < 4 || rows.length > 70) {
      throw const FormatException('The Nutrition Facts panel is incomplete.');
    }
    final nutrition = <String>[
      'Nutrition Facts',
      if (count.isNotEmpty) '$count servings per container',
      'Serving size $serving',
    ];
    var hasCalories = false;
    for (final row in rows) {
      if (row is! Map) throw const FormatException('Invalid nutrient row.');
      final name = _labelString(row['nutrient_name']);
      final amount = _labelString(row['nutrient_qty']);
      final unit = _labelString(row['nutrient_qty_uom_code']);
      var dv = _labelString(row['daily_value_percentage']);
      if (dv.endsWith('%')) dv = dv.substring(0, dv.length - 1).trim();
      if (name.isEmpty || !_amount.hasMatch(amount) ||
          !const {'', 'g', 'mg', 'mcg', 'µg', 'kcal', 'IU'}.contains(unit) ||
          (dv.isNotEmpty && !_amount.hasMatch(dv))) {
        throw const FormatException('Could not isolate a printed nutrient amount.');
      }
      if (name.toLowerCase() == 'calories') hasCalories = true;
      nutrition.add('$name $amount$unit${dv.isEmpty ? '' : ' $dv%'}');
    }
    if (!hasCalories) throw const FormatException('Calories were not found.');
    final ingredients = _smartIngredients(data['ingredients']);
    final warnings = <String>[];
    final allergenRows = data['allergen_information'];
    if (allergenRows is List) {
      for (final row in allergenRows) {
        if (row is! Map) continue;
        final allergen = _labelString(row['allergen_containment_code']);
        final status = _labelString(row['allergen_type_code']).toLowerCase();
        if (allergen.isEmpty) continue;
        if (status == 'contains') warnings.add('Contains: $allergen.');
        if (status == 'may contain') warnings.add('May contain: $allergen.');
      }
    }
    final fields = {
      PantryLabelField.nutrition: nutrition.join('\n'),
      PantryLabelField.ingredients: ingredients,
      if (warnings.isNotEmpty) PantryLabelField.claims: warnings.join('\n'),
    };
    if (fields.values.any((value) => value.length > PantryPrintedLabel.maxLength)) {
      throw const FormatException('The SmartLabel text is too long.');
    }
    return PantryManufacturerDraft(
      title: title, size: size, barcode: barcode, fields: fields,
    );
  }

  static String _smartIngredients(Object? value) {
    if (value is! List || value.isEmpty || value.length > 180) {
      throw const FormatException('No ingredient list was found.');
    }
    final roots = <_SmartIngredient>[];
    final parents = <_SmartIngredient>[];
    for (final entry in value) {
      if (entry is! Map) throw const FormatException('Invalid ingredient row.');
      final name = _labelString(entry['name']);
      final indent = entry['indent'];
      if (name.isEmpty || indent is! int ||
          indent < 0 || indent > 5 || indent > parents.length) {
        throw const FormatException('The ingredient hierarchy could not be read.');
      }
      parents.length = indent;
      final node = _SmartIngredient(name);
      (indent == 0 ? roots : parents.last.children).add(node);
      parents.add(node);
    }
    return roots.map((root) => root.render()).join(', ');
  }

  static String _labelString(Object? value) => value is String ? _text(value) : '';

  static String _visibleText(Node node) {
    if (node is Text) return node.text;
    if (node is Element) {
      if (node.localName == 'br') return ' ';
      if (node.localName == 'script' || node.localName == 'style') return '';
    }
    return node.nodes.map(_visibleText).join();
  }

  static String _text(String text) => text.replaceAll('\u00a0', ' ').replaceAll(_whitespace, ' ').trim();
}

class _SmartIngredient {
  _SmartIngredient(this.name);
  final String name;
  final children = <_SmartIngredient>[];

  String render() {
    if (children.isEmpty) return name;
    final list = children.map((node) => node.render()).join(', ');
    return name.endsWith(':') ? '$name $list' : '$name ($list)';
  }
}
