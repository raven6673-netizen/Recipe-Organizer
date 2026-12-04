import 'package:flutter/material.dart';

import 'local_households.dart';
import 'local_pantry_copy.dart';
import 'pantry_transfer.dart';
import 'recipe_transfer_page.dart';

class PantryTransferPage extends StatelessWidget {
  const PantryTransferPage({
    super.key, required this.households, this.store,
    this.files = const RecipeTransferIO(
      fileName: PantryTransferFile.fileName,
      maxBytes: PantryTransferFile.maxBytes,
    ),
  });

  final LocalHouseholds households;
  final PantryTransferStore? store;
  final RecipeTransferIO files;

  @override
  Widget build(BuildContext context) {
    final service = store ?? PantryTransferStore(households);
    return HouseholdTransferPage<PantryCopyProduct>(
      households: households,
      files: files,
      copy: const (
        title: 'Pantry restock files',
        intro: 'Move a restock list between devices. The app does not upload it. Anyone with the file can read it.',
        entries: 'pantry products',
        fileNoun: 'pantry restock file',
        exportNote: 'Only the product details shown here go in the file. Stock, expiry, locations, Nutrition Facts, ingredients, and allergen claims are excluded.',
        importNote: 'New products start at quantity 0. An import won’t replace an existing product or verify its label.',
        importAction: 'Import as out of stock',
      ),
      maxEntries: PantryTransferFile.maxProducts,
      catalog: (profile) async {
        final result = await service.catalog(profile);
        return (
          items: [for (final item in result.products) (id: item.id.toString(), value: item)],
          unavailable: result.unavailable,
        );
      },
      encode: (profile, items) =>
          service.prepareExport(profile, [for (final item in items) item.value]),
      decode: PantryTransferFile.decode,
      apply: (profile, bytes) async {
        final result = await service.importReviewed(profile, bytes);
        return (added: result.copied, skipped: result.skipped);
      },
      itemTitle: (item) => item.name,
      fields: (item) => [
        if (item.brand.isNotEmpty) Text('Brand: ${item.brand}'),
        if (item.packageSize.isNotEmpty) Text('Package: ${item.packageSize}'),
        if (item.unit.isNotEmpty) Text('Unit: ${item.unit}'),
        if (item.barcode != null) Text('Barcode: ${item.barcode}'),
      ],
    );
  }
}
