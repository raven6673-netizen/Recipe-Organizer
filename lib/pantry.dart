import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'pantry_barcode_research_dialog.dart';
import 'pantry_upc_catalog.dart';
import 'pantry_catalog.dart';
import 'pantry_barcode.dart';
import 'pantry_date_input.dart';
import 'pantry_organization.dart';
import 'recipe_lookup.dart';
import 'pantry_database.dart';
import 'pantry_food_type.dart';
import 'pantry_food_type_dialog.dart';
import 'pantry_date_scan.dart';
import 'dietary_preferences.dart';
import 'dietary_symbols.dart';
import 'dietary_watch.dart';
import 'pantry_label_report.dart';
import 'pantry_label_report_view.dart';
import 'pantry_label_scan.dart';
import 'pantry_manufacturer_dialog.dart';
import 'pantry_manufacturer_import.dart';
import 'pantry_manufacturer_import_dialog.dart';
import 'pantry_manufacturer_source.dart';
import 'pantry_wraparound_scan.dart';
import 'pantry_nutrition_rows.dart';
import 'pantry_nutrition.dart';
import 'pantry_printed_label.dart';

enum _Filter { all, soon, expired, empty }
enum _Group { none, category, location }
typedef _BarcodeEntry = ({String code, bool scanned});
enum _FactsAction { editLink, importWebsite, barcodeResearch, reviewWebsite }

class Pantry extends StatefulWidget {
  const Pantry({super.key, this.householdId = 0, this.reviewOnly = false});
  final int householdId;
  final bool reviewOnly;
  @override
  State<Pantry> createState() => _PantryState();
}

class _PantryState extends State<Pantry> {
  List<PantryItem> _items = [];
  List<String> _categories = [];
  var _loading = true, _failed = false, _removing = false;
  var _query = '';
  var _filter = _Filter.all;
  var _group = _Group.none;
  final _selected = <int>{};
  var _selecting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      final result = db.load();
      final categories = db.categories();
      if (mounted) {
        setState(() {
          _items = result;
          _categories = categories;
          _selected.retainAll(result.map((item) => item.id!));
          _loading = false;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() { _loading = false; _failed = true; });
    }
  }

  Future<void> _edit({PantryItem? item, String? barcode, bool openManufacturer = false,
      bool autoLookup = false, bool showFallbacks = false}) async {
    final changed = await showDialog<bool>(context: context,
        builder: (context) => _PantryEditor(
          item: item,
          barcode: barcode,
          openManufacturer: openManufacturer,
          autoLookup: autoLookup,
          showFallbacks: showFallbacks,
          householdId: widget.householdId,
          categories: _categories,
        ));
    if (mounted && changed == true) await _load();
  }

  Future<void> _addItem() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      await _edit();
      return;
    }
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _BarcodeCamera()),
    );
    if (!mounted || result == null) return;
    if (result == _BarcodeCamera.manualProduct) {
      await _edit(showFallbacks: true);
    } else if (result.isEmpty) {
      await _findByBarcode(online: true);
    } else {
      await _openBarcode(result, online: true);
    }
  }

  Future<void> _findByBarcode({bool online = false}) async {
    final entry = await showDialog<_BarcodeEntry>(
      context: context, builder: (context) => _BarcodeInput(online: online),
    );
    if (!mounted || entry == null) return;
    if (entry.code == _BarcodeCamera.manualProduct) {
      await _edit(showFallbacks: true);
    } else {
      await _openBarcode(entry.code, online: online || entry.scanned);
    }
  }

  Future<void> _openBarcode(String barcode, {required bool online}) async {
    List<PantryItem> matches;
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      matches = db.findBarcode(barcode);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not look up the barcode.')),
        );
      }
      return;
    }
    if (!mounted) return;
    if (matches.isEmpty) {
      await _edit(barcode: barcode, autoLookup: online);
    } else if (matches.length == 1) {
      await _edit(item: matches.single);
    } else {
      final selected = await showDialog<PantryItem>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Choose a pantry item'),
          children: [
            for (final item in matches)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, item),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.name),
                  subtitle: Text([
                    item.displayQuantity,
                    if (item.location.isNotEmpty) item.location,
                    if (item.expiry != null) item.expiry!,
                  ].join(' • ')),
                ),
              ),
          ],
        ),
      );
      if (mounted && selected != null) await _edit(item: selected);
    }
  }

  /// Brands across the pantry, so "Mccormick" is removed from a name even
  /// where that item has no brand saved.
  Set<String> get _brands => {
    for (final item in _items)
      if (item.brand.trim().isNotEmpty) item.brand,
  };

  Future<void> _editFoodType(PantryItem item, PantryFoodType? current) async {
    if (item.id == null || _removing) return;
    final choice = await showDialog<FoodTypeChoice>(
      context: context,
      builder: (_) => FoodTypeDialog(itemName: item.name, current: current),
    );
    if (!mounted || choice == null) return;
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      db.setFoodType(item.id!, switch (choice) {
        SetFoodType(:final type) => type,
        AutomaticFoodType() => '',
      });
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save what this item counts as.')));
      }
    }
  }

  Future<void> _remove(PantryItem item) async {
    if (item.id == null || _removing) return;
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Remove pantry item?'),
      content: Text('Remove ${item.name} from your pantry?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
      ],
    ));
    if (!mounted || confirmed != true) return;
    setState(() => _removing = true);
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      db.remove(item.id!);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not remove the pantry item.')));
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  Future<void> _showPackageFacts(PantryItem item) async {
    final label = item.printedLabel;
    final nutrition = item.displayedLabel(PantryLabelField.nutrition);
    final ingredients = item.displayedLabel(PantryLabelField.ingredients);
    final website = item.manufacturerLabel;
    final referenceNutrition = nutrition?.origin == PantryLabelOrigin.package
        ? website[PantryLabelField.nutrition] : null;
    final referenceIngredients = ingredients?.origin == PantryLabelOrigin.package
        ? website[PantryLabelField.ingredients] : null;
    final watched = DietaryScope.selection(context);
    final page = PantryManufacturerSource.productPage(item.manufacturerUrl);
    final canImport = page != null;
    final product = PantryManufacturerSource.identity(
      name: item.name, brand: item.brand, packageSize: item.packageSize,
    );
    final parent = PantryManufacturerSource.parentHint(product);
    final officialSearch = PantryManufacturerSource.officialLabelSearch(product);

    final action = await showDialog<_FactsAction>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nutrition Facts'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(item.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (nutrition != null)
              Text(
                nutrition.origin == PantryLabelOrigin.package
                    ? 'Nutrition Facts from package'
                    : 'Nutrition Facts from manufacturer website',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            PantryNutritionFacts(text: nutrition?.text ?? '', showTitle: false),
            if (ingredients != null) ...[
              const SizedBox(height: 8),
              Text(
                ingredients.origin == PantryLabelOrigin.package
                    ? PantryLabelField.ingredients.title
                    : 'Ingredients from manufacturer website',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              SelectableText(ingredients.text),
            ] else
              const Text('No ingredients saved yet.'),
            const SizedBox(height: 12),
            if (item.id != null && pantryBarcodeKey(item.barcode ?? '') != null) ...[
              TextButton.icon(
                onPressed: () => Navigator.pop(context, _FactsAction.barcodeResearch),
                icon: const Icon(Icons.manage_search),
                label: const Text('Find product and Nutrition Facts'),
              ),
              const Text('Sends only the barcode to UPCitemdb and checks supported manufacturer labels. Nothing is saved until you review it.'),
            ],
            if (item.catalogTitle.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Product name from website', style: Theme.of(context).textTheme.titleSmall),
              SelectableText(item.catalogTitle),
            ],
            const SizedBox(height: 12),
            Text('Manufacturer source', style: Theme.of(context).textTheme.titleMedium),
            if (parent != null) Text('Parent company: ${parent.parent}'),
            if (officialSearch != null)
              TextButton.icon(
                onPressed: () => PantryManufacturerLinks.openOrShow(context, officialSearch),
                icon: const Icon(Icons.search),
                label: const Text('Search official product labels'),
              ),
            if (page != null) ...[
              TextButton.icon(
                onPressed: () => PantryManufacturerLinks.openOrShow(context, page),
                icon: const Icon(Icons.open_in_new),
                label: Text('Open product page (${page.host})'),
              ),
              const Text('Check website information against the exact package.'),
            ],
            TextButton(
              onPressed: () => Navigator.pop(context, _FactsAction.editLink),
              child: Text(page == null ? 'Find or add manufacturer page' : 'Edit manufacturer link'),
            ),
            if (canImport && item.id != null)
              TextButton.icon(
                onPressed: () => Navigator.pop(context, _FactsAction.importWebsite),
                icon: const Icon(Icons.download_outlined),
                label: Text(item.manufacturerLabel.isEmpty ? 'Import website label' : 'Review updated website label'),
              ),
            if (referenceNutrition?.isNotEmpty == true ||
                referenceIngredients?.isNotEmpty == true)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Manufacturer label (reference only)'),
                subtitle: const Text('Your package text takes priority.'),
                children: [
                  if (referenceNutrition case final text? when text.isNotEmpty) ...[
                    const Text('Nutrition Facts from manufacturer website'),
                    PantryNutritionFacts(text: text, showTitle: false),
                  ],
                  if (referenceIngredients case final text? when text.isNotEmpty) ...[
                    const Text('Ingredients from manufacturer website'),
                    SelectableText(text),
                  ],
                ],
              ),
            const SizedBox(height: 12),
            Text('Allergens & sensitivities', style: Theme.of(context).textTheme.titleMedium),
            if (watched.isEmpty)
              const Text('No household watch selections.'),
            _PantryAllergenIcons(item: item, watched: watched),
            if (label[PantryLabelField.claims] case final claims?) ...[
              const SizedBox(height: 8),
              Text(PantryLabelField.claims.title, style: Theme.of(context).textTheme.titleSmall),
              SelectableText(claims),
            ],
            if (website[PantryLabelField.claims] case final websiteClaims?) ...[
              const SizedBox(height: 8),
              Text('Claims and warnings from manufacturer website', style: Theme.of(context).textTheme.titleSmall),
              SelectableText(websiteClaims),
            ],
            if (item.webReviewPending)
              TextButton(
                onPressed: () => Navigator.pop(context, _FactsAction.reviewWebsite),
                child: const Text('Compare website details with package'),
              ),
          ],
        )),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ),
    );
    if (!mounted) return;
    if (action == _FactsAction.editLink) {
      await _edit(item: item, openManufacturer: true);
    } else if (action == _FactsAction.barcodeResearch) {
      await _researchBarcode(item);
    } else if (action == _FactsAction.reviewWebsite) {
      await _reviewWeb(item);
    } else if (action == _FactsAction.importWebsite) {
      final reviewed = await showDialog<Map<PantryLabelField, String>>(
        context: context,
        builder: (_) => PantryManufacturerImportDialog(item: item),
      );
      if (!mounted || reviewed == null || item.id == null) return;
      try {
        final db = await PantryStore.open(householdId: widget.householdId);
        db.saveManufacturerLabel(item.id!, item.manufacturerUrl, reviewed);
        await _load();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Manufacturer label saved. Package fields take priority when available.')),
          );
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save the manufacturer label. Existing label text was not changed.')),
          );
        }
      }
    }
  }

  Future<void> _reviewWeb(PantryItem item) async {
    final accepted = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Compare website details with package'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.name, style: Theme.of(context).textTheme.titleMedium),
          if (item.packageSize.isNotEmpty) Text('Container size: ${item.packageSize}'),
          if (item.barcode case final barcode?) Text('Barcode: $barcode'),
          if (item.catalogTitle.isNotEmpty) Text('Website product name: ${item.catalogTitle}'),
          if (PantryManufacturerSource.productPage(item.manufacturerUrl) case final page?)
            TextButton(onPressed: () => PantryManufacturerLinks.openOrShow(context, page),
                child: Text('Open website: ${page.host}')),
          for (final field in PantryLabelField.values)
            if (item.manufacturerLabel[field] case final website?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(field.title, style: Theme.of(context).textTheme.titleSmall),
                    const Text('Website'),
                    SelectableText(website),
                    const Text('Package'),
                    SelectableText(item.printedLabel[field] ?? 'Compare with the physical package.'),
                  ],
                ),
              ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Review later')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm comparison')),
      ],
    ));
    if (!mounted || accepted != true) return;
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      db.confirmWebReview(item);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not confirm the comparison. Open the item and try again.')),
        );
      }
    }
  }

  Future<void> _researchBarcode(PantryItem item) async {
    final id = item.id;
    final barcode = item.barcode;
    if (id == null || barcode == null || pantryBarcodeKey(barcode) == null) return;
    final reviewed = await showDialog<ReviewedBarcodeDetails>(
      context: context,
      builder: (_) => PantryBarcodeResearchDialog(item: item),
    );
    if (!mounted || reviewed == null) return;
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      db.saveReviewedBarcodeDetails(
        id,
        barcode: barcode,
        existingLink: item.manufacturerUrl,
        catalogTitle: reviewed.catalogTitle,
        manufacturer: reviewed.manufacturer,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Reviewed online details saved separately from the package scan.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the lookup results. Existing details were kept.')),
        );
      }
    }
  }

  void _toggleItem(int id) => setState(() {
    if (!_selected.add(id)) _selected.remove(id);
  });

  Future<void> _organize(_Group field) async {
    final ids = Set<int>.of(_selected);
    final location = field == _Group.location;
    final label = location ? 'Location' : 'Category';
    final locations = location
        ? _items.map((item) => item.location)
            .where((value) => value.isNotEmpty).toSet().toList()
        : <String>[];
    locations.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final suggested = _items.where((item) => item.category.isEmpty)
        .map((item) => suggestPantryCategory(item.name));
    final categories = {
      for (final category in suggested)
        if (category.isNotEmpty) category.toLowerCase(): category,
      for (final category in _categories) category.toLowerCase(): category,
    }.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    var value = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, setDialogState) {
        return AlertDialog(
          title: Text('Change ${label.toLowerCase()} for ${ids.length} selected'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                decoration: InputDecoration(
                  labelText: label,
                  suffixIcon: !location && categories.isNotEmpty
                      ? _CategoryPicker(categories: categories,
                          onSelected: (category) => Navigator.pop(context, category))
                      : null,
                ),
                maxLength: location ? 80 : 60,
                textCapitalization: TextCapitalization.words,
                onChanged: (text) => setDialogState(() => value = text.trim()),
              ),
              if (locations.isNotEmpty)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final option in locations.take(8))
                      ActionChip(
                        label: Text(option),
                        onPressed: () => Navigator.pop(context, option),
                      ),
                  ],
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: value.isEmpty ? null : () => Navigator.pop(context, value),
              child: const Text('Apply'),
            ),
          ],
        );
      }),
    );
    if (!mounted || result == null) return;
    setState(() => _removing = true);
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      db.organize(ids, location: location ? result : null, category: location ? null : result);
      if (mounted) {
        setState(() => _group = field);
        await _load();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update the selected pantry items.')),
        );
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed) {
      return Column(children: [
        const Text('Could not open the local pantry. Existing data was not changed.'),
        TextButton(onPressed: _load, child: const Text('Retry')),
      ]);
    }
    final now = DateTime.now();
    final watched = DietaryScope.selection(context);
    final visible = _items.where((item) {
      if (widget.reviewOnly && !item.webReviewPending) return false;
      if (!item.matches(_query)) return false;
      return switch (_filter) {
        _Filter.all => true,
        _Filter.soon => item.expiryOn(now) == PantryExpiry.soon,
        _Filter.expired => item.expiryOn(now) == PantryExpiry.past,
        _Filter.empty => item.quantity == 0,
      };
    }).toList();
    if (_filter == _Filter.soon || _filter == _Filter.expired) {
      visible.sort((a, b) => a.expiry!.compareTo(b.expiry!));
    }
    final groups = <String, List<PantryItem>>{};
    for (final item in visible) {
      final label = switch (_group) {
        _Group.none => '',
        _Group.category => item.category.isEmpty ? suggestPantryCategory(item.name) : item.category,
        _Group.location => item.location,
      };
      groups.putIfAbsent(label, () => []).add(item);
    }
    final headings = groups.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final brands = _brands;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!widget.reviewOnly) ...[
        FilledButton.icon(onPressed: _removing || _selecting ? null : _addItem,
            icon: const Icon(Icons.qr_code_scanner), label: const Text('Add pantry item')),
        Wrap(alignment: WrapAlignment.center, children: [
          TextButton(onPressed: _removing || _selecting ? null : () => _edit(),
              child: const Text('Enter item manually')),
          TextButton(onPressed: _removing || _selecting ? null : () => _findByBarcode(),
              child: const Text('Find or add by barcode')),
        ]),
        const SizedBox(height: 12),
        TextField(onChanged: (value) => setState(() => _query = value),
            decoration: const InputDecoration(labelText: 'Search pantry', prefixIcon: Icon(Icons.search))),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final (key, label) in [
            (_Filter.all, 'All items'), (_Filter.soon, 'Soon to expire'),
            (_Filter.expired, 'Past expiration'), (_Filter.empty, 'Out of stock'),
          ])
            ChoiceChip(label: Text(label), selected: _filter == key,
                onSelected: (_) => setState(() => _filter = key)),
        ]),
        DropdownButton<_Group>(
          value: _group, isExpanded: true,
          onChanged: (value) {
            if (value != null) setState(() => _group = value);
          },
          items: const [
            DropdownMenuItem(value: _Group.none, child: Text('Group by: None')),
            DropdownMenuItem(value: _Group.category, child: Text('Group by: Category')),
            DropdownMenuItem(value: _Group.location, child: Text('Group by: Location')),
          ],
        ),
        if (!_selecting && _items.isNotEmpty)
          TextButton.icon(
            onPressed: _removing ? null : () => setState(() => _selecting = true),
            icon: const Icon(Icons.checklist),
            label: const Text('Select items'),
          ),
        if (_selecting) ...[
          Text('${_selected.length} selected', style: Theme.of(context).textTheme.titleSmall),
          Wrap(spacing: 8, children: [
            TextButton(
              onPressed: _removing || visible.isEmpty ? null : () => setState(
                () => _selected.addAll(visible.map((item) => item.id!)),
              ),
              child: const Text('Select visible'),
            ),
            TextButton(
              onPressed: _removing || _selected.isEmpty ? null : () => _organize(_Group.location),
              child: const Text('Change location'),
            ),
            TextButton(
              onPressed: _removing || _selected.isEmpty ? null : () => _organize(_Group.category),
              child: const Text('Change category'),
            ),
            TextButton(
              onPressed: _removing ? null : () => setState(() {
                _selecting = false;
                _selected.clear();
              }),
              child: const Text('Done selecting'),
            ),
          ]),
        ],
      ],
      if (visible.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Text(
          widget.reviewOnly ? 'All website imports have been reviewed.' :
          _items.isEmpty ? 'Your pantry is empty. Add what you have on hand.' : 'No pantry items match.',
        )),
      for (final heading in headings) ...[
        if (_group != _Group.none)
          Padding(padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Text(heading.isNotEmpty ? heading :
                _group == _Group.category ? 'Uncategorized' : 'No location',
                style: Theme.of(context).textTheme.titleMedium)),
        for (final item in groups[heading]!)
          _shelfCard(context, item, watched, now, brands),
      ],
    ]);
  }

  Widget _shelfCard(BuildContext context, PantryItem item, Set<DietaryWatch> watched, DateTime now,
      Set<String> brands) {
    final theme = Theme.of(context);
    final foodType = PantryFoodTypes.of(item, knownBrands: brands);
    final expiry = item.expiryOn(now);
    final red = theme.colorScheme.error;
    final nutrition = item.displayedLabel(PantryLabelField.nutrition);
    final selected = _selected.contains(item.id);
    return Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        onLongPress: _removing || widget.reviewOnly ? null : () => setState(() {
          _selecting = true;
          _selected.add(item.id!);
        }),
        onTap: _removing ? null : () {
          if (_selecting) {
            _toggleItem(item.id!);
          } else if (widget.reviewOnly) {
            _reviewWeb(item);
          } else {
            _edit(item: item);
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_selecting)
              Checkbox(
                value: selected,
                semanticLabel: 'Select ${item.name}',
                onChanged: _removing ? null : (_) => _toggleItem(item.id!),
              ),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.name, style: theme.textTheme.titleMedium?.copyWith(
                color: expiry == PantryExpiry.past ? red : null,
              )),
              if (item.brand.trim().isNotEmpty)
                Text(item.brand.trim(), style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                )),
              if (foodType != null)
                InkWell(
                  key: ValueKey('food-type-${item.id}'),
                  onTap: _removing || _selecting || widget.reviewOnly ? null : () => _editFoodType(item, foodType),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: Text(foodTypeLine(foodType),
                          style: TextStyle(color: theme.colorScheme.primary))),
                      if (!_selecting && !widget.reviewOnly) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.edit_outlined, size: 16, color: theme.colorScheme.primary,
                            semanticLabel: 'Change what ${item.name} counts as'),
                      ],
                    ]),
                  ),
                ),
              if (item.packageSize.isNotEmpty) Text('Container size: ${item.packageSize}'),
              if (_allergensOf(item) case final allergens when allergens.isNotEmpty)
                Text('Allergens: $allergens'),
              Text('On shelf: ${item.displayQuantity}'),
              if (item.quantity == 0) const Row(children: [
                Icon(Icons.remove_shopping_cart_outlined, size: 16),
                SizedBox(width: 4), Flexible(child: Text('Out of stock')),
              ]),
              if (expiry == PantryExpiry.past)
                Text('Past expiration · ${item.expiry}', style: TextStyle(color: red))
              else if (expiry == PantryExpiry.soon)
                Text('Soon to expire · ${item.expiry}')
              else if (item.expiry != null)
                Text('Expiration: ${item.expiry}'),
              if (item.location.isNotEmpty && _group != _Group.location) Text(item.location),
            ])),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 108),
              child: _PantryAllergenIcons(item: item, watched: watched),
            ),
          ]),
        ),
      ),
      if (nutrition != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text([
            nutrition.origin == PantryLabelOrigin.package ? 'Package nutrition' : 'Website nutrition',
            for (final row in PantryNutritionTable.parse(nutrition.text).rows.take(3))
              '${row.nutrient}: ${row.amount}',
          ].join(' · ')),
        ),
      if (!_selecting) Wrap(alignment: WrapAlignment.end, children: [
        if (item.webReviewPending)
          TextButton(onPressed: _removing ? null : () => _reviewWeb(item),
              child: const Text('Compare with package')),
        if (!widget.reviewOnly) ...[
          TextButton(onPressed: _removing ? null : () => _showPackageFacts(item),
              child: const Text('Nutrition Facts')),
          IconButton(tooltip: 'Remove ${item.name}', icon: const Icon(Icons.delete_outline),
              onPressed: _removing ? null : () => _remove(item)),
        ],
      ]),
    ]));
  }
}

class PantryWebReviewHome extends StatefulWidget {
  const PantryWebReviewHome({super.key, required this.householdId});
  final int householdId;

  @override
  State<PantryWebReviewHome> createState() => _PantryWebReviewHomeState();
}

class _PantryWebReviewHomeState extends State<PantryWebReviewHome> {
  late var _count = _load();

  Future<int> _load() async {
    final store = await PantryStore.open(householdId: widget.householdId);
    return store.pendingWebCount();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
    future: _count,
    builder: (context, snapshot) {
      final count = snapshot.data ?? 0;
      if (count == 0) return const SizedBox.shrink();
      return Card(child: ListTile(
        leading: const Icon(Icons.fact_check_outlined),
        title: const Text('Review pantry website imports'),
        subtitle: Text('$count ${count == 1 ? 'item' : 'items'} to compare with the package'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Review website imports')),
            body: SafeArea(child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Pantry(householdId: widget.householdId, reviewOnly: true),
            )),
          )));
          if (mounted) setState(() => _count = _load());
        },
      ));
    },
  );
}

class _PantryAllergenIcons extends StatelessWidget {
  const _PantryAllergenIcons({required this.item, required this.watched});
  final PantryItem item;
  final Set<DietaryWatch> watched;

  bool _warning(DietaryStatus status) => switch (status) {
    DietaryStatus.ingredient || DietaryStatus.advisory || DietaryStatus.conflict => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final websiteClaims = item.manufacturerLabel[PantryLabelField.claims] ?? '';
    final certifications = DietaryCheck.websiteCertifications(websiteClaims);
    final badges = <Widget>[];
    for (final category in DietaryWatch.values) {
      final printed = DietaryCheck.fromLabel(
        category,
        claims: item.printedLabel[PantryLabelField.claims] ?? '',
        ingredients: item.printedLabel[PantryLabelField.ingredients] ?? '',
        nutrition: item.printedLabel[PantryLabelField.nutrition] ?? '',
      );
      final website = DietaryCheck.fromLabel(
        category,
        claims: [
          if (certifications[category] case final certification?) certification,
          websiteClaims,
        ].join('\n'),
        ingredients: item.manufacturerLabel[PantryLabelField.ingredients] ?? '',
        nutrition: item.manufacturerLabel[PantryLabelField.nutrition] ?? '',
      );
      final usePrinted = _warning(printed.status) ||
          (!_warning(website.status) && printed.status != DietaryStatus.unknown &&
              !certifications.containsKey(category));
      final check = usePrinted ? printed : website;
      if (check.status == DietaryStatus.unknown) continue;
      final applies = watched.contains(category);
      final declaredWarning = _warning(DietaryCheck.fromLabel(category, claims: websiteClaims).status);
      final certified = !usePrinted && check.status == DietaryStatus.printedFree &&
          certifications.containsKey(category);
      final flag = _warning(check.status) && (applies || declaredWarning)
          ? DietaryStatus.ingredient
          : check.status == DietaryStatus.printedFree ? DietaryStatus.printedFree : null;
      final detail = certified
          ? '${certifications[category]} · Verified website claim'
          : check.status == DietaryStatus.printedFree
              ? '${category.label}-free claim · ${usePrinted ? 'Package' : 'Website'}'
              : '${check.message} · ${usePrinted ? 'Package' : 'Website'}';
      badges.add(Tooltip(
        message: '$detail${!applies ? ' · Outside household watches' : ''}',
        child: Stack(
          children: [
            DietarySymbol(category: category, status: flag),
            if (certified || flag == DietaryStatus.ingredient)
              Positioned(
                right: 0,
                bottom: 0,
                child: Icon(
                  certified ? Icons.verified : Icons.warning_amber_rounded,
                  size: 15,
                  color: certified ? Theme.of(context).colorScheme.onSurface
                      : Theme.of(context).colorScheme.error,
                ),
              ),
          ],
        ),
      ));
    }
    final otherAllergens = DietaryCheck.otherWebsiteAllergens(websiteClaims);
    if (otherAllergens.isNotEmpty) {
      badges.add(Tooltip(
        message: 'Website allergen warning · ${otherAllergens.join(', ')}',
        child: SizedBox.square(
          dimension: 36,
          child: Icon(Icons.warning_amber_rounded, color: Theme.of(context).colorScheme.error),
        ),
      ));
    }
    return Wrap(spacing: 2, runSpacing: 2, children: badges);
  }
}

class _CategoryPicker extends StatelessWidget {
  const _CategoryPicker({required this.categories, required this.onSelected});
  final List<String> categories;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: 'Choose saved category',
    icon: const Icon(Icons.arrow_drop_down),
    onSelected: onSelected,
    itemBuilder: (_) => [
      for (final category in categories)
        PopupMenuItem(value: category, child: Text(category)),
    ],
  );
}

class _PantryEditor extends StatefulWidget {
  const _PantryEditor({
    required this.item,
    required this.householdId,
    required this.categories,
    this.barcode,
    this.openManufacturer = false,
    this.autoLookup = false,
    this.showFallbacks = false,
  });
  final int householdId;
  final List<String> categories;
  final bool openManufacturer, autoLookup, showFallbacks;
  final String? barcode;
  final PantryItem? item;
  @override
  State<_PantryEditor> createState() => _PantryEditorState();
}

class _PantryEditorState extends State<_PantryEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.item?.name);
  late final _brand = TextEditingController(text: widget.item?.brand);
  late final _quantity = TextEditingController(text: widget.item?.quantity.toString() ?? '1');
  late final _unit = TextEditingController(text: widget.item?.unit);
  late final _barcode = TextEditingController(
    text: widget.item?.barcode ?? widget.barcode,
  );
  late final _location = TextEditingController(text: widget.item?.location);
  late final _packageSize = TextEditingController(text: widget.item?.packageSize);
  late final _category = TextEditingController(text: widget.item == null ? '' :
      widget.item!.category.isEmpty ? suggestPantryCategory(widget.item!.name) : widget.item!.category);
  late var _catalogTitle = widget.item?.catalogTitle ?? '';
  late var _websiteLabel = widget.item?.manufacturerLabel ?? const <PantryLabelField, String>{};
  late var _webReviewPending = widget.item?.webReviewPending ?? false;
  late var _offerFallbacks = widget.showFallbacks;
  bool _categoryEdited = false;
  late final _printed = {
    for (final field in PantryLabelField.values)
      field: TextEditingController(text: widget.item?.printedLabel[field]),
  };
  late String? _expiry = widget.item?.expiry;
  var _saving = false, _lookingUp = false;
  String? _error, _catalogMessage, _lastLookupKey, _labelMessage, _dateMessage;
  var _readingLabel = false;
  late String _manufacturerUrl = widget.item?.manufacturerUrl ?? '';
  late PantryProductIdentity _manufacturerIdentity = PantryManufacturerSource.identity(
    name: widget.item?.name ?? '',
    brand: widget.item?.brand ?? '',
    packageSize: widget.item?.packageSize ?? '',
    barcode: widget.item?.barcode ?? '',
  );

  PantryProductIdentity get _draftIdentity => PantryManufacturerSource.identity(
    name: _name.text,
    brand: _brand.text,
    packageSize: _packageSize.text,
    barcode: _barcode.text,
  );

  @override
  void initState() {
    super.initState();
    if (widget.openManufacturer || widget.autoLookup) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (widget.openManufacturer) {
          _chooseManufacturer();
        } else {
          _lookupProduct(offerFallback: true);
        }
      });
    }
  }

  Future<void> _chooseManufacturer() async {
    if (_saving || _lookingUp || _readingLabel) return;
    final product = _draftIdentity;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => PantryManufacturerDialog(
        product: product,
        initialUrl: _manufacturerUrl,
        initialMatchConfirmed: _manufacturerIdentity == product,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (_manufacturerUrl != result || _manufacturerIdentity != product) {
        _websiteLabel = const {};
        _catalogTitle = '';
        _webReviewPending = false;
      }
      _manufacturerUrl = result;
      _manufacturerIdentity = product;
      _error = null;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _brand.dispose();
    _quantity.dispose();
    _unit.dispose();
    _location.dispose();
    _barcode.dispose();
    _packageSize.dispose();
    _category.dispose();
    for (final controller in _printed.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// The + and − buttons: one package at a time, never below zero.
  void _stepQuantity(int by) {
    final next = ((_parseAmount() ?? 0) + by).clamp(0, 1000000000).toDouble();
    final text = next == next.roundToDouble() ? next.toInt().toString()
        : next.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
    setState(() => _quantity.text = text);
  }

  double? _parseAmount() {
    final text = _quantity.text.trim();
    if (!RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(text)) return null;
    final value = double.tryParse(text);
    if (value == null || !value.isFinite || value > 1000000000) return null;
    return value;
  }

  Future<void> _typeDate({bool startWithCalendar = false}) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => PantryDateInput(
        current: _expiry,
        startWithCalendar: startWithCalendar,
      ),
    );
    if (!mounted || value == null) return;
    setState(() { _expiry = value; _dateMessage = null; });
  }

  Future<void> _scanDate({bool fromGallery = false}) async {
    if (_saving || _lookingUp || _readingLabel) return;
    setState(() {
      _readingLabel = true;
      _dateMessage = null;
    });
    try {
      while (mounted) {
        final capture = await PantryLabelScanner.capture(
          fromGallery: fromGallery, finePrint: true,
        );
        if (!mounted || capture == null) return;
        final result = await showDialog<PantryDateReviewResult>(
          context: context,
          builder: (_) => PantryDateReview(recognized: capture.text, currentDate: _expiry),
        );
        if (!mounted || result == null) return;
        if (result.retry) continue;
        if (result.manual) {
          await _typeDate();
        } else if (result.date != null) {
          setState(() {
            _expiry = result.date;
            _dateMessage = 'Date added to the draft. Save the item to keep it.';
          });
        }
        break;
      }
    } catch (_) {
      if (mounted) {
        setState(() => _dateMessage = 'Couldn’t scan the date. Try a closer photo or pick it manually.');
      }
    } finally {
      if (mounted) setState(() => _readingLabel = false);
    }
  }

  Future<void> _scanPrintedLabel({bool fromGallery = false, PantryPackagePanel? startPanel}) async {
    if (_saving || _lookingUp || _readingLabel) return;
    final panel = startPanel ?? await showDialog<PantryPackagePanel>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Which package panel?'),
        children: [
          for (final panel in PantryPackagePanel.values)
            if (!fromGallery || panel != PantryPackagePanel.wraparound)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, panel),
                child: Text(panel.title),
              ),
        ],
      ),
    );
    if (!mounted || panel == null) return;
    setState(() { _readingLabel = true; _labelMessage = null; });
    try {
      if (panel == PantryPackagePanel.wraparound) {
        final reviewed = await Navigator.of(context).push<Map<PantryLabelField, String>>(
          MaterialPageRoute(builder: (_) => PantryWraparoundScan(
            existingWarnings: _printed[PantryLabelField.claims]!.text,
          )),
        );
        if (!mounted || reviewed == null) return;
        for (final entry in reviewed.entries) {
          _printed[entry.key]!.text = entry.value;
        }
        setState(() => _labelMessage = 'Reviewed ingredients added to the draft. Save the item to keep them.');
        return;
      }
      final nutritionPanel = panel == PantryPackagePanel.nutrition || panel == PantryPackagePanel.nutritionOnly;
      final capture = await PantryLabelScanner.capture(
        context: context,
        alignNutrition: nutritionPanel,
        fromGallery: fromGallery,
        title: switch (panel) {
          PantryPackagePanel.nutritionOnly => 'Read nutrition facts',
          PantryPackagePanel.ingredientsOnly => 'Read ingredients',
          PantryPackagePanel.nutrition => 'Read nutrition and ingredients',
          _ => null,
        },
      );
      if (!mounted || capture == null) return;
      final text = _panelText(panel, capture);
      final canReviewBlank =
          panel == PantryPackagePanel.front ||
          panel == PantryPackagePanel.claimsOnly;
      if ((!canReviewBlank && text.trim().isEmpty) || text.length > 24000) {
        setState(() => _labelMessage = 'Could not read this panel. Try a closer photo or enter the details.');
        return;
      }
      if (panel != PantryPackagePanel.front) {
        final reviewed = await showDialog<Map<PantryLabelField, String>>(
          context: context,
          builder: (context) => PantryPanelReview(panel: panel, recognized: text,
            alignedNutrition: capture.alignedNutrition, votedNutrition: capture.votedNutrition),
        );
        if (!mounted || reviewed == null || reviewed.isEmpty) return;
        var keptAll = true;
        for (final entry in reviewed.entries) {
          if (entry.key == PantryLabelField.claims) {
            keptAll = _addReviewedClaims(entry.value);
          } else {
            _printed[entry.key]!.text = entry.value;
          }
        }
        setState(() => _labelMessage = keptAll
            ? 'Reviewed panel text added. Save the item to keep it.'
            : 'Existing warnings were kept. Review the new text in Printed package details; both scans were too long to combine.');
        return;
      }
      final options = PantryLabelOptions.fromText(text);
      final fields = await showDialog<PantryLabelDetails>(
        context: context, builder: (context) => PantryLabelReview(options: options),
      );
      if (!mounted || fields == null) return;
      if (fields.name?.isNotEmpty == true) {
        _name.text = fields.name!;
        _suggestCategory(_name.text);
      }
      if (fields.brand?.isNotEmpty == true) _brand.text = fields.brand!;
      if (fields.size?.isNotEmpty == true) _packageSize.text = fields.size!;
      final claims = fields.claims;
      final keptAll = claims == null || claims.isEmpty || _addReviewedClaims(claims);
      setState(() => _labelMessage = keptAll
          ? 'Label details added to the draft. Check them before saving.'
          : 'Existing warnings were kept. The new and old claims were too long to combine.');
    } catch (_) {
      if (mounted) {
        setState(() => _labelMessage = fromGallery
            ? 'Could not read the photo. Try another photo or type the details.'
            : 'Could not read the label. Check camera access or type the details.');
      }
    } finally {
      if (mounted) setState(() => _readingLabel = false);
    }
  }

  /// The text to review for [panel]. A live scan that found the ingredient
  /// column uses it, with the statements read beside it, so text printed
  /// next to the list (a nutrition table, a barcode) stays out. The
  /// combined scan keeps the whole text when no nutrition table was voted
  /// or aligned, so the table is still there to review.
  static String _panelText(PantryPackagePanel panel, PantryLabelCapture capture) {
    final column = capture.ingredients;
    final usesColumn = column != null &&
        (panel == PantryPackagePanel.ingredientsOnly ||
            (panel == PantryPackagePanel.nutrition &&
                (capture.votedNutrition != null || capture.alignedNutrition != null)));
    if (!usesColumn) return capture.text;
    return [column, ...capture.statements.where((line) => !column.contains(line))].join('\n');
  }

  bool _addReviewedClaims(String text) {
    final controller = _printed[PantryLabelField.claims]!;
    final merged = PantryPrintedLabel.mergeClaims(controller.text, text);
    if (merged == null) return false;
    controller.text = merged;
    return true;
  }

  Future<void> _lookupProduct({bool offerFallback = false}) async {
    final code = _barcode.text.trim();
    final key = pantryBarcodeKey(code);
    if (_saving || _lookingUp || key == null || key == _lastLookupKey) return;
    setState(() {
      _lookingUp = true;
      _catalogMessage = null;
    });
    try {
      var lookupUnavailable = false;
      PantryProductSuggestion? product;
      var sourceName = 'Open Food Facts';
      var sourceLink = 'https://world.openfoodfacts.org/product/$code';
      try {
        product = await PantryCatalog.lookup(code);
      } on PantryCatalogUnavailable {
        lookupUnavailable = true;
      }
      if (!mounted) return;
      if (product == null && offerFallback) {
        try {
          final fallback = await PantryUpcCatalog.lookup(code);
          if (fallback != null) {
            product = PantryProductSuggestion(name: fallback.title, brand: fallback.brand);
            sourceName = 'UPCitemdb';
            sourceLink = 'https://www.upcitemdb.com/upc/$code';
          }
        } catch (_) {
          lookupUnavailable = true;
        }
      }
      if (!mounted) return;
      var filled = false;
      if (product != null) {
        if (_name.text.trim().isEmpty && product.name.isNotEmpty && product.name.length <= 120) {
          _name.text = product.name;
          _suggestCategory(_name.text);
          filled = true;
        }
        if (_brand.text.trim().isEmpty && product.brand.isNotEmpty) {
          _brand.text = product.brand;
          filled = true;
        }
        if (_packageSize.text.trim().isEmpty && product.packageSize.isNotEmpty) {
          _packageSize.text = product.packageSize;
          filled = true;
        }
      }
      setState(() {
        _lookingUp = false;
        _lastLookupKey = lookupUnavailable && product == null ? null : key;
        _offerFallbacks = product == null && offerFallback;
        if (product != null) {
          _catalogTitle = product.name.isNotEmpty ? product.name : [product.brand, product.packageSize].join(' ').trim();
          _manufacturerUrl = sourceLink;
          _manufacturerIdentity = _draftIdentity;
          _websiteLabel = product.fields;
          _webReviewPending = true;
        }
        _catalogMessage = product == null
            ? lookupUnavailable
                ? 'Online lookup unavailable. Scan the label, use a product link, or retry.'
                : 'No exact barcode match. Scan the front label, import a product page, or enter the details.'
            : filled
                ? 'Suggestions from $sourceName. Check the brand and size against the label before saving.'
                : '$sourceName found a match. Your entered details were kept.';
      });
    } on PantryCatalogUnavailable {
      if (mounted) {
        setState(() {
          _lookingUp = false;
          _offerFallbacks = offerFallback;
        _catalogMessage = 'Online lookup unavailable. Retry, scan the label, or use a product link.';
        });
      }
    }
  }

  void _suggestCategory(String text) {
    if (!_categoryEdited && (widget.item?.category.isEmpty ?? true)) {
      _category.text = suggestPantryCategory(text);
    }
  }

  Future<void> _aiProductLookup() {
    final identity = _draftIdentity;
    final prompt = [
      'Find the public product page for this exact packaged food.',
      'Confirm the brand, package size and barcode. Prefer the manufacturer; give a direct HTTPS URL.',
      'Quote only published ingredient, nutrition and allergen facts or explicit free-from claims. '
          'Do not infer that an allergen is absent or that this product is safe. '
          'Flag mismatches or missing information separately.',
      if (identity.name.isNotEmpty) 'Product: ${identity.name}',
      if (identity.brand.isNotEmpty) 'Brand: ${identity.brand}',
      if (identity.packageSize.isNotEmpty) 'Size: ${identity.packageSize}',
      if (identity.barcode.isNotEmpty) 'Barcode: ${identity.barcode}',
    ].join('\n');
    return openRecipeLookup(context, prompt, product: true);
  }

  Future<void> _importProductPage() async {
    final link = await showDialog<String>(context: context, builder: (_) =>
        _ProductLinkInput(initial: _manufacturerUrl));
    if (!mounted || link == null) return;
    setState(() { _lookingUp = true; _catalogMessage = null; });
    try {
      final result = await PantryManufacturerImport.load(link, expectedBarcode: _barcode.text);
      if (!mounted) return;
      final expected = pantryBarcodeKey(_barcode.text);
      final found = pantryBarcodeKey(result.barcode);
      if ((expected != null && found != null && expected != found) ||
          (result.requiresBarcodeMatch && expected != found)) {
        throw const FormatException('The published barcode does not match this package.');
      }
      if (_name.text.trim().isEmpty) {
        _name.text = result.title;
        _suggestCategory(result.title);
      }
      if (_packageSize.text.trim().isEmpty) _packageSize.text = result.size;
      if (_barcode.text.trim().isEmpty && found != null) _barcode.text = result.barcode;
      setState(() {
        _manufacturerUrl = link;
        _manufacturerIdentity = _draftIdentity;
        _websiteLabel = result.fields;
        _catalogTitle = result.title;
        _webReviewPending = true;
        _catalogMessage = 'Website details added to the draft. Save to add them to the Home review list.';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _catalogMessage = error is FormatException
            ? error.message : 'Could not import this page. Try another product page or scan the label.');
      }
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  Future<void> _save() async {
    if (_saving || _lookingUp || _readingLabel || !_form.currentState!.validate()) return;
    if (_manufacturerUrl.isNotEmpty && _manufacturerIdentity != _draftIdentity &&
        (!_webReviewPending || _manufacturerIdentity.barcode != _draftIdentity.barcode)) {
      setState(() => _error = 'Product details changed. Recheck or remove the manufacturer link before saving.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      db.put(PantryItem(id: widget.item?.id, name: _name.text, quantity: _parseAmount()!,
          unit: _unit.text, location: _location.text, category: _category.text,
          expiry: _expiry, barcode: _barcode.text,
          packageSize: _packageSize.text, brand: _brand.text,
          manufacturerUrl: _manufacturerUrl,
          manufacturerLabel: _websiteLabel, catalogTitle: _catalogTitle,
          webReviewPending: _webReviewPending,
          printedLabel: _printed.map((field, controller) => MapEntry(field, controller.text))));
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() { _saving = false; _error = 'Could not save. Try again.'; });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.item == null ? 'Add pantry item' : 'Edit pantry item'),
    content: SingleChildScrollView(child: Form(
      key: _form,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _saving || _readingLabel || _lookingUp
                    ? null
                    : () => _scanPrintedLabel(),
                icon: const Icon(Icons.document_scanner_outlined),
                label: Text(_readingLabel ? 'Reading label…' : 'Scan package label'),
              ),
              OutlinedButton.icon(
                onPressed: _saving || _readingLabel || _lookingUp
                    ? null
                    : () => _scanPrintedLabel(fromGallery: true),
                icon: const Icon(Icons.photo_outlined),
                label: const Text('Use package photo'),
              ),
            ],
          ),
        if (_labelMessage != null)
          Semantics(liveRegion: true, child: Text(_labelMessage!)),
        if (widget.item == null && widget.barcode != null) ...[
          const Text('Optional: send only the barcode to Open Food Facts to look up product details.'),
          OutlinedButton(
            onPressed: _saving || _lookingUp || _readingLabel ||
                pantryBarcodeKey(_barcode.text) == null ||
                pantryBarcodeKey(_barcode.text) == _lastLookupKey
                ? null : _lookupProduct,
            child: Text(_lookingUp ? 'Looking up…' : 'Look up online'),
          ),
        ],
        if (_catalogMessage != null)
          Semantics(liveRegion: true, child: Text(_catalogMessage!)),
        if (_offerFallbacks)
          Wrap(spacing: 8, children: [
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              TextButton.icon(
                onPressed: _readingLabel ? null : () => _scanPrintedLabel(startPanel: PantryPackagePanel.front),
                icon: const Icon(Icons.document_scanner_outlined),
                label: const Text('Scan front label'),
              ),
            TextButton.icon(
              onPressed: _readingLabel ? null : _importProductPage,
              icon: const Icon(Icons.language),
              label: const Text('Import product page'),
            ),
          ]),
        TextFormField(controller: _name, maxLength: 120, enabled: !_saving,
          onChanged: _suggestCategory,
          decoration: const InputDecoration(labelText: 'Item name'),
          validator: (value) => value == null || value.trim().isEmpty ? 'Enter an item name' : null),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 8), child: IconButton.outlined(
            key: const ValueKey('quantity-minus'),
            tooltip: 'One fewer',
            icon: const Icon(Icons.remove),
            onPressed: _saving || (_parseAmount() ?? 0) <= 0 ? null : () => _stepQuantity(-1),
          )),
          const SizedBox(width: 8),
          Expanded(child: TextFormField(controller: _quantity, enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.center,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Quantity'),
            validator: (_) => _parseAmount() == null ? 'Enter a nonnegative number' : null)),
          const SizedBox(width: 8),
          Padding(padding: const EdgeInsets.only(top: 8), child: IconButton.outlined(
            key: const ValueKey('quantity-plus'),
            tooltip: 'One more',
            icon: const Icon(Icons.add),
            onPressed: _saving ? null : () => _stepQuantity(1),
          )),
        ]),
        TextFormField(controller: _unit, enabled: !_saving, maxLength: 40,
          decoration: const InputDecoration(labelText: 'Unit', hintText: 'e.g. oz, jars')),
        TextFormField(controller: _location, enabled: !_saving, maxLength: 80,
          decoration: const InputDecoration(labelText: 'Storage location', hintText: 'e.g. fridge')),
        TextFormField(controller: _category, enabled: !_saving, maxLength: 60,
          onChanged: (_) => _categoryEdited = true,
          decoration: InputDecoration(
            labelText: 'Category',
            hintText: 'e.g. Spices & seasonings',
            suffixIcon: _saving || widget.categories.isEmpty ? null : _CategoryPicker(
              categories: widget.categories,
              onSelected: (value) {
                _categoryEdited = true;
                _category.text = value;
              },
            ),
          )),
        Wrap(
          spacing: 8,
          children: [
            TextButton(onPressed: _saving || _readingLabel ? null : _typeDate,
              child: Text(_expiry ?? 'Add expiry date')),
            IconButton(
              onPressed: _saving || _readingLabel ? null : () => _typeDate(startWithCalendar: true),
              tooltip: 'Choose or type expiry date',
              icon: const Icon(Icons.calendar_today_outlined),
            ),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              OutlinedButton.icon(
                onPressed: _saving || _readingLabel || _lookingUp ? null : _scanDate,
                icon: const Icon(Icons.document_scanner_outlined),
                label: const Text('Scan date'),
              ),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              IconButton(
                onPressed: _saving || _readingLabel || _lookingUp
                    ? null : () => _scanDate(fromGallery: true),
                tooltip: 'Read date from photo',
                icon: const Icon(Icons.photo_library_outlined),
              ),
            if (_expiry != null)
              TextButton(
                onPressed: _saving || _readingLabel ? null : () => setState(() {
                  _expiry = null;
                  _dateMessage = null;
                }),
                child: const Text('Clear date'),
              ),
          ],
        ),
        if (_dateMessage != null)
          Semantics(liveRegion: true, child: Text(_dateMessage!)),
        TextFormField(controller: _brand, enabled: !_saving, maxLength: 80,
          decoration: const InputDecoration(labelText: 'Brand (optional)')),
        TextFormField(
          controller: _barcode,
          enabled: !_saving && !_lookingUp,
          readOnly: widget.barcode != null,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 14,
          decoration: const InputDecoration(labelText: 'Product barcode (optional)'),
          validator: _barcodeError,
        ),
        TextFormField(controller: _packageSize, enabled: !_saving, maxLength: 80,
          decoration: const InputDecoration(
            labelText: 'Package size (optional)', hintText: 'e.g. 12 oz (340 g)',
            helperText: 'Use the amount printed on the package.',
          )),
        OutlinedButton.icon(
          onPressed: _saving || _lookingUp || _readingLabel ? null : _chooseManufacturer,
          icon: const Icon(Icons.link),
          label: Text(_manufacturerUrl.isEmpty ? 'Find or add manufacturer page' : 'Edit manufacturer link'),
        ),
        if (!_offerFallbacks)
          TextButton.icon(
            onPressed: _saving || _lookingUp || _readingLabel ? null : _importProductPage,
            icon: const Icon(Icons.language),
            label: const Text('Import product page'),
          ),
        TextButton.icon(
          onPressed: _saving || _lookingUp || _readingLabel ? null : _aiProductLookup,
          icon: const Icon(Icons.search),
          label: const Text('Look up product with AI'),
        ),
        if (PantryManufacturerSource.productPage(_manufacturerUrl) case final page?)
          Text('Website source: ${page.host}'),
        ExpansionTile(
          title: const Text('Printed package details'),
          subtitle: const Text('Nutrition, ingredients, claims and directions'),
          children: [
            for (final field in PantryLabelField.values) ...[
              TextFormField(
                controller: _printed[field],
                enabled: !_saving,
                maxLength: PantryPrintedLabel.maxLength,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(labelText: field.title, alignLabelWithHint: true),
              ),
              if (field == PantryLabelField.nutrition)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _printed[field]!,
                  builder: (context, value, _) => PantryNutritionFacts(text: value.text),
                ),
            ],
            PantryLabelReportView.of(_printed),
          ],
        ),

        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ]),
    )),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _saving || _lookingUp || _readingLabel ? null : _save, child: const Text('Save item')),
    ],
  );
}


class _ProductLinkInput extends StatefulWidget {
  const _ProductLinkInput({required this.initial});
  final String initial;

  @override
  State<_ProductLinkInput> createState() => _ProductLinkInputState();
}

class _ProductLinkInputState extends State<_ProductLinkInput> {
  late String _link = widget.initial;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Import product page'),
    content: TextFormField(
      initialValue: _link,
      keyboardType: TextInputType.url,
      decoration: const InputDecoration(labelText: 'Exact product page URL', hintText: 'https://…'),
      onChanged: (value) => setState(() => _link = value),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: PantryManufacturerSource.productPage(_link) == null
            ? null : () => Navigator.pop(context, _link.trim()),
        child: const Text('Read product page'),
      ),
    ],
  );
}

String? _barcodeError(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  return pantryBarcodeKey(value) == null ? 'Check all the digits on the barcode' : null;
}

class _BarcodeInput extends StatefulWidget {
  const _BarcodeInput({this.online = false});
  final bool online;

  @override
  State<_BarcodeInput> createState() => _BarcodeInputState();
}

class _BarcodeInputState extends State<_BarcodeInput> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, (code: _code.text.trim(), scanned: false));
    }
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (context) => const _BarcodeCamera()),
    );
    if (!mounted || code == null || code.isEmpty) return;
    Navigator.pop(context, (code: code, scanned: true));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Look up product barcode'),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.online
                ? 'Checks your pantry, then sends only the barcode to Open Food Facts or UPCitemdb.'
                : 'Typed barcodes search your pantry. Camera scans also check online catalogs.'),
            if (widget.online)
              TextButton(
                onPressed: () => Navigator.pop(context, (code: _BarcodeCamera.manualProduct, scanned: false)),
                child: const Text('Continue without a barcode'),
              ),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              TextButton.icon(
                onPressed: _scan,
                icon: const Icon(Icons.camera_alt_outlined),
                label: const Text('Scan with camera'),
              ),
            TextFormField(
              controller: _code,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.search,
              onFieldSubmitted: (_) => _submit(),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 14,
              decoration: const InputDecoration(labelText: 'Barcode digits'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a barcode' : _barcodeError(value),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _submit, child: const Text('Look up')),
    ],
  );
}

class _BarcodeCamera extends StatefulWidget {
  const _BarcodeCamera();
  static const manualProduct = 'manual-product';

  @override
  State<_BarcodeCamera> createState() => _BarcodeCameraState();
}

class _BarcodeCameraState extends State<_BarcodeCamera> with WidgetsBindingObserver {
  static const _formats = [
    BarcodeFormat.ean8, BarcodeFormat.ean13, BarcodeFormat.upcA, BarcodeFormat.upcE,
    BarcodeFormat.itf,
  ];
  final _camera = MobileScannerController(
    formats: _formats, autoZoom: true, cameraResolution: const Size(1280, 720),
  );
  var _returned = false, _readingPhoto = false;
  bool _readNeedsRetry = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_returned || !_camera.value.hasCameraPermission) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_setCameraRunning(true));
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      unawaited(_setCameraRunning(false));
    }
  }

  Future<void> _setCameraRunning(bool running) async {
    try {
      if (running) {
        await _camera.start();
      } else {
        await _camera.stop();
      }
    } on MobileScannerException {
      // The camera route still offers manual entry if preview cannot restart.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_camera.dispose());
    super.dispose();
  }

  String? _code(BarcodeCapture capture) {
    final codes = <String, String>{};
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || (barcode.format == BarcodeFormat.itf && raw.length != 14)) continue;
      final code = pantryScannedBarcode(raw, compressedUpc: barcode.format == BarcodeFormat.upcE);
      if (code != null) codes[pantryBarcodeKey(code)!] = code;
    }
    return codes.length == 1 ? codes.values.single : null;
  }

  void _detect(BarcodeCapture capture) {
    if (_returned || _readingPhoto || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final code = _code(capture);
    if (code != null) {
      _finish(code);
    } else if (!_readNeedsRetry && capture.barcodes.isNotEmpty) {
      setState(() => _readNeedsRetry = true);
    }
  }

  void _finish(String result) {
    _returned = true;
    Navigator.pop(context, result);
  }

  Future<void> _scanPhoto() async {
    if (_readingPhoto) return;
    setState(() => _readingPhoto = true);
    try {
      final photo = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (!mounted || photo == null) return;
      final result = await _camera.analyzeImage(photo.path, formats: _formats);
      if (!mounted) return;
      final code = result == null ? null : _code(result);
      if (code == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not read one barcode. Enter the digits or scan the package label.'),
        ));
      } else {
        _finish(code);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not read this photo. Try a clearer photo or enter the digits.'),
        ));
      }
    } finally {
      if (mounted && !_returned) setState(() => _readingPhoto = false);
    }
  }

  Future<void> _torch() async {
    try {
      await _camera.toggleTorch();
    } on MobileScannerException {
      // Manual and photo entry are available when the torch cannot be enabled.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan a product barcode'), actions: [
      IconButton(icon: const Icon(Icons.flashlight_on_outlined), tooltip: 'Toggle flashlight',
          onPressed: _readingPhoto ? null : _torch),
    ]),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(child: MobileScanner(
            controller: _camera,
            onDetect: _detect,
            useAppLifecycleState: false,
            tapToFocus: true,
            errorBuilder: (context, error) => const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Camera unavailable. Check camera permission or enter the digits instead.'),
              ),
            ),
          )),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Semantics(liveRegion: true, child: Text(_readNeedsRetry
                ? 'Barcode seen but not accepted. Center one full barcode, or use the digits or package photo.'
                : 'Center one barcode and tap to focus. Online lookup sends only the barcode to the product catalogs.')),
          ),
          Wrap(alignment: WrapAlignment.center, children: [
            TextButton(
              onPressed: _readingPhoto ? null : _scanPhoto,
              child: Text(_readingPhoto ? 'Reading photo…' : 'Read barcode from photo'),
            ),
            TextButton(
              onPressed: _readingPhoto ? null : () => _finish(''),
              child: const Text('Enter digits instead'),
            ),
            TextButton(
              onPressed: _readingPhoto ? null : () => _finish(_BarcodeCamera.manualProduct),
              child: const Text('Continue without barcode'),
            ),
          ]),
        ],
      ),
    ),
  );
}

/// The major allergens a saved item's label names, from the package text
/// or, where the package was not scanned, the manufacturer's.
String _allergensOf(PantryItem item) => _allergenCache[item] ??= _readAllergens(item);

final _allergenCache = Expando<String>('allergens');

String _readAllergens(PantryItem item) {
  String text(PantryLabelField field) {
    final printed = item.printedLabel[field]?.trim() ?? '';
    return printed.isNotEmpty ? printed : (item.manufacturerLabel[field]?.trim() ?? '');
  }

  final report = PantryLabelReport.of(
    ingredients: text(PantryLabelField.ingredients),
    statements: text(PantryLabelField.claims),
  );
  return report.allergens.map((allergen) => allergen.name).join(', ');
}
