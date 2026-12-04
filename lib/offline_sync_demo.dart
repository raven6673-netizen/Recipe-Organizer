import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

typedef DemoVersion = ({int revision, int quantity});
typedef DemoEdit = ({
  String id,
  int base,
  int quantity,
  DemoVersion? conflict,
});

/// Isolated simulator for one fictional pantry item. No account, network
/// transport, or real household datastore is available to this class.
class OfflineSyncDemo {
  OfflineSyncDemo(this._db) {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS demo_version (
        side TEXT PRIMARY KEY,
        revision INTEGER NOT NULL CHECK(revision > 0),
        quantity INTEGER NOT NULL CHECK(quantity BETWEEN 0 AND 999)
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS demo_outbox (
        slot INTEGER PRIMARY KEY CHECK(slot = 1),
        operation_id TEXT NOT NULL UNIQUE,
        base_revision INTEGER NOT NULL,
        quantity INTEGER NOT NULL CHECK(quantity BETWEEN 0 AND 999),
        conflict_revision INTEGER,
        conflict_quantity INTEGER,
        CHECK ((conflict_revision IS NULL) = (conflict_quantity IS NULL))
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS demo_receipts (
        operation_id TEXT PRIMARY KEY,
        revision INTEGER NOT NULL,
        quantity INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      INSERT OR IGNORE INTO demo_version VALUES ('local', 1, 2), ('shared', 1, 2)
    ''');
  }

  static Future<OfflineSyncDemo> open() async {
    final folder = await getApplicationSupportDirectory();
    await folder.create(recursive: true);
    final db = sqlite3.open(
      '${folder.path}${Platform.pathSeparator}household-sync-demo.sqlite',
    );
    try {
      return OfflineSyncDemo(db);
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  final Database _db;

  DemoVersion get local => _version('local');
  DemoVersion get shared => _version('shared');

  DemoVersion _version(String side) {
    final row = _db.select(
      'SELECT revision, quantity FROM demo_version WHERE side = ?', [side],
    ).single;
    return (revision: row['revision'] as int, quantity: row['quantity'] as int);
  }

  DemoEdit? get pending {
    final rows = _db.select('SELECT * FROM demo_outbox WHERE slot = 1');
    if (rows.isEmpty) return null;
    final row = rows.single;
    final conflictRevision = row['conflict_revision'] as int?;
    return (
      id: row['operation_id'] as String,
      base: row['base_revision'] as int,
      quantity: row['quantity'] as int,
      conflict: conflictRevision == null ? null : (
        revision: conflictRevision, quantity: row['conflict_quantity'] as int,
      ),
    );
  }

  void queueEdit(int quantity) {
    _checkQuantity(quantity);
    _transaction(() {
      if (pending != null) throw StateError('Resolve the queued edit first.');
      _insertEdit(local.revision, quantity);
    });
  }

  void _insertEdit(int base, int quantity) {
    _db.execute('''
      INSERT INTO demo_outbox (slot, operation_id, base_revision, quantity)
      VALUES (1, lower(hex(randomblob(16))), ?, ?)
    ''', [base, quantity]);
  }

  void otherDeviceEdit(int quantity) {
    _checkQuantity(quantity);
    _transaction(() {
      _saveVersion('shared', (revision: shared.revision + 1, quantity: quantity));
    });
  }

  /// Commit to the simulated server first. The separate client update
  /// demonstrates a retry when the simulated server reply is lost.
  void sync({bool loseReply = false}) {
    final edit = pending;
    if (edit == null) {
      _transaction(() => _saveVersion('local', shared));
      return;
    }
    if (edit.conflict != null) return;
    final answer = _transaction(() {
      final receipts = _db.select(
        'SELECT revision, quantity FROM demo_receipts WHERE operation_id = ?',
        [edit.id],
      );
      if (receipts.isNotEmpty) {
        final row = receipts.single;
        // A delayed retry can acknowledge the original write while the
        // refresh also sees later shared edits. Do not move backwards.
        final receipt = (
          revision: row['revision'] as int,
          quantity: row['quantity'] as int,
        );
        final latest = shared;
        return (applied: true, version: latest.revision >= receipt.revision
            ? latest : receipt);
      }
      final latest = shared;
      if (latest.revision != edit.base) {
        return (applied: false, version: latest);
      }
      final next = (revision: latest.revision + 1, quantity: edit.quantity);
      _saveVersion('shared', next);
      _db.execute(
        'INSERT INTO demo_receipts VALUES (?, ?, ?)',
        [edit.id, next.revision, next.quantity],
      );
      return (applied: true, version: next);
    });
    if (loseReply) return;

    _transaction(() {
      if (pending?.id != edit.id) throw StateError('Queued edit changed.');
      if (answer.applied) {
        _saveVersion('local', answer.version);
        _db.execute('DELETE FROM demo_outbox WHERE slot = 1');
      } else {
        _db.execute('''
          UPDATE demo_outbox SET conflict_revision = ?, conflict_quantity = ?
          WHERE slot = 1
        ''', [answer.version.revision, answer.version.quantity]);
      }
    });
  }

  void resolve({required bool keepMine}) {
    _transaction(() {
      final edit = pending;
      final reviewed = edit?.conflict;
      if (edit == null || reviewed == null) {
        throw StateError('There is no conflict to resolve.');
      }
      _saveVersion('local', reviewed);
      _db.execute('DELETE FROM demo_outbox WHERE slot = 1');
      if (keepMine) _insertEdit(reviewed.revision, edit.quantity);
    });
  }

  void resetDemo() {
    _transaction(() {
      _db.execute('DELETE FROM demo_outbox');
      _db.execute('DELETE FROM demo_receipts');
      _db.execute('UPDATE demo_version SET revision = 1, quantity = 2');
    });
  }

  void _saveVersion(String side, DemoVersion version) {
    _db.execute(
      'UPDATE demo_version SET revision = ?, quantity = ? WHERE side = ?',
      [version.revision, version.quantity, side],
    );
  }

  static void _checkQuantity(int qty) {
    if (qty < 0 || qty > 999) throw RangeError.range(qty, 0, 999);
  }

  T _transaction<T>(T Function() body) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() => _db.dispose();
}
