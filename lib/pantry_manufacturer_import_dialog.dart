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
  late final _draft = PantryManufacturerImport.load(widget.item.manufacturerUrl);
  bool _checked = false;

  @override
  Widget build(BuildContext context) => FutureBuilder<PantryManufacturerDraft>(
    future: _draft,
    builder: (context, snapshot) {
      final draft = snapshot.data;
      final scannedCode = pantryBarcodeKey(widget.item.barcode ?? '');
      final websiteCode = pantryBarcodeKey(draft?.barcode ?? '');
      final mismatch = scannedCode != null && websiteCode != null && scannedCode != websiteCode;
      return AlertDialog(
        title: const Text('Review manufacturer label'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (snapshot.hasError)
                const Text('Could not read both sections for one product. Open the manufacturer page in your browser or enter the details from the package. Nothing was changed.')
              else if (draft == null)
                const Text('Reading the saved Campbell’s product page…')
              else ...[
                Text(draft.title, style: Theme.of(context).textTheme.titleMedium),
                if (draft.size.isNotEmpty) Text('Website package: ${draft.size}'),
                if (websiteCode != null) Text('Website barcode: ${draft.barcode}'),
                if (widget.item.packageSize.isNotEmpty) Text('Pantry package: ${widget.item.packageSize}'),
                if (scannedCode != null) Text('Pantry barcode: ${widget.item.barcode}'),
                if (mismatch)
                  const Text('The website barcode does not match this pantry item. This label cannot be imported.'),
                const SizedBox(height: 8),
                PantryNutritionFacts(text: draft.fields[PantryLabelField.nutrition] ?? ''),
                const SizedBox(height: 8),
                const Text('Ingredients on website'),
                SelectableText(draft.fields[PantryLabelField.ingredients] ?? ''),
                if (draft.fields[PantryLabelField.claims] case final warnings?) ...[
                  const Text('Warnings on website'),
                  SelectableText(warnings),
                ],
                if (!mismatch)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('This website label matches my product and package'),
                    subtitle: const Text('It will be kept separately from the printed label and will not change allergen badges.'),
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
            onPressed: draft == null || mismatch || !_checked ? null
                : () => Navigator.pop(context, draft.fields),
            child: const Text('Save website label'),
          ),
        ],
      );
    },
  );
}
