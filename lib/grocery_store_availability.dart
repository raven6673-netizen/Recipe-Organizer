enum GroceryAvailability { inStock, outOfStock, limited }

enum GroceryLocalStore {
  walmart(
    'Walmart Cortland',
    'https://www.walmart.com/store/1781-cortland-ny',
    'https://www.walmart.com/',
    '819 Bennie Rd',
    {'walmart.com', 'www.walmart.com'},
  ),
  priceChopper(
    'Price Chopper Cortland',
    'https://www.pricechopper.com/stores/ny/cortland/price-chopper-178.html',
    'https://shop.pricechopper.com/store/price-chopper-ny/pages/flyers',
    '854 State Route 13',
    {'shop.pricechopper.com', 'pricechopper.com', 'www.pricechopper.com'},
  );

  const GroceryLocalStore(
      this.label, this.url, this.pickupUrl, this.street, this.hosts);
  final String label, url, pickupUrl, street;
  final Set<String> hosts;

  static bool matchesCortland(String postalCode) =>
      RegExp(r'^13045(?:-\d{4})?$').hasMatch(postalCode.trim());

  static GroceryLocalStore? forListing(Uri page, String postalCode) {
    if (!matchesCortland(postalCode)) return null;
    for (final store in values) {
      if (store.hosts.contains(page.host)) return store;
    }
    return null;
  }

  bool _matches(Object? place) {
    if (place is! Map) return false;
    final link = Uri.tryParse((place['url'] ?? place['@id'] ?? '').toString());
    final branch = Uri.parse(url);
    if (link?.scheme == 'https' &&
        hosts.contains(link?.host) &&
        link?.path.replaceFirst(RegExp(r'/$'), '') == branch.path) {
      return true;
    }
    final address = place['address'];
    return address is Map &&
        address['streetAddress']?.toString().trim().toLowerCase() ==
            street.toLowerCase() &&
        address['addressLocality']?.toString().trim().toLowerCase() ==
            'cortland' &&
        address['addressRegion']?.toString().trim().toUpperCase() == 'NY' &&
        matchesCortland(address['postalCode']?.toString() ?? '');
  }

  GroceryAvailability? readOffers(Object? offers) {
    final statuses = <GroceryAvailability>{};
    final entries = offers is List ? offers.take(50) : [offers];
    for (final entry in entries.whereType<Map>()) {
      if (entry['@type'] != 'Offer' &&
          entry['@type'] != 'https://schema.org/Offer') {
        continue;
      }
      final places = entry['availableAtOrFrom'];
      final local =
          places is List ? places.take(20).any(_matches) : _matches(places);
      if (!local) continue;
      final availability = switch (entry['availability']) {
        'https://schema.org/InStock' ||
        'http://schema.org/InStock' ||
        'InStock' =>
          GroceryAvailability.inStock,
        'https://schema.org/OutOfStock' ||
        'http://schema.org/OutOfStock' ||
        'OutOfStock' =>
          GroceryAvailability.outOfStock,
        'https://schema.org/LimitedAvailability' ||
        'http://schema.org/LimitedAvailability' ||
        'LimitedAvailability' =>
          GroceryAvailability.limited,
        _ => null,
      };
      if (availability != null) statuses.add(availability);
    }
    return statuses.length == 1 ? statuses.single : null;
  }
}
