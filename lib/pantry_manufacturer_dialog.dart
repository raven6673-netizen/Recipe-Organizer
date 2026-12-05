import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pantry_manufacturer_import.dart';
import 'pantry_manufacturer_source.dart';

class PantryManufacturerLinks {
  static Future<bool> Function(Uri)? testOpen;

  static Future<bool> open(Uri uri, {bool useBrowserSession = false}) async {
    try {
      final mock = testOpen;
      return mock == null
          ? await launchUrl(uri, mode: useBrowserSession
              ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication)
          : await mock(uri);
    } catch (_) {
      return false;
    }
  }

  static Future<void> openOrShow(BuildContext context, Uri uri,
      {bool useBrowserSession = false}) async {
    final opened = await open(uri, useBrowserSession: useBrowserSession);
    if (opened || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Could not open your browser'),
        content: SelectableText(uri.toString()),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: uri.toString()));
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Copy link'),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }
}

class PantryManufacturerDialog extends StatefulWidget {
  const PantryManufacturerDialog({
    super.key,
    required this.product,
    required this.initialUrl,
    required this.initialMatchConfirmed,
  });
  final PantryProductIdentity product;
  final String initialUrl;
  final bool initialMatchConfirmed;

  @override
  State<PantryManufacturerDialog> createState() => _PantryManufacturerDialogState();
}

class _PantryManufacturerDialogState extends State<PantryManufacturerDialog> {
  late final _url = TextEditingController(text: widget.initialUrl);
  late bool _checked = widget.initialMatchConfirmed && PantryManufacturerSource.productPage(widget.initialUrl) != null;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final search = PantryManufacturerSource.webSearch(product);
    final page = PantryManufacturerSource.productPage(_url.text);
    final hint = PantryManufacturerSource.parentHint(widget.product);
    final official = PantryManufacturerSource.officialLabelSearch(widget.product);
    final exactPage = PantryManufacturerImport.knownKikkomanPageForBarcode(product.barcode);
    final showMatch = exactPage != null && exactPage != PantryManufacturerImport.supportedPage(_url.text);
    final identity = [
      if (product.brand.isNotEmpty) 'Brand: ${product.brand}',
      if (product.name.isNotEmpty) 'Product: ${product.name}',
      if (product.packageSize.isNotEmpty) 'Pack: ${product.packageSize}',
      if (product.barcode.isNotEmpty) 'Barcode: ${product.barcode}',
    ];
    return AlertDialog(
      title: const Text('Manufacturer product page'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (identity.isNotEmpty) Text(identity.join('\n')),
            const SizedBox(height: 8),
            const Text('Look for Nutrition Facts and ingredients on the manufacturer’s page for this exact product and size. '
                'This link stays separate from scanned Nutrition Facts, ingredients, and allergen flags.'),
            TextButton.icon(
              onPressed: search == null ? null : () => PantryManufacturerLinks.openOrShow(context, search),
              icon: const Icon(Icons.search),
              label: const Text('Search web for product page'),
            ),
            Text(search == null ? 'Enter the product name first to search.'
                : 'Search sends the product name, brand, and pack size to Google.'),
            const SizedBox(height: 8),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: PantryManufacturerSource.maxLength,
              onChanged: (_) => setState(() => _checked = false),
              decoration: InputDecoration(
                labelText: 'Product page URL',
                hintText: 'https://…',
                errorText: _url.text.trim().isNotEmpty && page == null
                    ? 'Enter a full HTTPS product-page link.' : null,
              ),
            ),
            if (page != null)
              TextButton.icon(
                onPressed: () => PantryManufacturerLinks.openOrShow(context, page),
                icon: const Icon(Icons.open_in_new),
                label: Text('Open ${page.host} to check'),
              ),
            if (page != null && PantryManufacturerImport.supportedPage(_url.text) == null)
              const Text('This page can be saved for reference, but it does not support direct import.'),
            if (showMatch)
              TextButton(
                onPressed: () => setState(() {
                  _url.text = exactPage.toString();
                  _checked = false;
                }),
                child: const Text('Use Kikkoman page for this barcode'),
              ),
            if (hint != null) ...[
              Text('Parent company: ${hint.parent}'),
              TextButton(
                onPressed: () => PantryManufacturerLinks.openOrShow(context, Uri.parse(hint.directoryUrl)),
                child: const Text('Open company information'),
              ),
            ],
            if (official != null)
              TextButton.icon(
                onPressed: () => PantryManufacturerLinks.openOrShow(context, official),
                icon: const Icon(Icons.search),
                label: const Text('Search official product labels'),
              ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('I checked the official page matches this product and package'),
              subtitle: const Text('Check the flavor, size, region, and barcode if listed. Keep using the physical label for allergen decisions.'),
              value: _checked && page != null,
              onChanged: page == null ? null : (value) => setState(() => _checked = value == true),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.initialUrl.isNotEmpty)
          TextButton(onPressed: () => Navigator.pop(context, ''), child: const Text('Remove link')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _checked && page != null ? () => Navigator.pop(context, page.toString()) : null,
          child: const Text('Use product link'),
        ),
      ],
    );
  }
}
