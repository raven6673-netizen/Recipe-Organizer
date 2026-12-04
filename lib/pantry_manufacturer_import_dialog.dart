import 'package:flutter/material.dart';

import 'pantry_database.dart';
import 'pantry_manufacturer_import.dart';
import 'pantry_nutrition_rows.dart';
import 'pantry_printed_label.dart';

class PantryManufacturerImportDialog extends StatefulWidget {
  const PantryManufacturerImportDialog({super.key, required this.item});
  final PantryItem item;

  @override
  State<PantryManufacturerImportDialog> createState() => _PantryManufacturerImportDialogState();
}

class _PantryManufacturerImportDialogState extends State<PantryManufacturerImportDialog> {
  late final _draft = PantryManufacturerImport.load(widget.item.manufacturerUrl, expectedBarcode: widget.item.barcode);
  bool _checked = false;

  @override
  Widget build(BuildContext context) => FutureBuilder<PantryManufacturerDraft>(
    future: _draft,
    builder: (context, snapshot) {
      final draft = snapshot.data;
      final scannedCode = pantryBarcodeKey(widget.item.barcode ?? '');
      final websiteCode = pantryBarcodeKey(draft?.barcode ?? '');
      final mismatch = scannedCode != null && websiteCode != null && scannedCode != websiteCode;
      final needsBarcode = draft?.requiresBarcodeMatch == true && scannedCode == null;
      return AlertDialog(
        title: const Text('Review manufacturer label'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (snapshot.hasError)
                const Text('Could not read a product label on this page. Try a direct product page or scan the package label.')
              else if (draft == null)
                const Text('Reading the saved product page…')
              else ...[
                Text(draft.title, style: Theme.of(context).textTheme.titleMedium),
                if (draft.size.isNotEmpty) Text('Website package: ${draft.size}'),
                if (websiteCode != null) Text('Website barcode: ${draft.barcode}'),
                if (widget.item.packageSize.isNotEmpty) Text('Pantry package: ${widget.item.packageSize}'),
                if (scannedCode != null) Text('Pantry barcode: ${widget.item.barcode}'),
                if (mismatch)
                  const Text('The website barcode does not match this pantry item. This label cannot be imported.'),
                const SizedBox(height: 8),
                if (draft.fields[PantryLabelField.nutrition] case final nutrition?)
                  PantryNutritionFacts(text: nutrition),
                if (draft.fields[PantryLabelField.ingredients] case final ingredients?) ...[
                  const SizedBox(height: 8),
                  const Text('Ingredients on website'),
                  SelectableText(ingredients),
                ],
                if (draft.fields[PantryLabelField.claims] case final claims?) ...[
                  const Text('Claims and warnings on website'),
                  SelectableText(claims),
                ],
                if (needsBarcode)
                  const Text('Scan or enter your package barcode in the pantry item before importing this label.'),
                if (!mismatch && !needsBarcode)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('This website label matches my product and package'),
                    subtitle: const Text('Website claims and warnings won’t verify or override your printed label.'),
                    value: _checked,
                    onChanged: (value) => setState(() => _checked = value == true),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: draft == null || draft.fields.isEmpty || mismatch || needsBarcode || !_checked ? null
                : () => Navigator.pop(context, draft.fields),
            child: const Text('Save website label'),
          ),
        ],
      );
    },
  );
}
