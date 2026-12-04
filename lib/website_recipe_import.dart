import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;

import 'recipe_https_connection.dart';

class WebsiteRecipeDraft {
  const WebsiteRecipeDraft(this.title, this.ingredients, this.steps, this.source);
  final String title;
  final List<String> ingredients, steps;
  final Uri? source;

  String get reviewText =>
      '$title${source == null ? '' : '\nSource: $source'}\n\nIngredients\n${ingredients.join('\n')}\n\nInstructions\n${steps.join('\n')}';
}

class WebsiteRecipeImport {
  static const maxBytes = 3 * 1024 * 1024;
  static const _fetchTimeout = Duration(seconds: 20);
  static const _stepTimeout = Duration(seconds: 8);

  static Future<WebsiteRecipeDraft> fetch(String link) async {
    final uri = validateUrl(link);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = _stepTimeout;
    client.connectionFactory = (target, proxyHost, proxyPort) async {
        if (proxyHost != null || proxyPort != null) {
          throw const FormatException('Recipe import requires a direct HTTPS connection.');
        }
        final checked = validateUrl(target.toString());
        final addresses = await InternetAddress.lookup(checked.host).timeout(_stepTimeout);
        if (addresses.isEmpty || addresses.any((address) => !isPublic(address))) {
          throw const FormatException('This website does not resolve to a public address.');
        }
        // The Dart connection factory supplies the transport, including TLS.
        final chosen = addresses.firstWhere(
          (address) => address.type == InternetAddressType.IPv4,
          orElse: () => addresses.first,
        );
        return startRecipeHttpsConnection(chosen, checked.host, checked.port);
      };
    try {
      return await _load(client, uri).timeout(_fetchTimeout);
    } finally {
      client.close(force: true);
    }
  }

  static Uri validateUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    final host = uri?.host.toLowerCase() ?? '';
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty ||
        uri.port != 443 || !host.contains('.') || host.endsWith('.') ||
        InternetAddress.tryParse(host) != null ||
        ['.localhost', '.local', '.internal', '.home.arpa'].any(host.endsWith)) {
      throw const FormatException('Enter a public HTTPS recipe link.');
    }
    return uri.removeFragment();
  }

  static bool isPublic(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length == 16) {
      // Only globally routed unicast; exclude IETF/DOC prefixes and 6to4.
      if ((bytes[0] & 0xe0) != 0x20) return false;
      if (bytes[0] == 0x20 && bytes[1] == 0x02) return false;
      if (bytes[0] == 0x20 && bytes[1] == 0x01 &&
          (bytes[2] < 2 || (bytes[2] == 0x0d && bytes[3] == 0xb8))) {
        return false;
      }
      return !(bytes[0] == 0x3f && bytes[1] == 0xff && bytes[2] < 0x10);
    }
    if (bytes.length != 4) return false;
    final a = bytes[0], b = bytes[1], c = bytes[2];
    return a != 0 && a != 10 && a != 127 && a < 224 &&
        !(a == 100 && b >= 64 && b <= 127) &&
        !(a == 169 && b == 254) &&
        !(a == 172 && b >= 16 && b <= 31) &&
        !(a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) ||
            (b == 88 && c == 99))) &&
        !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) &&
        !(a == 203 && b == 0 && c == 113);
  }

  static Future<WebsiteRecipeDraft> _load(HttpClient client, Uri source) async {
    for (var redirects = 0; redirects <= 4; redirects++) {
      final request = await client.getUrl(source).timeout(_stepTimeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'text/html, application/xhtml+xml');
      final response = await request.close().timeout(_stepTimeout);
      if ([301, 302, 303, 307, 308].contains(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.listen((_) {}).cancel();
        if (location == null || redirects == 4) {
          throw const FormatException('The recipe link redirects too many times or has no destination.');
        }
        source = validateUrl(source.resolve(location).toString());
        continue;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw FormatException('${source.host} returned HTTP ${response.statusCode}. '
            'If it opens in your browser, save it as HTML and choose Open saved HTML.');
      }
      final type = response.headers.contentType;
      if (type != null && !['text/html', 'application/xhtml+xml'].contains(type.mimeType)) {
        throw const FormatException('That link is not a recipe webpage.');
      }
      if (response.contentLength > maxBytes) {
        throw const FormatException('This webpage is too large to import.');
      }
      final body = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_stepTimeout)) {
        if (body.length + chunk.length > maxBytes) {
          throw const FormatException('This webpage is too large to import.');
        }
        body.add(chunk);
      }
      final bytes = body.takeBytes();
      final encoding = type?.charset?.toLowerCase();
      final text = encoding == 'iso-8859-1' || encoding == 'latin1'
          ? latin1.decode(bytes)
          : utf8.decode(bytes);
      return parse(text, source);
    }
    throw const FormatException('Invalid recipe URL.');
  }

  static Future<WebsiteRecipeDraft> openSavedHtml(Stream<List<int>> bytes) async {
    final body = BytesBuilder(copy: false);
    await for (final chunk in bytes) {
      if (body.length + chunk.length > maxBytes) {
        throw const FormatException('Choose a saved HTML page under 3 MB.');
      }
      body.add(chunk);
    }
    final text = utf8.decode(body.takeBytes(), allowMalformed: true);
    return parse(text, null);
  }

  static WebsiteRecipeDraft parse(String document, Uri? source) {
    if (document.length > maxBytes) {
      throw const FormatException('This webpage is too large to import.');
    }
    final page = html.parse(document);
    // Local HTML is parsed as data only. A canonical URL is attribution,
    // never a destination to fetch or a reference to any local file.
    final canonical = page.querySelector('link[rel="canonical"]')?.attributes['href'];
    Uri? safeSource;
    try {
      final value = source ?? (canonical == null ? null : validateUrl(canonical));
      if (value != null) {
        safeSource = Uri.parse(value.toString().split(RegExp(r'[?#]')).first);
      }
    } on FormatException {
      // A missing or invalid canonical URL does not block a local import.
    }
    for (final node in page.querySelectorAll('script[type="application/ld+json"]').take(40)) {
      final script = node.text;
      if (script.length > 1024 * 1024) continue;
      final Object? data;
      try {
        data = jsonDecode(script);
      } on FormatException {
        continue;
      }
      for (final item in _items(data, 0)) {
        if (!_hasType(item['@type'], 'Recipe')) continue;
        final name = _clean(item['name']);
        final ingredients = _ingredients(item['recipeIngredient'] ?? item['ingredients']);
        final instructions = _instructions(item['recipeInstructions'], 0).take(250).toList();
        if (name.isEmpty || ingredients.isEmpty || instructions.isEmpty) continue;
        final draft = WebsiteRecipeDraft(name, ingredients, instructions, safeSource);
        if (draft.reviewText.length > 100000) {
          throw const FormatException('The recipe text is too long to import.');
        }
        return draft;
      }
    }
    throw const FormatException('No complete structured recipe was found. Use Import text file or enter it manually.');
  }

  static Iterable<Map<String, dynamic>> _items(Object? item, int depth) sync* {
    if (depth > 8) return;
    if (item is List) {
      for (final child in item.take(100)) {
        yield* _items(child, depth + 1);
      }
    } else if (item is Map<String, dynamic>) {
      yield item;
      for (final key in ['@graph', 'mainEntity', 'itemListElement']) {
        yield* _items(item[key], depth + 1);
      }
    }
  }

  static bool _hasType(Object? value, String type) {
    if (value is List) return value.any((item) => item is String && _hasType(item, type));
    if (value is! String) return false;
    return value == type || value == 'https://schema.org/$type' ||
        value == 'http://schema.org/$type' || value == 'schema:$type';
  }

  static String _clean(Object? input) {
    if (input is! String || input.length > 100000) return '';
    final body = html.parse(input.replaceAll(RegExp(r'<br\s*/?>|</(?:p|div|li|ul|ol|h[1-6])\s*>', caseSensitive: false), ' ')).body;
    if (body == null) return '';
    for (final item in body.querySelectorAll('script,style,template')) {
      item.remove();
    }
    return body.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static List<String> _ingredients(Object? data) {
    final items = data is List ? data : data is String ? data.split(RegExp(r'\r?\n')) : const [];
    return items.take(250).map(_clean).where((line) => line.isNotEmpty).toList();
  }

  static Iterable<String> _instructions(Object? data, int depth) sync* {
    if (depth > 8) return;
    if (data is List) {
      for (final item in data.take(250)) {
        yield* _instructions(item, depth + 1);
      }
    } else if (data is String) {
      for (final line in data.split(RegExp(r'\r?\n|<br\s*/?>', caseSensitive: false))) {
        final clean = _clean(line);
        if (clean.isNotEmpty) yield clean;
      }
    } else if (data is Map<String, dynamic>) {
      final children = data['itemListElement'] ?? data['steps'] ?? data['item'];
      if (children != null) {
        yield* _instructions(children, depth + 1);
      } else {
        // Formatting inside one authored step is not a step boundary.
        final step = _clean(data['text'] ?? data['name']);
        if (step.isNotEmpty) yield step;
      }
    }
  }
}
