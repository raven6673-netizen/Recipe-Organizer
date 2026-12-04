import 'dart:convert';

import 'cookbook.dart';
import 'household_share_plan.dart';
import 'household_sync_client.dart';
import 'local_households.dart';
import 'recipe_database.dart';

typedef LocalRecipeSnapshot = ({ShareSource source, int unavailable});
typedef LocalRecipeCopyResult = ({int copied, int skipped});

/// Explicit one-way copies between cookbook databases on this device.
class LocalRecipeCopy {
  const LocalRecipeCopy(this.households, {this.openDatabase});

  static const maxSelection = 30;
  final LocalHouseholds households;
  final Future<RecipeDatabase> Function(int)? openDatabase;

  Future<RecipeDatabase> _database(int slot) =>
      openDatabase?.call(slot) ?? RecipeStore(householdId: slot).database();

  void _checkSource(int slot) {
    if (!households.ready || households.busy || households.active.id != slot) {
      throw StateError('The active local household changed.');
    }
  }

  LocalHousehold _checkDestination(int source, int destination) {
    _checkSource(source);
    if (source == destination ||
        !households.profiles.any((profile) => profile.id == destination)) {
      throw StateError('Choose a different local household.');
    }
    return households.profiles.firstWhere((profile) => profile.id == destination);
  }

  Future<LocalRecipeSnapshot> load(int source) async {
    _checkSource(source);
    final db = await _database(source);
    _checkSource(source);
    return _snapshot(db, households.active);
  }

  LocalRecipeSnapshot _snapshot(RecipeDatabase db, LocalHousehold household) {
    final entries = <ShareRecord>[];
    var unavailable = 0;
    for (final row in db.textCopyFields()) {
      try {
        entries.add(ShareRecord(
          id: row['id'] as String,
          kind: SyncKind.recipe,
          fields: {
            'title': row['title'],
            'ingredients': _lines(row['ingredients']),
            'steps': _lines(row['steps']),
          },
        ));
      } on FormatException {
        unavailable++;
      }
    }
    return (
      source: ShareSource(household.id.toString(), household.name, entries),
      unavailable: unavailable,
    );
  }

  static Object? _lines(Object? json) => json is String ? jsonDecode(json) : null;

  Future<LocalRecipeCopyResult> copy(HouseholdSharePlan plan) async {
    final source = int.parse(plan.source.id);
    final destination = int.parse(plan.destination.id);
    void check() {
      final target = _checkDestination(source, destination);
      if (target.name != plan.destination.name ||
          households.active.name != plan.source.name ||
          plan.records.length > maxSelection ||
          plan.records.any((entry) => entry.kind != SyncKind.recipe)) {
        throw StateError('The reviewed copy is no longer valid.');
      }
    }
    check();
    final sourceDb = await _database(source);
    final destinationDb = await _database(destination);
    check();
    final current = {
      for (final item in _snapshot(sourceDb, households.active).source.records)
        item.key: item.value.json,
    };
    if (plan.records.any((entry) => current[entry.key] != entry.value.json)) {
      throw StateError('A reviewed recipe was edited or deleted.');
    }
    var copied = 0;
    destinationDb.transaction(() {
      for (final entry in plan.records) {
        final encoded = base64Url.encode(utf8.encode(entry.id));
        final id = 'local-copy-v1:$source:$encoded';
        // A previous copy, including a deleted one, is never overwritten.
        if (destinationDb.hasRecipeId(id)) continue;
        final fields = entry.value.payload!;
        destinationDb.put(Recipe(
          id: id,
          title: fields['title']! as String,
          ingredients: List<String>.from(fields['ingredients']! as List),
          steps: List<String>.from(fields['steps']! as List),
        ).toJson());
        copied++;
      }
    });
    return (copied: copied, skipped: plan.records.length - copied);
  }
}
