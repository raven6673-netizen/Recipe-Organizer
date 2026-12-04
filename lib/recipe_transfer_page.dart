import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart' show FilePicker;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'local_households.dart';
import 'recipe_transfer.dart';

class RecipeTransferIO {
  const RecipeTransferIO({
    this.fileName = RecipeTransferFile.fileName, this.maxBytes = RecipeTransferFile.maxBytes,
  });

  final String fileName;
  final int maxBytes;

  Future<Uint8List?> open() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Recipe transfer JSON', extensions: ['json'],
        mimeTypes: ['application/json', 'text/plain', 'application/octet-stream']),
    ]);
    if (file == null) return null;
    return RecipeTransferFile.readBounded(file.openRead(), limit: maxBytes);
  }

  Future<bool> save(Uint8List bytes) async {
    final name = fileName;
    if (Platform.isAndroid) {
      // Android's document picker writes only to the location the user chooses.
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Save recipe transfer file',
        fileName: name,
        bytes: bytes,
      );
      return saved != null;
    }
    final location = await getSaveLocation(suggestedName: name);
    if (location == null) return false;
    await XFile.fromData(bytes, mimeType: 'application/json', name: name)
        .saveTo(location.path);
    return true;
  }
}

class RecipeTransferPage extends StatelessWidget {
  const RecipeTransferPage({
    super.key, required this.households, this.store, this.files = const RecipeTransferIO(),
  });

  final LocalHouseholds households;
  final RecipeTransferStore? store;
  final RecipeTransferIO files;

  @override
  Widget build(BuildContext context) {
    final service = store ?? RecipeTransferStore(households);
    return HouseholdTransferPage<TransferRecipe>(
      households: households,
      files: files,
      copy: const (
        title: 'Recipe transfer files',
        intro: 'Move recipes between devices using a text-only file. The app does not upload it. Anyone with the file can read it.',
        entries: 'recipes',
        fileNoun: 'recipe transfer file',
        exportNote: 'Only the titles, ingredients, and steps shown here go in the file. Photos, PDFs, notes, timings, and household settings are excluded.',
        importNote: 'Recipes in this file are unverified. Import adds only these titles, ingredients, and steps and never replaces an existing recipe.',
        importAction: 'Import these recipes',
      ),
      maxEntries: RecipeTransferFile.maxRecipes,
      catalog: (profile) async {
        final result = await service.catalog(profile);
        return (
          items: [for (final item in result.recipes) (id: item.id, value: item.recipe)],
          unavailable: result.unavailable,
        );
      },
      encode: (profile, items) => service.prepareExport(profile, [
        for (final item in items) (id: item.id, recipe: item.value),
      ]),
      decode: RecipeTransferFile.decode,
      apply: service.importReviewed,
      itemTitle: (recipe) => recipe.title,
      fields: (recipe) => [
        const Text('Ingredients'),
        for (final line in recipe.ingredients) Text(line),
        const Text('Steps'),
        for (final line in recipe.steps) Text(line),
      ],
    );
  }
}

typedef TransferChoice<T> = ({String id, T value});
typedef TransferViewCatalog<T> = ({List<TransferChoice<T>> items, int unavailable});

typedef TransferLabels = ({
  String title, String intro, String entries, String fileNoun,
  String exportNote, String importNote, String importAction,
});

class HouseholdTransferPage<T> extends StatefulWidget {
  const HouseholdTransferPage({
    super.key, required this.households, required this.files,
    required this.copy, required this.maxEntries,
    required this.catalog, required this.encode, required this.decode,
    required this.apply, required this.itemTitle, required this.fields,
  });

  final LocalHouseholds households;
  final RecipeTransferIO files;
  final TransferLabels copy;
  final int maxEntries;
  final Future<TransferViewCatalog<T>> Function(LocalHousehold) catalog;
  final Future<Uint8List> Function(LocalHousehold, List<TransferChoice<T>>) encode;
  final List<T> Function(Uint8List) decode;
  final Future<({int added, int skipped})> Function(LocalHousehold, Uint8List) apply;
  final String Function(T) itemTitle;
  final List<Widget> Function(T) fields;

  @override
  State<HouseholdTransferPage<T>> createState() => _HouseholdTransferPageState<T>();
}

class _HouseholdTransferPageState<T> extends State<HouseholdTransferPage<T>> {
  late final _household = widget.households.active;
  Future<TransferViewCatalog<T>>? _catalog;
  final _selected = <String>{};
  String? _status;
  bool _busy = false;

  void _load() => setState(() {
    _selected.clear();
    _status = null;
    _catalog = widget.catalog(_household);
  });

  Future<bool> _review(List<T> entries, {required bool importing}) async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => _TransferReview<T>(
          items: entries, importing: importing, household: _household.name,
          itemTitle: widget.itemTitle, fields: widget.fields,
          copy: widget.copy,
        ),
      )) == true;

  Future<void> _export(List<TransferChoice<T>> catalog) async {
    if (_busy || _selected.isEmpty) return;
    final reviewed = catalog.where((value) => _selected.contains(value.id)).toList();
    final approved = await _review(reviewed.map((item) => item.value).toList(), importing: false);
    if (!mounted || !approved) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final file = await widget.encode(_household, reviewed);
      if (!mounted) return;
      final saved = await widget.files.save(file);
      if (mounted && saved) {
        setState(() {
          _selected.clear();
          _status = 'Transfer file saved.';
        });
      }
    } on FormatException {
      if (mounted) setState(() => _status = 'File too large. Select fewer ${widget.copy.entries}.');
    } catch (_) {
      if (mounted) setState(() => _status = 'File not saved. Reload the list and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final bytes = await widget.files.open();
      if (!mounted || bytes == null) return;
      final reviewed = Uint8List.fromList(bytes);
      final entries = widget.decode(reviewed);
      final approved = await _review(entries, importing: true);
      if (!mounted || !approved) return;
      final result = await widget.apply(_household, reviewed);
      if (!mounted) return;
      setState(() {
        _status = 'Added ${result.added}. Skipped ${result.skipped} already present or previously imported.';
        _selected.clear();
        if (_catalog != null) _catalog = widget.catalog(_household);
      });
    } on FormatException {
      if (mounted) {
        setState(() => _status =
            'This file has the wrong format or exceeds the size limit. Nothing was imported.');
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'Nothing was imported. Try reopening the file.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text(widget.copy.title)),
      body: FutureBuilder<TransferViewCatalog<T>>(
        future: _catalog,
        builder: (context, snapshot) {
          final catalog = snapshot.data;
          final entries = catalog?.items ?? <TransferChoice<T>>[];
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Active household: ${_household.name}'),
              Text(widget.copy.intro),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy ? null : _import,
                child: Text('Open ${widget.copy.fileNoun}'),
              ),
              if (_catalog == null)
                FilledButton(
                  onPressed: _busy ? null : _load,
                  child: Text('Choose ${widget.copy.entries} to export'),
                )
              else if (snapshot.connectionState != ConnectionState.done)
                const LinearProgressIndicator()
              else if (snapshot.hasError)
                TextButton(onPressed: _busy ? null : _load, child: const Text('Retry reading records'))
              else if (catalog != null) ...[
                if (catalog.unavailable != 0)
                  Text('${catalog.unavailable} ${widget.copy.entries} could not be included in a transfer file.'),
                if (entries.isEmpty) Text('No ${widget.copy.entries} available to export.'),
                if (entries.isNotEmpty) ...[
                  Text('${_selected.length} selected. Choose up to ${widget.maxEntries}.'),
                  for (final item in entries)
                    CheckboxListTile(
                      key: ValueKey(item.id),
                      title: Text(widget.itemTitle(item.value)),
                      value: _selected.contains(item.id),
                      onChanged: _busy || (_selected.length >= widget.maxEntries &&
                          !_selected.contains(item.id))
                          ? null : (checked) => setState(() {
                            if (checked == true) {
                              _selected.add(item.id);
                            } else {
                              _selected.remove(item.id);
                            }
                          }),
                    ),
                  FilledButton(
                    onPressed: _busy || _selected.isEmpty ? null : () => _export(entries),
                    child: const Text('Review export'),
                  ),
                  TextButton(onPressed: _busy ? null : _load, child: const Text('Reload records')),
                ],
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_status case final status?)
                Semantics(liveRegion: true, child: Text(status)),
            ],
          );
        },
      ),
    ),
  );
}

class _TransferReview<T> extends StatelessWidget {
  const _TransferReview({
    required this.items, required this.importing, required this.household,
    required this.itemTitle, required this.fields, required this.copy,
  });

  final List<T> items;
  final bool importing;
  final String household;
  final String Function(T) itemTitle;
  final List<Widget> Function(T) fields;
  final TransferLabels copy;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(importing ? 'Review import' : 'Review ${copy.fileNoun}')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(importing ? 'Import to: $household' : 'Export from: $household'),
        Text(importing ? copy.importNote : copy.exportNote),
        for (final item in items)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(itemTitle(item), style: Theme.of(context).textTheme.titleMedium),
                  ...fields(item),
                ],
              ),
            ),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(importing ? copy.importAction : 'Save ${copy.fileNoun}'),
        ),
      ],
    ),
  );
}
