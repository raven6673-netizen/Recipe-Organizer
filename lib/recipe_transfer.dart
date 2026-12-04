import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'cookbook.dart';
import 'household_sync_client.dart';
import 'local_households.dart';
import 'recipe_database.dart';

class TransferRecipe {
  TransferRecipe._(this._value);
  final SyncValue _value;

  factory TransferRecipe.parse(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected a recipe object.');
    }
    final checked = SyncValue.parse(SyncKind.recipe, value).payload!;
    // Keep order deterministic for duplicate detection, even with rearranged JSON.
    return TransferRecipe._(SyncValue.parse(SyncKind.recipe, {
      'title': checked['title'],
      'ingredients': checked['ingredients'],
      'steps': checked['steps'],
    }));
  }

  Map<String, Object?> get fields => _value.payload!;
  String get title => fields['title']! as String;
  List<String> get ingredients => List<String>.from(fields['ingredients']! as List);
  List<String> get steps => List<String>.from(fields['steps']! as List);
  late final String fingerprint = sha256.convert(utf8.encode(_value.json!)).toString();

  Recipe newLocalCopy() => Recipe(
    id: 'recipe-transfer-v1:$fingerprint', title: title,
    ingredients: ingredients, steps: steps,
  );
}

class RecipeTransferFile {
  static const kind = 'recipe-organizer-recipe-transfer';
  static const maxBytes = 1024 * 1024;
  static const maxRecipes = 20;
  static const fileName = 'recipe-organizer-transfer.json';

  static Uint8List encode(Iterable<TransferRecipe> recipes) {
    final entries = recipes.take(maxRecipes + 1).map((recipe) => recipe.fields).toList();
    _validateCount(entries.length);
    final bytes = utf8.encode(jsonEncode({
      'format': kind,
      'version': 1,
      'recipes': entries,
    }));
    if (bytes.length > maxBytes) throw const FormatException('Recipe file is too large.');
    return bytes;
  }

  static List<TransferRecipe> decode(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Recipe file is empty or too large.');
    }
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic> ||
        body.length != 3 ||
        body['format'] != kind ||
        body['version'] is! int ||
        body['version'] != 1 ||
        body['recipes'] is! List) {
      throw const FormatException('Not a supported Recipe Organizer transfer file.');
    }
    final entries = body['recipes'] as List;
    _validateCount(entries.length);
    return List.unmodifiable(entries.map(TransferRecipe.parse));
  }

  static void _validateCount(int count) {
    if (count < 1 || count > maxRecipes) {
      throw const FormatException('A recipe file must contain 1 to 20 recipes.');
    }
  }

  static Future<Uint8List> readBounded(Stream<List<int>> stream, {int limit = maxBytes}) async {
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (chunk.length > limit - buffer.length) {
        throw const FormatException('Recipe file is too large.');
      }
      buffer.add(chunk);
    }
    return buffer.takeBytes();
  }
}

typedef TransferCandidate = ({String id, TransferRecipe recipe});
typedef TransferCatalog = ({List<TransferCandidate> recipes, int unavailable});
typedef TransferImportResult = ({int added, int skipped});

class RecipeTransferStore {
  const RecipeTransferStore(this.households, {this.openDatabase});
  final LocalHouseholds households;
  final Future<RecipeDatabase> Function(int)? openDatabase;

  Future<RecipeDatabase> _open(LocalHousehold household) async {
    void check() {
      if (!households.ready || households.busy || !identical(household, households.active)) {
        throw StateError('The active household changed.');
      }
    }
    check();
    final db = await (openDatabase?.call(household.id) ??
        RecipeStore(householdId: household.id).database());
    check();
    return db;
  }

  TransferCatalog _catalog(RecipeDatabase db) {
    final recipes = <TransferCandidate>[];
    var unavailable = 0;
    for (final row in db.textCopyFields()) {
      try {
        final recipe = TransferRecipe.parse({
          'title': row['title'],
          'ingredients': jsonDecode(row['ingredients'] as String? ?? 'null'),
          'steps': jsonDecode(row['steps'] as String? ?? 'null'),
        });
        recipes.add((id: row['id'] as String, recipe: recipe));
      } on FormatException {
        unavailable++;
      }
    }
    return (recipes: List.unmodifiable(recipes), unavailable: unavailable);
  }

  Future<TransferCatalog> catalog(LocalHousehold household) async =>
      _catalog(await _open(household));

  Future<Uint8List> prepareExport(
    LocalHousehold household,
    List<TransferCandidate> reviewed,
  ) async {
    final current = {for (final item in (await catalog(household)).recipes)
        item.id: item.recipe.fingerprint};
    if (reviewed.any((item) => current[item.id] != item.recipe.fingerprint)) {
      throw StateError('A recipe changed since review.');
    }
    return RecipeTransferFile.encode(reviewed.map((item) => item.recipe));
  }

  Future<TransferImportResult> importReviewed(
    LocalHousehold household, Uint8List reviewedFile,
  ) async {
    final reviewed = RecipeTransferFile.decode(reviewedFile);
    final db = await _open(household);
    var added = 0;
    db.transaction(() {
      final known = _catalog(db).recipes.map((item) => item.recipe.fingerprint).toSet();
      for (final entry in reviewed) {
        final recipe = entry.newLocalCopy();
        if (!known.add(entry.fingerprint) || db.hasRecipeId(recipe.id)) continue;
        db.put(recipe.toJson());
        added++;
      }
    });
    return (added: added, skipped: reviewed.length - added);
  }
}
