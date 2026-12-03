import 'dart:convert';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

class SyncScope {
  SyncScope(this.project, this.accountId, this.householdId) {
    if (!RegExp(r'^[a-z0-9]{20}$').hasMatch(project) ||
        !_uuid.hasMatch(accountId) || !_uuid.hasMatch(householdId)) {
      throw const FormatException('Invalid sync scope');
    }
  }
  final String project, accountId, householdId;
  String get key => '$project/$accountId/$householdId';
}

enum SyncKind {
  recipe('recipe'),
  pantryItem('pantry_item');

  const SyncKind(this.wire);
  final String wire;

  static SyncKind parse(String name) => values.firstWhere(
    (kind) => kind.wire == name,
    orElse: () => throw const FormatException('Unrecognized record kind'),
  );
}

class SyncRecordKey {
  SyncRecordKey(this.kind, this.id) {
    if (!_uuid.hasMatch(id)) throw const FormatException('Invalid record ID');
  }
  final SyncKind kind;
  final String id;
}

/// The staging contract has no image, attachment, or household preference
/// fields. Null represents a tombstone, not an empty record.
class SyncValue {
  SyncValue._(this.json);
  final String? json;
  bool get deleted => json == null;

  Map<String, Object?>? get payload => deleted
      ? null
      : Map<String, Object?>.from(jsonDecode(json!) as Map);

  factory SyncValue.parse(SyncKind kind, Object? value) {
    if (value == null) return SyncValue._(null);
    if (value is! Map) throw const FormatException('Invalid record payload');
    final map = Map<String, Object?>.from(value);
    bool text(Object? v, int max, {bool required = false}) =>
        v is String && v.runes.length <= max &&
        (!required || v.trim().isNotEmpty);
    bool lines(Object? v) => v is List && v.length <= 150 &&
        v.every((line) => text(line, 4000));
    final valid = switch (kind) {
      SyncKind.recipe => map.length == 3 &&
          text(map['title'], 160, required: true) &&
          lines(map['ingredients']) && lines(map['steps']),
      SyncKind.pantryItem => map.length == 3 &&
          text(map['name'], 160, required: true) && text(map['unit'], 40) &&
          map['quantity'] is num && (map['quantity'] as num).isFinite &&
          (map['quantity'] as num) >= 0 && (map['quantity'] as num) <= 1000000000,
    };
    if (!valid) throw const FormatException('Invalid record payload');
    final encoded = jsonEncode(map);
    // Leave headroom for PostgreSQL's whitespace when rendering JSONB.
    if (utf8.encode(encoded).length > 60000) {
      throw const FormatException('Sync record is too large');
    }
    return SyncValue._(encoded);
  }

  static SyncValue fromSql(SyncKind kind, Object? value) =>
      SyncValue.parse(kind, value == null ? null : jsonDecode(value as String));
}

class SyncChange {
  SyncChange({
    required this.scopeKey,
    required this.key,
    required this.cursor,
    required this.revision,
    required this.value,
    required this.actor,
    required this.changedAt,
  }) {
    if (cursor < 1 || revision < 1 || !_uuid.hasMatch(actor)) {
      throw const FormatException('Invalid change entry');
    }
  }

  final String scopeKey;
  final SyncRecordKey key;
  final int cursor, revision;
  final SyncValue value;
  final String actor;
  final DateTime changedAt;
}

class PendingSyncEdit {
  PendingSyncEdit._(
    this.scopeKey, this.key, this.operationId, this.baseRevision, this.value, this.conflict,
  );
  final String scopeKey;
  final SyncRecordKey key;
  final String operationId;
  final int baseRevision;
  final SyncValue value;
  final bool conflict;
}

enum SyncPushStatus { applied, replayed, conflict }

typedef SyncPushResult = ({SyncPushStatus status, int revision, int cursor});

abstract class HouseholdSyncRemote {
  SyncScope get scope;
  Future<List<SyncChange>> readChanges({required int after, required int limit});
  Future<SyncPushResult> push(PendingSyncEdit edit);
}

/// This cache must live outside the existing offline pantry/cookbook stores.
/// No private record is copied into it by app startup.
class HouseholdSyncStore {
  HouseholdSyncStore(this._database, this.scope) {
    _database.execute('''
      CREATE TABLE IF NOT EXISTS sync_checkpoints (
        scope TEXT PRIMARY KEY, cursor INTEGER NOT NULL CHECK(cursor >= 0)
      )
    ''');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS sync_records (
        scope TEXT NOT NULL, kind TEXT NOT NULL, record_id TEXT NOT NULL,
        revision INTEGER NOT NULL, cursor INTEGER NOT NULL, payload TEXT,
        actor TEXT NOT NULL, changed_at TEXT NOT NULL,
        PRIMARY KEY(scope, kind, record_id)
      )
    ''');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS sync_outbox (
        scope TEXT NOT NULL, kind TEXT NOT NULL, record_id TEXT NOT NULL,
        operation_id TEXT NOT NULL, base_revision INTEGER NOT NULL, payload TEXT,
        conflict INTEGER NOT NULL DEFAULT 0 CHECK(conflict IN (0, 1)),
        PRIMARY KEY(scope, kind, record_id), UNIQUE(scope, operation_id)
      )
    ''');
  }

  final Database _database;
  final SyncScope scope;

  int get cursor {
    final rows = _database.select(
      'SELECT cursor FROM sync_checkpoints WHERE scope = ?', [scope.key],
    );
    return rows.isEmpty ? 0 : rows.single['cursor'] as int;
  }

  SyncChange? record(SyncRecordKey key) {
    final rows = _database.select('''
      SELECT * FROM sync_records WHERE scope = ? AND kind = ? AND record_id = ?
    ''', [scope.key, key.kind.wire, key.id]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return SyncChange(
      scopeKey: scope.key,
      key: key,
      cursor: row['cursor'] as int,
      revision: row['revision'] as int,
      value: SyncValue.fromSql(key.kind, row['payload']),
      actor: row['actor'] as String,
      changedAt: DateTime.parse(row['changed_at'] as String),
    );
  }

  List<PendingSyncEdit> pending({bool includeConflicts = true, int limit = 100}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit);
    return [
      for (final row in _database.select('''
        SELECT * FROM sync_outbox WHERE scope = ? AND (? = 1 OR conflict = 0)
        ORDER BY rowid LIMIT ?
      ''', [scope.key, includeConflicts ? 1 : 0, limit]))
        _readEdit(row),
    ];
  }

  PendingSyncEdit _readEdit(Row row) {
    final kind = SyncKind.parse(row['kind'] as String);
    return PendingSyncEdit._(
      scope.key,
      SyncRecordKey(kind, row['record_id'] as String),
      row['operation_id'] as String,
      row['base_revision'] as int,
      SyncValue.fromSql(kind, row['payload']),
      row['conflict'] == 1,
    );
  }

  PendingSyncEdit queue(SyncRecordKey key, SyncValue value, {required int fromRevision}) {
    return _transaction(() {
      if (fromRevision < 0 || (record(key)?.revision ?? 0) != fromRevision) {
        throw StateError('Review the saved version before editing.');
      }
      return _insert(key, value, fromRevision);
    });
  }

  PendingSyncEdit _insert(SyncRecordKey key, SyncValue value, int revision) {
    if (value.deleted && revision == 0) {
      throw StateError('Cannot remove a record that has never been shared.');
    }
    SyncValue.parse(key.kind, value.payload);
    final edit = PendingSyncEdit._(scope.key, key, _newId(), revision, value, false);
    _database.execute('''
      INSERT INTO sync_outbox (scope, kind, record_id, operation_id, base_revision, payload)
      VALUES (?, ?, ?, ?, ?, ?)
    ''', [scope.key, key.kind.wire, key.id, edit.operationId, revision, value.json]);
    return edit;
  }

  static String _newId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// Only call after the user has reviewed exactly this cached shared revision.
  void resolve(String operationId, {required int reviewedRevision, required bool keepMine}) {
    _transaction(() {
      final rows = _database.select('''
        SELECT * FROM sync_outbox WHERE scope = ? AND operation_id = ? AND conflict = 1
      ''', [scope.key, operationId]);
      if (rows.isEmpty) throw StateError('Conflict is no longer pending.');
      final edit = _readEdit(rows.single);
      final version = record(edit.key);
      if (version == null || reviewedRevision != version.revision) {
        throw StateError('The shared version changed. Review the latest version.');
      }
      _remove(edit);
      if (keepMine && !(edit.value.deleted && version.value.deleted)) {
        _insert(edit.key, edit.value, reviewedRevision);
      }
    });
  }

  void _remove(PendingSyncEdit edit) => _database.execute(
    'DELETE FROM sync_outbox WHERE scope = ? AND operation_id = ?',
    [scope.key, edit.operationId],
  );

  void settle(PendingSyncEdit edit, SyncPushResult answer) {
    if (edit.scopeKey != scope.key) throw ArgumentError('Wrong outbox scope.');
    _transaction(() {
      final cached = record(edit.key);
      if (answer.cursor < 1 || answer.revision < 1 ||
          cursor < answer.cursor || cached == null ||
          cached.revision < answer.revision || cached.cursor < answer.cursor) {
        throw StateError('The corresponding change has not been saved locally.');
      }
      if (answer.status == SyncPushStatus.conflict) {
        _database.execute(
          'UPDATE sync_outbox SET conflict = 1 WHERE scope = ? AND operation_id = ?',
          [scope.key, edit.operationId],
        );
      } else {
        if (answer.revision != edit.baseRevision + 1) {
          throw const FormatException('Unexpected acknowledgement revision');
        }
        _remove(edit);
      }
    });
  }

  /// Apply a complete consecutive page and its checkpoint in one transaction.
  void applyPage(int after, List<SyncChange> page) {
    if (page.length > 100) throw const FormatException('Oversized change page');
    _transaction(() {
      if (cursor != after) throw StateError('Checkpoint changed.');
      var next = after;
      for (final change in page) {
        final previous = record(change.key);
        if (change.scopeKey != scope.key || change.cursor != ++next ||
            change.revision != (previous?.revision ?? 0) + 1) {
          throw const FormatException('Missing or reordered sync changes');
        }
        SyncValue.parse(change.key.kind, change.value.payload);
        _database.execute('''
          INSERT INTO sync_records VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(scope, kind, record_id) DO UPDATE SET
            revision = excluded.revision, cursor = excluded.cursor,
            payload = excluded.payload, actor = excluded.actor, changed_at = excluded.changed_at
        ''', [scope.key, change.key.kind.wire, change.key.id,
          change.revision, change.cursor, change.value.json, change.actor,
          change.changedAt.toUtc().toIso8601String()]);
      }
      if (next != after) {
        _database.execute('''
          INSERT INTO sync_checkpoints VALUES (?, ?)
          ON CONFLICT(scope) DO UPDATE SET cursor = excluded.cursor
        ''', [scope.key, next]);
      }
    });
  }

  T _transaction<T>(T Function() action) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      final value = action();
      _database.execute('COMMIT');
      return value;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }
}

class HouseholdSyncPass {
  HouseholdSyncPass(this.store, this.remote) {
    if (store.scope.key != remote.scope.key) throw ArgumentError('Sync scope mismatch.');
  }

  final HouseholdSyncStore store;
  final HouseholdSyncRemote remote;
  bool _running = false;

  /// One bounded pass. If a request or acknowledgement fails, the outbox keeps
  /// the original operation ID. The server can replay it safely on the next pass.
  Future<void> run() async {
    if (_running) throw StateError('Sync is already running.');
    _running = true;
    try {
      const pageSize = 10;
      var pagesRemaining = 8;
      Future<bool> pull({int? through}) async {
        while (pagesRemaining > 0) {
          if (through != null && store.cursor >= through) return true;
          pagesRemaining--;
          final after = store.cursor;
          final page = await remote.readChanges(after: after, limit: pageSize);
          store.applyPage(after, page);
          if (page.length < pageSize) return through == null || store.cursor >= through;
        }
        return through != null && store.cursor >= through;
      }

      if (!await pull()) return;
      for (final edit in store.pending(includeConflicts: false, limit: 10)) {
        if (pagesRemaining == 0) return;
        final answer = await remote.push(edit);
        if (!await pull(through: answer.cursor)) return;
        store.settle(edit, answer);
      }
    } finally {
      _running = false;
    }
  }
}
