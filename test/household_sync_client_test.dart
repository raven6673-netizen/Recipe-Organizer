import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cloud_households_api.dart';
import 'package:recipe_organizer/household_sync_client.dart';
import 'package:sqlite3/sqlite3.dart';

const project = 'abcdefghijklmnopqrst';
const alex = '50000000-0000-4000-a000-000000000001';
const sam = '50000000-0000-4000-a000-000000000002';
const home = '50000000-0000-4000-a000-000000000003';
const another = '50000000-0000-4000-a000-000000000004';
const item = '50000000-0000-4000-a000-000000000005';
const recipe = '50000000-0000-4000-a000-000000000006';

SyncValue quantity(int qty) => SyncValue.parse(
  SyncKind.pantryItem, {'name': 'Example beans', 'quantity': qty, 'unit': 'cans'},
);

SyncChange change(SyncScope scope, int cursor, int revision, int qty) =>
    SyncChange(
      scopeKey: scope.key,
      key: SyncRecordKey(SyncKind.pantryItem, item),
      cursor: cursor, revision: revision,
      value: quantity(qty), actor: alex,
      changedAt: DateTime.utc(2026, 12, 3),
    );

class FakeRemote implements HouseholdSyncRemote {
  FakeRemote(this.scope);
  @override
  final SyncScope scope;

  final changes = <SyncChange>[];
  final receipts = <String, SyncPushResult>{};
  bool loseReply = false;
  final attempts = <String>[];

  @override
  Future<List<SyncChange>> readChanges({required int after, required int limit}) async =>
      changes.where((v) => v.cursor > after).take(limit).toList();

  @override
  Future<SyncPushResult> push(PendingSyncEdit edit) async {
    attempts.add(edit.operationId);
    final old = receipts[edit.operationId];
    if (old != null) return (status: SyncPushStatus.replayed, revision: old.revision, cursor: old.cursor);
    final matches = changes.where((r) => r.key.id == edit.key.id).toList();
    final prior = matches.isEmpty ? null : matches.last;
    if ((prior?.revision ?? 0) != edit.baseRevision) {
      return (status: SyncPushStatus.conflict, revision: prior!.revision, cursor: prior.cursor);
    }
    final next = SyncChange(
      scopeKey: scope.key, key: edit.key,
      cursor: changes.length + 1, revision: edit.baseRevision + 1,
      value: edit.value, actor: scope.accountId, changedAt: DateTime.utc(2026, 12, 3),
    );
    changes.add(next);
    final result = (status: SyncPushStatus.applied, revision: next.revision, cursor: next.cursor);
    receipts[edit.operationId] = result;
    if (loseReply) throw StateError('Test network dropped reply');
    return result;
  }
}

void main() {
  test('a missing change or wrong scope rolls back the page and checkpoint', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final scope = SyncScope(project, alex, home);
    final store = HouseholdSyncStore(db, scope);
    final key = SyncRecordKey(SyncKind.pantryItem, item);
    expect(() => store.applyPage(0, [
      change(scope, 1, 1, 2), change(scope, 3, 2, 3),
    ]), throwsFormatException);
    expect(store.cursor, 0);
    expect(store.record(key), isNull);
    expect(() => store.applyPage(0, [change(SyncScope(project, sam, home), 1, 1, 3)]),
        throwsFormatException);
    expect(store.cursor, 0);
    expect(() => SyncValue.parse(SyncKind.pantryItem, {
      'name': 'Beans', 'quantity': 2, 'unit': 'cans', 'image': 'blocked',
    }), throwsFormatException);
  });

  test('restarts safely after a lost reply without crossing account or project scope', () async {
    final dir = Directory.systemTemp.createTempSync();
    final file = '${dir.path}${Platform.pathSeparator}sync-test.sqlite';
    addTearDown(() => dir.deleteSync(recursive: true));

    final scope = SyncScope(project, alex, home);
    final key = SyncRecordKey(SyncKind.pantryItem, item);
    final remote = FakeRemote(scope)..loseReply = true;
    final firstDb = sqlite3.open(file);
    final firstStore = HouseholdSyncStore(firstDb, scope);
    final edit = firstStore.queue(key, quantity(4), fromRevision: 0);
    try {
      await expectLater(HouseholdSyncPass(firstStore, remote).run(), throwsStateError);
      expect(firstStore.cursor, 0);
    } finally {
      firstDb.dispose();
    }

    final db = sqlite3.open(file);
    addTearDown(db.dispose);
    final resumed = HouseholdSyncStore(db, scope);
    expect(resumed.pending().single.operationId, edit.operationId);
    for (final other in [
      SyncScope(project, sam, home), SyncScope(project, alex, another),
      SyncScope('zyxwvutsrqponmlkjihg', alex, home),
    ]) {
      final separate = HouseholdSyncStore(db, other);
      expect(separate.pending(), isEmpty);
      expect(separate.record(key), isNull);
      expect(separate.cursor, 0);
      expect(() => HouseholdSyncPass(separate, remote), throwsArgumentError);
    }
    remote.loseReply = false;
    await HouseholdSyncPass(resumed, remote).run();
    expect(remote.attempts, [edit.operationId, edit.operationId]);
    expect(remote.changes, hasLength(1));
    expect(resumed.pending(), isEmpty);
    expect(resumed.record(key)?.value.payload?['quantity'], 4);
    expect(resumed.cursor, 1);
  });

  test('pulls multiple records and queues a conflict resolution only after review', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final scope = SyncScope(project, alex, home);
    final key = SyncRecordKey(SyncKind.pantryItem, item);
    final recipeKey = SyncRecordKey(SyncKind.recipe, recipe);
    final store = HouseholdSyncStore(db, scope);
    final remote = FakeRemote(scope)
      ..changes.add(change(scope, 1, 1, 2));
    final pass = HouseholdSyncPass(store, remote);
    await pass.run();
    final initial = store.queue(key, quantity(5), fromRevision: 1);
    final second = store.queue(recipeKey, SyncValue.parse(SyncKind.recipe, {
      'title': 'Sample toast', 'ingredients': ['bread'], 'steps': ['Toast.'],
    }), fromRevision: 0);
    remote.changes.add(change(scope, 2, 2, 8));
    await pass.run();
    expect(remote.attempts, [initial.operationId, second.operationId]);
    expect(store.pending().single.conflict, isTrue);
    expect(store.record(recipeKey)?.revision, 1);
    expect(store.cursor, 3);
    expect(() => store.resolve(initial.operationId, reviewedRevision: 1, keepMine: true),
        throwsStateError);
    store.resolve(initial.operationId, reviewedRevision: 2, keepMine: true);
    expect(store.pending().single.operationId, isNot(initial.operationId));
    expect(store.pending().single.baseRevision, 2);
    await pass.run();
    expect(store.record(key)?.value.payload?['quantity'], 5);
    store.queue(key, SyncValue.parse(key.kind, null), fromRevision: 3);
    await pass.run();
    expect(store.record(key)?.value.deleted, isTrue);
    expect(store.cursor, 5);
  });

  test('authenticated transport scopes the feed and invalidates old handles', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final config = CloudPreviewConfig.parse(
      'https://$project.supabase.co', 'sb_publishable_mock_only_0123456789012345',
    )!;
    Uri? fed;
    Map<String, Object?>? rpc;
    var wrongScope = false;
    final api = StagingCloudHouseholds(config, transport: (method, uri, headers, body) async {
      if (uri.path == '/auth/v1/token') {
        return (status: 200, data: {'access_token': 'mock.session.jwt', 'user': {'id': alex}});
      }
      expect(headers['authorization'], 'Bearer mock.session.jwt');
      if (uri.path == '/auth/v1/logout') return (status: 204, data: null);
      if (uri.path == '/rest/v1/rpc/recipe_apply_household_change') {
        rpc = body;
        return (status: 200, data: [{'status': 'applied', 'revision': 1, 'change_cursor': 1}]);
      }
      fed = uri;
      return (status: 200, data: [{
        'household_id': wrongScope ? another : home, 'record_kind': 'pantry_item',
        'record_id': item, 'change_cursor': 1, 'revision': 1, 'operation': 'put',
        'payload': quantity(2).payload, 'changed_by': alex, 'changed_at': '2026-12-03T22:00:00Z',
      }]);
    });
    addTearDown(api.close);
    await api.signIn('person@example.invalid', 'synthetic');
    final adapter = api.stagingSyncRemote(home);
    final store = HouseholdSyncStore(db, adapter.scope);
    final edit = store.queue(SyncRecordKey(SyncKind.pantryItem, item), quantity(2), fromRevision: 0);
    final answer = await adapter.push(edit);
    expect(answer.status, SyncPushStatus.applied);
    expect(rpc?['target'], home);
    expect(rpc?['op_id'], edit.operationId);
    expect((await adapter.readChanges(after: 0, limit: 10)).single.scopeKey, adapter.scope.key);
    expect(fed?.queryParameters['household_id'], 'eq.$home');
    expect(fed?.queryParameters['change_cursor'], 'gt.0');
    wrongScope = true;
    await expectLater(adapter.readChanges(after: 0, limit: 10), throwsFormatException);
    await api.signOut();
    await api.signIn('person@example.invalid', 'synthetic');
    await expectLater(adapter.push(edit), throwsA(isA<CloudFailure>()));
  });
}
