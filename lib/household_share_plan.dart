import 'household_sync_client.dart';

class ShareRecord {
  ShareRecord({
    required this.id,
    required this.kind,
    required Map<String, Object?> fields,
  }) : value = SyncValue.parse(kind, fields) {
    if (id.trim().isEmpty) throw const FormatException('Missing local record ID');
  }

  final String id;
  final SyncKind kind;
  final SyncValue value;
  String get key => '${kind.wire}:$id';
  String get title =>
      value.payload![kind == SyncKind.recipe ? 'title' : 'name']! as String;
}

class ShareSource {
  ShareSource(this.id, this.name, Iterable<ShareRecord> entries)
    : records = List.unmodifiable(entries) {
    if (id.trim().isEmpty || name.trim().isEmpty ||
        records.map((entry) => entry.key).toSet().length != records.length) {
      throw const FormatException('Invalid source record list');
    }
  }

  final String id, name;
  final List<ShareRecord> records;
}

class ShareDestination {
  const ShareDestination(this.id, this.name);
  final String id, name;
}

/// A frozen review of a nonempty selection. This is not permission to run
/// background sync, and has no network or persistence behavior.
class HouseholdSharePlan {
  HouseholdSharePlan({
    required this.source,
    required this.destination,
    required Set<String> selections,
  }) : records = List.unmodifiable(
    source.records.where((record) => selections.contains(record.key)),
  ) {
    if (destination.id.trim().isEmpty || destination.name.trim().isEmpty ||
        records.isEmpty || records.length != selections.length) {
      throw const FormatException('Review a selection from the current source.');
    }
  }

  final ShareSource source;
  final ShareDestination destination;
  final List<ShareRecord> records;
}

typedef SampleCopyResult = ({int copied, int skipped});

/// Copying in this preview only changes these built-in, in-memory samples.
/// This implementation cannot access a live session or a device's local data.
class ShareReviewSamples {
  ShareReviewSamples()
    : sources = List.unmodifiable([
        ShareSource('sample-primary', 'My kitchen (sample)', [
          ShareRecord(id: 'toast', kind: SyncKind.recipe, fields: {
            'title': 'Sample toast',
            'ingredients': ['2 slices of bread', '1 tsp jam'],
            'steps': ['Toast the bread.', 'Spread the jam.'],
          }),
          ShareRecord(id: 'beans', kind: SyncKind.pantryItem, fields: {
            'name': 'Sample beans', 'quantity': 2, 'unit': 'cans',
          }),
          ShareRecord(id: 'rice', kind: SyncKind.pantryItem, fields: {
            'name': 'Sample rice', 'quantity': 1, 'unit': 'bag',
          }),
        ]),
        ShareSource('sample-weekend', 'Weekend kitchen (sample)', [
          ShareRecord(id: 'oats', kind: SyncKind.pantryItem, fields: {
            'name': 'Sample oats', 'quantity': 3, 'unit': 'bags',
          }),
        ]),
      ]);

  final List<ShareSource> sources;
  final destinations = const [
    ShareDestination('sample-family', 'Family household (sample)'),
    ShareDestination('sample-test', 'Test household (sample)'),
  ];

  final _copied = <String, Map<String, ShareRecord>>{};

  List<ShareRecord> recordsAt(ShareDestination destination) =>
      List.unmodifiable(_copied[destination.id]?.values ?? const <ShareRecord>[]);

  SampleCopyResult copy(HouseholdSharePlan plan) {
    if (!sources.any((source) => identical(source, plan.source)) ||
        !destinations.any((destination) => identical(destination, plan.destination))) {
      throw const FormatException('This preview can copy only built-in samples.');
    }
    final target = _copied.putIfAbsent(plan.destination.id, () => {});
    var copied = 0;
    for (final record in plan.records) {
      final key = '${plan.source.id}/${record.key}';
      if (!target.containsKey(key)) {
        target[key] = record;
        copied++;
      }
    }
    return (copied: copied, skipped: plan.records.length - copied);
  }
}
