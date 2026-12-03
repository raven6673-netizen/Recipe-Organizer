import 'dart:convert';
import 'dart:io';

import 'package:recipe_organizer/cloud_households_api.dart';
import 'package:recipe_organizer/household_sync_client.dart';
import 'package:sqlite3/sqlite3.dart';

const _loopbackHosts = {'127.0.0.1', 'localhost'};
const _previewProject = 'https://abcdefghijklmnopqrst.supabase.co';
const _buildKey = 'sb_publishable_ci_placeholder_0123456789';
const _itemId = '60000000-0000-4000-a000-000000000001';
const _aliceEmail = 'sync-alex@example.com';
const _bobEmail = 'sync-sam@example.com';

void require(bool value, String description) {
  if (!value) throw StateError(description);
}

Map<String, String> _parseStatus(String path) {
  final lines = File(path).readAsLinesSync();
  final found = <String, String>{};
  for (final line in lines) {
    final match = RegExp(r'^([A-Z_]+)=(.*)$').firstMatch(line);
    if (match == null) continue;
    final key = match.group(1)!;
    if (!{'API_URL', 'ANON_KEY', 'SERVICE_ROLE_KEY'}.contains(key)) continue;
    final raw = match.group(2)!.trim();
    found[key] = raw.startsWith('"') ? jsonDecode(raw) as String : raw;
  }
  return found;
}

class _LocalStack {
  _LocalStack(this.origin, this.anonKey, this.adminKey) {
    if (origin.scheme != 'http' || !_loopbackHosts.contains(origin.host) ||
        origin.port != 54321 || origin.userInfo.isNotEmpty ||
        (origin.path.isNotEmpty && origin.path != '/') ||
        origin.hasQuery || origin.hasFragment) {
      throw const FormatException('The integration test requires local Supabase.');
    }
  }

  final Uri origin;
  final String anonKey, adminKey;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  bool dropNextWriteReply = false;
  int replayCount = 0;

  Future<CloudResponse> _send(
    String method, Uri target, Map<String, String> headers, Map<String, Object?>? body,
  ) async {
    final destination = origin.replace(
      path: target.path, query: target.hasQuery ? target.query : null,
    );
    final request = await _http.openUrl(method, destination);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    final content = await utf8.decoder.bind(response).join();
    Object? decoded;
    if (content.isNotEmpty && response.statusCode >= 200 && response.statusCode < 300) {
      decoded = jsonDecode(content);
    }
    return (status: response.statusCode, data: decoded);
  }

  Future<void> createTestUser(String email, String password) async {
    final result = await _send('POST', Uri(path: '/auth/v1/admin/users'), {
      'apikey': adminKey, 'authorization': 'Bearer $adminKey',
    }, {'email': email, 'password': password, 'email_confirm': true});
    require(result.status >= 200 && result.status < 300, 'Could not create a local test account.');
  }

  Future<CloudResponse> appTransport(
    String method, Uri target, Map<String, String> headers, Map<String, Object?>? body,
  ) async {
    if (target.origin != _previewProject || target.path.startsWith('/auth/v1/admin/')) {
      throw StateError('Unexpected app request destination.');
    }
    final response = await _send(method, target, {
      ...headers, 'apikey': anonKey,
    }, body);
    if (target.path == '/rest/v1/rpc/recipe_apply_household_change' &&
        response.status == 200 && response.data is List) {
      final data = response.data as List;
      final row = data.length == 1 ? data.single : null;
      if (row is Map && row['status'] == 'replayed') replayCount++;
      if (row is Map && row['status'] == 'applied' && dropNextWriteReply) {
        dropNextWriteReply = false;
        throw const SocketException('Simulated lost reply after database commit.');
      }
    }
    return response;
  }

  void close() => _http.close(force: true);
}

SyncValue _quantity(int value) => SyncValue.parse(SyncKind.pantryItem, {
  'name': 'Synthetic beans', 'quantity': value, 'unit': 'cans',
});

Future<void> _run(_LocalStack stack) async {
  // The runner, database, accounts and passwords are disposable. No app
  // or account data is read from the runner beyond these fixtures.
  final password = 'Local-only-Integration-2026-${DateTime.now().microsecondsSinceEpoch}';
  await stack.createTestUser(_aliceEmail, password);
  await stack.createTestUser(_bobEmail, password);
  final config = CloudPreviewConfig.parse(_previewProject, _buildKey)!;
  final alice = StagingCloudHouseholds(config, transport: stack.appTransport);
  final bob = StagingCloudHouseholds(config, transport: stack.appTransport);
  final aliceDb = sqlite3.openInMemory();
  final bobDb = sqlite3.openInMemory();
  try {
    await alice.signIn(_aliceEmail, password);
    await bob.signIn(_bobEmail, password);
    require((await bob.listHouseholds()).isEmpty, 'Test account should start with no households.');

    await alice.createHousehold('Disposable integration kitchen');
    final home = (await alice.listHouseholds()).single;
    final aliceRemote = alice.stagingSyncRemote(home.id);
    final aliceStore = HouseholdSyncStore(aliceDb, aliceRemote.scope);
    final alicePass = HouseholdSyncPass(aliceStore, aliceRemote);
    final item = SyncRecordKey(SyncKind.pantryItem, _itemId);
    aliceStore.queue(item, _quantity(2), fromRevision: 0);
    await alicePass.run();
    require(aliceStore.cursor == 1 && aliceStore.pending().isEmpty, 'Initial item did not sync.');

    final bobRemote = bob.stagingSyncRemote(home.id);
    require(bobRemote.scope.accountId != aliceRemote.scope.accountId, 'Expected two distinct Auth accounts.');
    require((await bobRemote.readChanges(after: 0, limit: 10)).isEmpty, 'An outsider could read the feed.');
    final bobStore = HouseholdSyncStore(bobDb, bobRemote.scope);
    final rejected = bobStore.queue(item, _quantity(9), fromRevision: 0);
    try {
      await bobRemote.push(rejected);
      throw StateError('An outsider could write a record.');
    } on CloudFailure {
      // Expected denial. Keep the pending edit; use a fresh cache after joining.
    }

    final invite = await alice.issueInvite(home.id);
    await bob.joinHousehold(invite.code);
    require((await bob.listHouseholds()).single.id == home.id, 'Invitation did not grant membership.');
    try {
      await bob.joinHousehold(invite.code);
      throw StateError('Invitation could be redeemed a second time.');
    } on CloudFailure catch (error) {
      require(error.kind == CloudFailureKind.invalidInvite, 'Invite reuse did not return its expected denial.');
    }

    final newBobDb = sqlite3.openInMemory();
    try {
      final joinedStore = HouseholdSyncStore(newBobDb, bobRemote.scope);
      final bobPass = HouseholdSyncPass(joinedStore, bobRemote);
      await bobPass.run();
      require(joinedStore.record(item)?.value.payload?['quantity'] == 2, 'The joined account did not see the record.');

      final edit = joinedStore.queue(item, _quantity(5), fromRevision: 1);
      aliceStore.queue(item, _quantity(8), fromRevision: 1);
      await alicePass.run();
      await bobPass.run();
      require(joinedStore.pending().single.conflict, 'A stale edit was not held for review.');
      require(joinedStore.record(item)?.value.payload?['quantity'] == 8, 'The newer shared value was lost.');

      joinedStore.resolve(edit.operationId, reviewedRevision: 2, keepMine: true);
      final corrected = joinedStore.pending().single.operationId;
      stack.dropNextWriteReply = true;
      try {
        await bobPass.run();
        throw StateError('The integration transport did not simulate a lost reply.');
      } on CloudFailure {
        require(!stack.dropNextWriteReply, 'The write did not reach the database before the simulated loss.');
      }
      require(joinedStore.pending().single.operationId == corrected, 'The original queued operation ID was lost.');
      await bobPass.run();
      require(stack.replayCount == 1 && joinedStore.cursor == 3 &&
          joinedStore.pending().isEmpty, 'Retried operation did not replay cleanly.');
      await alicePass.run();
      require(aliceStore.record(item)?.value.payload?['quantity'] == 5, 'Alice did not see the resolved edit.');

      joinedStore.queue(item, SyncValue.parse(item.kind, null), fromRevision: 3);
      await bobPass.run();
      await alicePass.run();
      require(aliceStore.cursor == 4 && aliceStore.record(item)?.value.deleted == true,
          'A deletion did not propagate as a tombstone.');

      await bob.signOut();
      try {
        await bobRemote.readChanges(after: 0, limit: 10);
        throw StateError('A signed-out account could reuse the old handle.');
      } on CloudFailure catch (error) {
        require(error.kind == CloudFailureKind.expired, 'The stale session did not fail closed.');
      }
    } finally {
      newBobDb.dispose();
    }
    await alice.signOut();
  } finally {
    alice.close();
    bob.close();
    aliceDb.dispose();
    bobDb.dispose();
  }
}

Future<void> main(List<String> args) async {
  _LocalStack? stack;
  try {
    if (args.length != 1) throw ArgumentError('Supply the local status env file.');
    final status = _parseStatus(args.single);
    final uri = Uri.tryParse(status['API_URL'] ?? '');
    final anon = status['ANON_KEY'];
    final service = status['SERVICE_ROLE_KEY'];
    if (uri == null || anon == null || service == null ||
        anon.isEmpty || service.isEmpty) {
      throw StateError('Local Supabase status is missing its connection settings.');
    }
    stack = _LocalStack(uri, anon, service);
    await _run(stack).timeout(const Duration(minutes: 2));
    stdout.writeln('Local Supabase: two-account auth, invite, isolation, sync conflict, replay, tombstone and sign-out passed.');
  } on StateError catch (error) {
    stderr.writeln('Local Supabase check failed: ${error.message}');
    exitCode = 1;
  } on Object catch (error) {
    stderr.writeln('Local Supabase check failed: ${error.runtimeType}');
    exitCode = 1;
  } finally {
    stack?.close();
  }
}
