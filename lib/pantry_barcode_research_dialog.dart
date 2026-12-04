import 'package:flutter/material.dart';

import 'pantry_database.dart';
import 'pantry_manufacturer_dialog.dart';
import 'pantry_manufacturer_source.dart';
import 'pantry_nutrition_rows.dart';
import 'pantry_printed_label.dart';
import 'pantry_upc_catalog.dart';

typedef ReviewedBarcodeDetails = ({
  ({String description, String ingredients})? catalog,
  ({String link, Map<PantryLabelField, String> fields})? manufacturer,
});

class PantryBarcodeResearchDialog extends StatefulWidget {
  const PantryBarcodeResearchDialog({super.key, required this.item});
  final PantryItem item;

  @override
  State<PantryBarcodeResearchDialog> createState() =>
      _PantryBarcodeResearchDialogState();
}

class _PantryBarcodeResearchDialogState extends State<PantryBarcodeResearchDialog> {
  late final _lookup = PantryBarcodeResearch.lookup(widget.item);
  var _catalog = false;
  var _official = false;

  @override
  Widget build(BuildContext context) => FutureBuilder<PantryBarcodeResearchResult>(
    future: _lookup,
    builder: (context, snapshot) {
      final result = snapshot.data;
      final catalog = result?.catalog;
      final official = result?.official;
      final search = result == null ? null
          : PantryManufacturerSource.officialLabelSearch(result.searchProduct)
              ?? PantryManufacturerSource.webSearch(result.searchProduct);
      return AlertDialog(
        title: const Text('Review barcode results'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (snapshot.hasError)
                const Text('Could not look up this barcode. Nothing was changed.')
              else if (result == null)
                const Text('Checking UPCitemdb and supported manufacturer pages…')
              else ...[
                const Text('Check the exact product and size. Online text stays separate from your printed label and can differ from the package.'),
                if (catalog != null) ...[
                  const SizedBox(height: 12),
                  Text('Description from UPCitemdb', style: Theme.of(context).textTheme.titleSmall),
                  SelectableText(catalog.description),
                  if (catalog.ingredients.isNotEmpty) ...[
                    Text('Ingredients from UPCitemdb', style: Theme.of(context).textTheme.titleSmall),
                    SelectableText(catalog.ingredients),
                  ] else
                    const Text('No ingredient list was returned by UPCitemdb.'),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Keep these UPCitemdb details'),
                    value: _catalog,
                    onChanged: (checked) => setState(() => _catalog = checked == true),
                  ),
                ] else if (result.catalogUnavailable)
                  const Text('UPCitemdb is unavailable right now.')
                else
                  const Text('No matching UPCitemdb description was returned.'),
                const SizedBox(height: 12),
                if (official != null) ...[
                  Text(official.label.title, style: Theme.of(context).textTheme.titleSmall),
                  Text('Manufacturer: ${official.page.host}'),
                  if (official.label.size.isNotEmpty) Text('Website package: ${official.label.size}'),
                  Text('Matched barcode: ${official.label.barcode}'),
                  PantryNutritionFacts(text: official.label.fields[PantryLabelField.nutrition] ?? ''),
                  const Text('Ingredients from manufacturer'),
                  SelectableText(official.label.fields[PantryLabelField.ingredients] ?? ''),
                  if (official.label.fields[PantryLabelField.claims] case final warning?)
                    SelectableText(warning),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Use this manufacturer label for my package'),
                    value: _official,
                    onChanged: (checked) => setState(() => _official = checked == true),
                  ),
                ] else ...[
                  const Text('No supported manufacturer Nutrition Facts matched the barcode.'),
                  if (search != null)
                    TextButton(
                      onPressed: () => PantryManufacturerLinks.openOrShow(context, search),
                      child: const Text('Search for an official label'),
                    ),
                ],
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: !_catalog && !_official ? null : () => Navigator.pop<ReviewedBarcodeDetails>(
              context,
              (
                catalog: _catalog && catalog != null
                    ? (description: catalog.description, ingredients: catalog.ingredients) : null,
                manufacturer: _official && official != null
                    ? (link: official.page.toString(), fields: official.label.fields) : null,
              ),
            ),
            child: const Text('Save reviewed results'),
          ),
        ],
      );
    },
  );
}
