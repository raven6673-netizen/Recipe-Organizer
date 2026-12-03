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
  static final _whitespace = RegExp(r'\s+');
  static final _ingredientHeading = RegExp(r'^ingredients\s*:?\s*', caseSensitive: false);
  static final _warnings = RegExp(
    r'(?:^|(?<=[.;]))\s*(?:contains|may\s+contain)\s*:',
    caseSensitive: false,
  );

  static Uri? supportedPage(String raw) {
    final uri = PantryManufacturerSource.productPage(raw);
    if (uri == null || uri.hasQuery ||
        !const {'campbells.com', 'www.campbells.com'}.contains(uri.host)) {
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
    return parse(uri, body);
  }

  static Future<String> _download(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      return await _read(client, uri).timeout(const Duration(seconds: 18));
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _read(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'text/html');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok ||
        response.headers.contentType?.mimeType != 'text/html' ||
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
