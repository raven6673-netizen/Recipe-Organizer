import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'pantry_barcode_research_dialog.dart';
import 'pantry_catalog.dart';
import 'pantry_database.dart';
import 'pantry_date_scan.dart';
import 'dietary_preferences.dart';
import 'dietary_symbols.dart';
import 'dietary_watch.dart';
import 'pantry_label_scan.dart';
import 'pantry_manufacturer_dialog.dart';
import 'pantry_manufacturer_import.dart';
import 'pantry_manufacturer_import_dialog.dart';
import 'pantry_manufacturer_source.dart';
import 'pantry_wraparound_scan.dart';
import 'pantry_nutrition_rows.dart';
import 'pantry_printed_label.dart';

enum _Filter { all, attention, empty }
enum _FactsAction { editLink, importWebsite, barcodeResearch }

class Pantry extends StatefulWidget {
  const Pantry({super.key, this.householdId = 0});
  final int householdId;
  @override
  State<Pantry> createState() => _PantryState();
}

class _PantryState extends State<Pantry> {
  List<PantryItem> _items = [];
  var _loading = true, _failed = false, _removing = false;
  var _query = '';
  var _filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      final result = db.load();
      if (mounted) setState(() { _items = result; _loading = false; _failed = false; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _failed = true; });
    }
  }

  Future<void> _edit({PantryItem? item, String? barcode, bool openManufacturer = false}) async {
    final changed = await showDialog<bool>(context: context,
        builder: (context) => _PantryEditor(
          item: item,
          barcode: barcode,
          openManufacturer: openManufacturer,
          householdId: widget.householdId,
        ));
    if (mounted && changed == true) await _load();
  }

  Future<void> _findByBarcode() async {
    final barcode = await showDialog<String>(
      context: context, builder: (context) => const _BarcodeInput(),
    );
    if (!mounted || barcode == null) return;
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
      await _edit(barcode: barcode);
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
    final canImport = PantryManufacturerImport.supportedPage(item.manufacturerUrl) != null;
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
              Text('Product name from UPCitemdb', style: Theme.of(context).textTheme.titleSmall),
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
              if (canImport)
                const Text('Check website information against the exact package.')
              else
                const Text('Link saved for reference only. Direct import supports Campbell’s, PepsiCo SmartLabel, and selected Kikkoman pages.'),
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
              const Text('No household watch selections.')
            else
              DietaryBadges(checks: _labelChecks(watched, label)),
            const Text('Based on saved package text only. Recheck the current package before relying on it.'),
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
            if (website.isNotEmpty) _ManufacturerDietaryEvidence(item: item, watched: watched),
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
      if (!item.matches(_query)) return false;
      return switch (_filter) {
        _Filter.all => true,
        _Filter.attention => item.expiryOn(now) == PantryExpiry.soon || item.expiryOn(now) == PantryExpiry.past,
        _Filter.empty => item.quantity == 0,
      };
    }).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FilledButton.icon(onPressed: _removing ? null : () => _edit(),
          icon: const Icon(Icons.add), label: const Text('Add pantry item')),
      OutlinedButton.icon(
        onPressed: _removing ? null : _findByBarcode,
        icon: const Icon(Icons.qr_code_scanner),
        label: const Text('Find or add by barcode'),
      ),
      const SizedBox(height: 12),
      TextField(onChanged: (value) => setState(() => _query = value),
          decoration: const InputDecoration(labelText: 'Search pantry', prefixIcon: Icon(Icons.search))),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final (key, label) in [( _Filter.all, 'All items'), (_Filter.attention, 'Expiry attention'), (_Filter.empty, 'Out of stock')])
          ChoiceChip(label: Text(label), selected: _filter == key,
              onSelected: (_) => setState(() => _filter = key)),
      ]),
      if (visible.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Text(
          _items.isEmpty ? 'Your pantry is empty. Add what you have on hand.' : 'No pantry items match.',
        )),
      for (final item in visible)
        Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ListTile(
          onTap: _removing ? null : () => _edit(item: item),
          title: Text(item.name),
          subtitle: Text([
            item.displayQuantity,
            if (item.brand.isNotEmpty) 'Brand: ${item.brand}',
            if (item.packageSize.isNotEmpty) 'Pack: ${item.packageSize}',
            if (item.printedLabel.isNotEmpty) 'Package details saved',
            if (item.location.isNotEmpty) item.location,
            if (item.expiry != null) switch (item.expiryOn(now)) {
              PantryExpiry.past => 'Past date: ${item.expiry}',
              PantryExpiry.soon => 'Date approaching: ${item.expiry}',
              _ => 'Date: ${item.expiry}',
            },
          ].join(' • ')),
          trailing: IconButton(tooltip: 'Remove ${item.name}', icon: const Icon(Icons.delete_outline),
              onPressed: _removing ? null : () => _remove(item)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              DietaryBadges(checks: _labelChecks(watched, item.printedLabel)),
              _ManufacturerDietaryEvidence(item: item, watched: watched),
              TextButton.icon(
                onPressed: _removing ? null : () => _showPackageFacts(item),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Nutrition Facts'),
              ),
            ]),
          ),
        ])),
    ]);
  }
}

Iterable<DietaryCheck> _labelChecks(
  Set<DietaryWatch> watched, Map<PantryLabelField, String> label,
) => [
  for (final watch in watched)
    DietaryCheck.fromLabel(
      watch,
      claims: label[PantryLabelField.claims] ?? '',
      ingredients: label[PantryLabelField.ingredients] ?? '',
      nutrition: label[PantryLabelField.nutrition] ?? '',
    ),
];

// Website evidence is supplementary. Only the reviewed printed label
// supplies the green free-from badge.
class _ManufacturerDietaryEvidence extends StatelessWidget {
  const _ManufacturerDietaryEvidence({required this.item, required this.watched});

  final PantryItem item;
  final Set<DietaryWatch> watched;

  @override
  Widget build(BuildContext context) {
    if (item.manufacturerLabel.isEmpty) {
      return const SizedBox.shrink();
    }
    final websiteChecks = _labelChecks(watched, item.manufacturerLabel);
    final packageGluten = _labelChecks(
      {DietaryWatch.gluten}, item.printedLabel,
    ).single.status;
    final websiteGlutenFree =
        packageGluten == DietaryStatus.unknown &&
        websiteChecks.any((check) =>
            check.category == DietaryWatch.gluten &&
            check.status == DietaryStatus.printedFree);
    final warnings = websiteChecks.where((check) => switch (check.status) {
          DietaryStatus.ingredient ||
          DietaryStatus.conflict ||
          DietaryStatus.advisory => true,
          _ => false,
        })
        .toList();
    if (warnings.isEmpty && !websiteGlutenFree) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (websiteGlutenFree)
            const Text('Gluten-free per manufacturer website (check package)'),
          if (warnings.isNotEmpty) ...[
            const Text('Manufacturer website flags (check package)'),
            DietaryBadges(checks: warnings),
          ],
        ],
      ),
    );
  }
}

class _PantryEditor extends StatefulWidget {
  const _PantryEditor({
    required this.item,
    required this.householdId,
    this.barcode,
    this.openManufacturer = false,
  });
  final int householdId;
  final bool openManufacturer;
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
    if (widget.openManufacturer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _chooseManufacturer();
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
    for (final controller in _printed.values) {
      controller.dispose();
    }
    super.dispose();
  }

  double? _parseAmount() {
    final text = _quantity.text.trim();
    if (!RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(text)) return null;
    final value = double.tryParse(text);
    if (value == null || !value.isFinite || value > 1000000000) return null;
    return value;
  }

  Future<void> _date() async {
    final current = DateTime.now();
    final date = await showDatePicker(context: context,
        initialDate: DateTime.tryParse(_expiry ?? '') ?? current,
        firstDate: DateTime(1900), lastDate: DateTime(2200, 12, 31));
    if (mounted && date != null) {
      setState(() {
        _expiry = PantryItem.dateKey(date);
        _dateMessage = null;
      });
    }
  }

  Future<void> _scanDate() async {
    if (_saving || _lookingUp || _readingLabel) return;
    setState(() {
      _readingLabel = true;
      _dateMessage = null;
    });
    try {
      final capture = await PantryLabelScanner.capture();
      if (!mounted || capture == null) return;
      final result = await showDialog<PantryDateReviewResult>(
        context: context,
        builder: (_) => PantryDateReview(recognized: capture.text, currentDate: _expiry),
      );
      if (!mounted || result == null) return;
      if (result.manual) {
        await _date();
      } else if (result.date != null) {
        setState(() {
          _expiry = result.date;
          _dateMessage = 'Date added to the draft. Save the item to keep it.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _dateMessage = 'Couldn’t scan the date. Try a closer photo or pick it manually.');
      }
    } finally {
      if (mounted) setState(() => _readingLabel = false);
    }
  }

  Future<void> _scanPrintedLabel({bool fromGallery = false}) async {
    if (_saving || _lookingUp || _readingLabel) return;
    final panel = await showDialog<PantryPackagePanel>(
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
      final capture = await PantryLabelScanner.capture(
        alignNutrition: panel == PantryPackagePanel.nutrition,
        fromGallery: fromGallery,
      );
      if (!mounted || capture == null) return;
      final text = capture.text;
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
            alignedNutrition: capture.alignedNutrition),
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
      if (fields.name?.isNotEmpty == true) _name.text = fields.name!;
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

  bool _addReviewedClaims(String text) {
    final controller = _printed[PantryLabelField.claims]!;
    final merged = PantryPrintedLabel.mergeClaims(controller.text, text);
    if (merged == null) return false;
    controller.text = merged;
    return true;
  }

  Future<void> _lookupProduct() async {
    final code = _barcode.text.trim();
    final key = pantryBarcodeKey(code);
    if (_saving || _lookingUp || key == null || key == _lastLookupKey) return;
    setState(() {
      _lookingUp = true;
      _catalogMessage = null;
    });
    try {
      final product = await PantryCatalog.lookup(code);
      if (!mounted) return;
      var filled = false;
      if (product != null) {
        if (_name.text.trim().isEmpty && product.name.isNotEmpty) {
          _name.text = product.name;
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
        _lastLookupKey = key;
        _catalogMessage = product == null
            ? 'No match in Open Food Facts. You can still enter it manually.'
            : filled
                ? 'Suggestions from Open Food Facts. Check the brand and size against the label before saving.'
                : 'Open Food Facts found a match. Your entered details were kept.';
      });
    } on PantryCatalogUnavailable {
      if (mounted) {
        setState(() {
          _lookingUp = false;
          _catalogMessage = 'Online lookup unavailable. Retry or enter the details manually.';
        });
      }
    }
  }

  Future<void> _save() async {
    if (_saving || _lookingUp || _readingLabel || !_form.currentState!.validate()) return;
    if (_manufacturerUrl.isNotEmpty && _manufacturerIdentity != _draftIdentity) {
      setState(() => _error = 'Product details changed. Recheck or remove the manufacturer link before saving.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final db = await PantryStore.open(householdId: widget.householdId);
      db.put(PantryItem(id: widget.item?.id, name: _name.text, quantity: _parseAmount()!,
          unit: _unit.text, location: _location.text, expiry: _expiry, barcode: _barcode.text,
          packageSize: _packageSize.text, brand: _brand.text,
          manufacturerUrl: _manufacturerUrl,
          manufacturerLabel: _manufacturerUrl == widget.item?.manufacturerUrl
              ? widget.item?.manufacturerLabel ?? const {} : const {},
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
          if (_catalogMessage != null)
            Semantics(liveRegion: true, child: Text(_catalogMessage!)),
        ],
        TextFormField(controller: _name, maxLength: 120, enabled: !_saving,
          decoration: const InputDecoration(labelText: 'Item name'),
          validator: (value) => value == null || value.trim().isEmpty ? 'Enter an item name' : null),
        TextFormField(controller: _quantity, enabled: !_saving, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Quantity'),
          validator: (_) => _parseAmount() == null ? 'Enter a nonnegative number' : null),
        TextFormField(controller: _unit, enabled: !_saving, maxLength: 40,
          decoration: const InputDecoration(labelText: 'Unit', hintText: 'e.g. oz, jars')),
        TextFormField(controller: _location, enabled: !_saving, maxLength: 80,
          decoration: const InputDecoration(labelText: 'Storage location', hintText: 'e.g. fridge')),
        Wrap(
          spacing: 8,
          children: [
            TextButton(onPressed: _saving || _readingLabel ? null : _date,
              child: Text(_expiry ?? 'Add expiry date')),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              OutlinedButton.icon(
                onPressed: _saving || _readingLabel || _lookingUp ? null : _scanDate,
                icon: const Icon(Icons.document_scanner_outlined),
                label: const Text('Scan date'),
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
        if (PantryManufacturerSource.productPage(_manufacturerUrl) case final page?)
          Text('Manufacturer link: ${page.host}'),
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


String? _barcodeError(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  return pantryBarcodeKey(value) == null ? 'Check all the digits on the barcode' : null;
}

class _BarcodeInput extends StatefulWidget {
  const _BarcodeInput();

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
    if (_form.currentState!.validate()) Navigator.pop(context, _code.text.trim());
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (context) => const _BarcodeCamera()),
    );
    if (mounted && code != null) _code.text = code;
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
            const Text('Searches your pantry only. If there’s no match, you can name the item and save it.'),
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

  @override
  State<_BarcodeCamera> createState() => _BarcodeCameraState();
}

class _BarcodeCameraState extends State<_BarcodeCamera> with WidgetsBindingObserver {
  final _camera = MobileScannerController(
    formats: const [BarcodeFormat.ean8, BarcodeFormat.ean13, BarcodeFormat.upcA],
  );
  var _returned = false;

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

  void _detect(BarcodeCapture capture) {
    if (_returned || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    for (final barcode in capture.barcodes) {
      final code = barcode.rawValue;
      if (code != null && pantryBarcodeKey(code) != null) {
        _returned = true;
        Navigator.pop(context, code);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan a product barcode')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(child: MobileScanner(
            controller: _camera,
            onDetect: _detect,
            errorBuilder: (context, error) => const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Camera unavailable. Check camera permission or enter the digits instead.'),
              ),
            ),
          )),
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Center a UPC-A, EAN-8 or EAN-13 barcode in the camera.'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Enter digits instead'),
          ),
        ],
      ),
    ),
  );
}
