import 'package:flutter/material.dart';

import 'dietary_symbols.dart';
import 'dietary_watch.dart';
import 'grocery_store_availability.dart';
import 'ingredient.dart';
import 'pantry_manufacturer_dialog.dart';
import 'pantry_manufacturer_import.dart';
import 'pantry_manufacturer_source.dart';
import 'pantry_printed_label.dart';

bool _warns(DietaryCheck check) => switch (check.status) {
      DietaryStatus.ingredient ||
      DietaryStatus.advisory ||
      DietaryStatus.conflict =>
        true,
      _ => false,
    };

class GroceryStoreReview extends StatefulWidget {
  const GroceryStoreReview({
    super.key,
    required this.ingredient,
    required this.watches,
  });

  final String ingredient;
  final Set<DietaryWatch> watches;

  @override
  State<GroceryStoreReview> createState() => _GroceryStoreReviewState();
}

class _GroceryStoreReviewState extends State<GroceryStoreReview> {
  late final _ingredient =
      TextEditingController(text: Ingredient.parse(widget.ingredient).name);
  final _listing = TextEditingController();
  final _results =
      <Uri, ({PantryManufacturerDraft product, GroceryLocalStore? store})>{};
  var _area = '', _store = '';
  var _busy = false, _showFlagged = false;
  String? _error;

  @override
  void dispose() {
    _ingredient.dispose();
    _listing.dispose();
    super.dispose();
  }

  Future<void> _checkListing() async {
    final page = PantryManufacturerSource.productPage(_listing.text);
    if (_busy || page == null || _results.length >= 20) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final store = GroceryLocalStore.forListing(page, _area);
      final product =
          await PantryManufacturerImport.load(page.toString(), store: store);
      if (!mounted) return;
      setState(() {
        _results[page] = (product: product, store: store);
        _listing.clear();
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Could not read this listing. Try its exact product page or compare the package label.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<DietaryCheck> _checks(PantryManufacturerDraft draft) => [
        for (final watch in widget.watches)
          DietaryCheck.fromLabel(
            watch,
            claims: draft.fields[PantryLabelField.claims] ?? '',
            ingredients: draft.fields[PantryLabelField.ingredients] ?? '',
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final recipeWarnings = [
      for (final watch in widget.watches)
        DietaryCheck.fromRecipe(watch, [widget.ingredient]),
    ].where(_warns).toList();
    final reviewed = [
      for (final entry in _results.entries)
        (
          page: entry.key,
          product: entry.value.product,
          store: entry.value.store,
          checks: _checks(entry.value.product)
        ),
    ];
    final flagged = reviewed.where((item) => item.checks.any(_warns)).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Check store listings')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (recipeWarnings.isNotEmpty) ...[
            const Text(
                'The recipe ingredient itself has a household warning. Check the recipe before substituting.'),
            DietaryBadges(checks: recipeWarnings),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _ingredient,
            onChanged: (_) => setState(() {}),
            maxLength: 160,
            decoration:
                const InputDecoration(labelText: 'Ingredient to search'),
          ),
          TextField(
            maxLength: 12,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'ZIP or postal code'),
            onChanged: (value) => setState(() => _area = value.trim()),
          ),
          TextField(
            maxLength: 65,
            decoration:
                const InputDecoration(labelText: 'Store name (optional)'),
            onChanged: (value) => setState(() => _store = value.trim()),
          ),
          OutlinedButton.icon(
            onPressed: _area.isEmpty || _ingredient.text.trim().isEmpty
                ? null
                : () => PantryManufacturerLinks.openOrShow(
                    context,
                    Uri.https(
                      'www.google.com',
                      '/search',
                      {
                        'q':
                            '${_ingredient.text.trim()} $_store grocery near $_area'
                      },
                    )),
            icon: const Icon(Icons.storefront_outlined),
            label: const Text('Search nearby stores'),
          ),
          if (GroceryLocalStore.matchesCortland(_area)) ...[
            const Text(
                'On the retailer site, set your address, switch to Pickup, '
                'and select the Cortland store. Then open the product to see pickup availability.'),
            Wrap(
              spacing: 8,
              children: [
                for (final store in GroceryLocalStore.values)
                  TextButton.icon(
                    onPressed: () => PantryManufacturerLinks.openOrShow(
                        context, Uri.parse(store.pickupUrl),
                        useBrowserSession: true),
                    icon: const Icon(Icons.open_in_new),
                    label: Text('Pickup at ${store.label}'),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _listing,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Exact store product page URL',
              helperText:
                  'Paste a product listing to check its label and store availability.',
              helperMaxLines: 2,
            ),
          ),
          FilledButton(
            onPressed: _busy ||
                    _results.length >= 20 ||
                    PantryManufacturerSource.productPage(_listing.text) == null
                ? null
                : _checkListing,
            child: Text(_busy ? 'Checking listing…' : 'Check listing'),
          ),
          if (_error case final error?) Text(error),
          if (PantryManufacturerSource.productPage(_listing.text)
              case final page?)
            if (GroceryLocalStore.forListing(page, _area) != null ||
                _error != null)
              TextButton.icon(
                onPressed: () => PantryManufacturerLinks.openOrShow(
                    context, page,
                    useBrowserSession: true),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Check pickup on retailer site'),
              ),
          if (_results.length >= 20)
            const Text('This comparison has 20 listings.'),
          if (reviewed.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Compared listings',
                style: Theme.of(context).textTheme.titleLarge),
            if (widget.watches.isEmpty)
              const Text(
                  'Choose household allergen watches to filter these listings.'),
            const Text(
                'Compare the exact package before buying. Missing website details stay unknown.'),
            if (flagged > 0)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Show flagged listings ($flagged)'),
                value: _showFlagged,
                onChanged: (value) => setState(() => _showFlagged = value),
              ),
            for (final item in reviewed)
              if (_showFlagged || !item.checks.any(_warns))
                Card(
                    child: ListTile(
                  title: Text(item.product.title),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text([
                        item.page.host,
                        if (item.product.size.isNotEmpty) item.product.size,
                        if (item.product.barcode.isNotEmpty)
                          'UPC ${item.product.barcode}',
                      ].join(' · ')),
                      if (item.store case final store?)
                        Text(
                            '${store.label} · ${switch (item.product.storeAvailability) {
                          GroceryAvailability.inStock => 'Page shows in stock',
                          GroceryAvailability.outOfStock =>
                            'Page shows out of stock',
                          GroceryAvailability.limited =>
                            'Page shows limited availability',
                          null => 'Branch availability not shown',
                        }}'),
                      if (item.checks.isNotEmpty)
                        DietaryBadges(checks: item.checks),
                      if (item.product.fields[PantryLabelField.claims]
                          case final claims?)
                        Text(claims),
                    ],
                  ),
                  trailing: IconButton(
                    tooltip: 'Check pickup on retailer site',
                    onPressed: () => PantryManufacturerLinks.openOrShow(
                        context, item.page,
                        useBrowserSession: true),
                    icon: const Icon(Icons.open_in_new),
                  ),
                )),
          ],
        ],
      ),
    );
  }
}
