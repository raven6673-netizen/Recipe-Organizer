typedef PantryProductIdentity = ({
  String name,
  String brand,
  String packageSize,
  String barcode,
});

class PantryManufacturerHint {
  const PantryManufacturerHint(this.parent, this.labelSite, this.directoryUrl);

  final String parent, labelSite, directoryUrl;
}

class PantryManufacturerSource {
  static const _pepsi = PantryManufacturerHint(
    'PepsiCo', 'smartlabel.pepsico.info', 'https://www.pepsico.com/brands',
  );
  static const _campbell = PantryManufacturerHint(
    'The Campbell’s Company', 'www.campbells.com', 'https://www.thecampbellscompany.com/',
  );
  static const _kikkoman = PantryManufacturerHint(
    'Kikkoman Corporation', 'kikkomanusa.com', 'https://www.kikkoman.com/en/corporate/about/profile/',
  );
  static const _parentByBrand = {
    'kikkoman': _kikkoman,
    'cheetos': _pepsi,
    'lays': _pepsi,
    'fritos': _pepsi,
    'doritos': _pepsi,
    'tostitos': _pepsi,
    'campbells': _campbell,
  };

  static String _brandKey(String value) =>
      value.toLowerCase().replaceAll(RegExp(r"['’]"), '').trim();

  /// A small verified US brand directory, not an inference about a store or
  /// private-label item's manufacturer.
  static PantryManufacturerHint? parentHint(PantryProductIdentity product) {
    if (product.brand.isNotEmpty) return _parentByBrand[_brandKey(product.brand)];
    final first = _brandKey(product.name).split(RegExp(r'\s+')).first;
    return _parentByBrand[first];
  }

  static Uri? officialLabelSearch(PantryProductIdentity product) {
    final hint = parentHint(product);
    if (hint == null) return null;
    final search = webSearch(product);
    if (search == null) return null;
    return Uri.https('www.google.com', '/search', {
      'q': 'site:${hint.labelSite} ${search.queryParameters['q']}',
    });
  }
  static const maxLength = 1500;
  static final _unsafe = RegExp(r'[\x00-\x20\x7f\\]');
  static final _domain = RegExp(
    r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}$',
  );

  static PantryProductIdentity identity({
    String name = '',
    String brand = '',
    String packageSize = '',
    String barcode = '',
  }) => (
    name: name.trim(),
    brand: brand.trim(),
    packageSize: packageSize.trim(),
    barcode: barcode.trim(),
  );

  /// Accept HTTPS product-page URLs, not local/file URLs, app schemes,
  /// credentials, or bare domains. This does not establish ownership.
  static Uri? productPage(String raw) {
    final text = raw.trim();
    if (text.isEmpty || text.length > maxLength || _unsafe.hasMatch(text)) return null;
    final uri = Uri.tryParse(text);
    if (uri == null || uri.scheme != 'https' || uri.authority.contains('@') ||
        !_domain.hasMatch(uri.host.toLowerCase()) || uri.port != 443) {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (host.endsWith('.local') || host.endsWith('.localhost') ||
        host.endsWith('.internal')) {
      return null;
    }
    if ((uri.path.isEmpty || uri.path == '/') &&
        uri.query.isEmpty && uri.fragment.isEmpty) {
      return null;
    }
    return uri;
  }

  /// Search opens only on the user's tap. Do not include stock, pantry
  /// location, ingredient text, preferences, photos, or household details.
  static Uri? webSearch(PantryProductIdentity product) {
    if (product.name.isEmpty) return null;
    final alreadyNamed = product.name.toLowerCase().startsWith(
      '${product.brand.toLowerCase()} ',
    );
    return Uri.https('www.google.com', '/search', {
      'q': [
        if (product.brand.isNotEmpty && !alreadyNamed) product.brand,
        product.name,
        if (product.packageSize.isNotEmpty) product.packageSize,
        'manufacturer nutrition facts ingredients',
      ].join(' '),
    });
  }
}
