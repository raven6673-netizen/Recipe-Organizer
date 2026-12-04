import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'household_sync_client.dart';

class CloudHousehold {
  const CloudHousehold(this.id, this.name);
  final String id;
  final String name;
}

class CloudInvite {
  const CloudInvite(this.id, this.code, this.expiresAt);
  final String id;
  final String code;
  final DateTime expiresAt;
}

enum CloudFailureKind { signIn, expired, invalidInvite, unavailable }

class CloudFailure implements Exception {
  const CloudFailure(this.kind);
  final CloudFailureKind kind;
}

abstract class CloudHouseholdsApi {
  Future<void> signIn(String email, String password);
  Future<void> signOut();
  Future<List<CloudHousehold>> listHouseholds();
  Future<void> createHousehold(String name);
  Future<void> joinHousehold(String code);
  Future<CloudInvite> issueInvite(String householdId);
  Future<void> revokeInvite(String householdId, String inviteId);
  void close();
}

class CloudPreviewConfig {
  const CloudPreviewConfig._(this.origin, this.publishableKey);
  final Uri origin;
  final String publishableKey;

  static CloudPreviewConfig? fromBuild() => parse(
    const String.fromEnvironment('RECIPE_STAGING_SUPABASE_URL'),
    const String.fromEnvironment('RECIPE_STAGING_SUPABASE_PUBLISHABLE_KEY'),
  );

  static CloudPreviewConfig? parse(String url, String key) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !RegExp(r'^https://[a-z0-9]{20}\.supabase\.co/?$').hasMatch(url) ||
        !RegExp(r'^sb_publishable_[a-zA-Z0-9_-]{20,160}$').hasMatch(key)) {
      return null;
    }
    return CloudPreviewConfig._(uri, key);
  }
}

typedef CloudResponse = ({int status, Object? data});
typedef CloudTransport = Future<CloudResponse> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  Map<String, Object?>? body,
);

class StagingCloudHouseholds implements CloudHouseholdsApi {
  StagingCloudHouseholds(this.config, {CloudTransport? transport})
    : _transport = transport;

  final CloudPreviewConfig config;
  final CloudTransport? _transport;
  HttpClient? _client;
  String? _accessToken;
  String? _accountId;
  int _sessionVersion = 0;
  bool _closed = false;

  static final _idPattern = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  );
  static final _inviteCode = RegExp(r'^[a-f0-9]{64}$');
  static final _accessPattern = RegExp(
    r'^[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+$',
  );

  @override
  Future<void> signIn(String email, String password) async {
    final current = ++_sessionVersion;
    _accessToken = null;
    _accountId = null;
    final result = await _request(
      'POST', '/auth/v1/token',
      query: const {'grant_type': 'password'},
      body: {'email': email, 'password': password},
      signingIn: true,
    );
    final token = result is Map ? result['access_token'] : null;
    if (token is! String || token.length > 8192 ||
        !_accessPattern.hasMatch(token) || _closed ||
        current != _sessionVersion) {
      throw const CloudFailure(CloudFailureKind.signIn);
    }
    // Deliberately do not retain or persist refresh tokens or passwords.
    _accessToken = token;
    final user = result is Map ? result['user'] : null;
    final id = user is Map ? user['id'] : null;
    _accountId = id is String && _idPattern.hasMatch(id) ? id : null;
  }

  HouseholdSyncRemote stagingSyncRemote(String householdId) {
    final account = _accountId;
    if (_accessToken == null || _closed || account == null) {
      throw const CloudFailure(CloudFailureKind.expired);
    }
    final scope = SyncScope(config.origin.host.split('.').first, account, householdId);
    return _StagingSyncRemote(this, scope, _sessionVersion);
  }

  @override
  Future<void> signOut() async {
    final token = _accessToken;
    _sessionVersion++;
    _accessToken = null;
    _accountId = null;
    if (token != null && !_closed) {
      await _request(
        'POST', '/auth/v1/logout',
        query: const {'scope': 'local'}, token: token,
      );
    }
  }

  @override
  void close() {
    _sessionVersion++;
    _accessToken = null;
    _accountId = null;
    _closed = true;
    _client?.close(force: true);
  }

  String get _session =>
      _accessToken ?? (throw const CloudFailure(CloudFailureKind.expired));

  @override
  Future<List<CloudHousehold>> listHouseholds() async {
    final result = await _request(
      'GET', '/rest/v1/recipe_households',
      query: const {'select': 'id,name', 'order': 'name.asc,id.asc'},
      token: _session,
    );
    if (result is! List) throw const CloudFailure(CloudFailureKind.unavailable);
    final homes = <CloudHousehold>[];
    for (final row in result) {
      final id = row is Map ? row['id'] : null;
      final name = row is Map ? row['name'] : null;
      if (id is! String || !_idPattern.hasMatch(id) ||
          name is! String || name.isEmpty || name.runes.length > 60) {
        throw const CloudFailure(CloudFailureKind.unavailable);
      }
      homes.add(CloudHousehold(id, name));
    }
    return List.unmodifiable(homes);
  }

  @override
  Future<void> createHousehold(String name) async {
    await _rpc('recipe_create_household', {'household_name': name});
  }

  @override
  Future<void> joinHousehold(String code) async {
    if (!_inviteCode.hasMatch(code)) {
      throw const CloudFailure(CloudFailureKind.invalidInvite);
    }
    await _rpc(
      'recipe_accept_household_invite', {'invite_code': code},
      acceptingInvite: true,
    );
  }

  @override
  Future<CloudInvite> issueInvite(String householdId) async {
    final result = await _rpc('recipe_issue_household_invite', {
      'target': householdId,
    });
    if (result is List && result.length == 1 && result.single is Map) {
      final row = result.single as Map;
      final id = row['invite_id'];
      final code = row['code'];
      final rawTime = row['expires_at'];
      final time = rawTime is String ? DateTime.tryParse(rawTime) : null;
      if (id is String && _idPattern.hasMatch(id) &&
          code is String && _inviteCode.hasMatch(code) && time != null) {
        return CloudInvite(id, code, time);
      }
    }
    throw const CloudFailure(CloudFailureKind.unavailable);
  }

  @override
  Future<void> revokeInvite(String householdId, String inviteId) async {
    await _rpc('recipe_revoke_household_invite', {
      'target': householdId, 'target_invite': inviteId,
    });
  }

  Future<Object?> _rpc(
    String function, Map<String, Object?> body, {bool acceptingInvite = false}
  ) => _request(
    'POST', '/rest/v1/rpc/$function',
    token: _session, body: body, acceptingInvite: acceptingInvite,
  );

  Future<Object?> _request(
    String method, String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    String? token,
    bool signingIn = false,
    bool acceptingInvite = false,
  }) async {
    if (_closed) throw const CloudFailure(CloudFailureKind.unavailable);
    final uri = config.origin.replace(path: path, queryParameters: query);
    final headers = {
      'apikey': config.publishableKey,
      'accept': 'application/json',
      if (body != null) 'content-type': 'application/json',
      if (token != null) 'authorization': 'Bearer $token',
    };
    final CloudResponse response;
    try {
      response = await (_transport ?? _send)(method, uri, headers, body)
          .timeout(const Duration(seconds: 15));
    } on Object {
      _client?.close(force: true);
      _client = null;
      throw const CloudFailure(CloudFailureKind.unavailable);
    }
    final status = response.status;
    if (status >= 200 && status < 300) return response.data;
    if (signingIn && (status == 400 || status == 401 || status == 403)) {
      throw const CloudFailure(CloudFailureKind.signIn);
    }
    if (status == 401) {
      if (token == _accessToken) {
        _accessToken = null;
        _accountId = null;
      }
      throw const CloudFailure(CloudFailureKind.expired);
    }
    if (acceptingInvite && status == 400) {
      throw const CloudFailure(CloudFailureKind.invalidInvite);
    }
    // Do not surface transport, authentication, or server error bodies.
    throw const CloudFailure(CloudFailureKind.unavailable);
  }

  Future<CloudResponse> _send(
    String method, Uri uri, Map<String, String> headers, Map<String, Object?>? body
  ) async {
    final client = _client ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    final request = await client.openUrl(method, uri);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    if (body != null) request.write(jsonEncode(body));
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.listen((_) {}).cancel();
      return (status: response.statusCode, data: null);
    }
    final bytes = <int>[];
    final limit = uri.path == '/rest/v1/recipe_household_changes'
        ? 786432
        : 262144;
    await for (final chunk in response) {
      if (bytes.length + chunk.length > limit) {
        throw const FormatException('Response too large');
      }
      bytes.addAll(chunk);
    }
    return (
      status: response.statusCode,
      data: bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes)),
    );
  }
}

class _StagingSyncRemote implements HouseholdSyncRemote {
  _StagingSyncRemote(this._api, this.scope, this._session);

  final StagingCloudHouseholds _api;
  @override
  final SyncScope scope;
  final int _session;

  String _checkedToken() {
    if (_api._sessionVersion != _session || _api._accountId != scope.accountId) {
      throw const CloudFailure(CloudFailureKind.expired);
    }
    return _api._session;
  }

  @override
  Future<List<SyncChange>> readChanges({required int after, required int limit}) async {
    if (after < 0 || limit < 1 || limit > 10) {
      throw ArgumentError('Invalid change page bounds.');
    }
    final result = await _api._request(
      'GET', '/rest/v1/recipe_household_changes',
      query: {
        'select': 'household_id,change_cursor,record_kind,record_id,revision,operation,payload,changed_by,changed_at',
        'household_id': 'eq.${scope.householdId}',
        'change_cursor': 'gt.$after',
        'order': 'change_cursor.asc',
        'limit': '$limit',
      },
      token: _checkedToken(),
    );
    _checkedToken();
    if (result is! List || result.length > limit) {
      throw const FormatException('Invalid change page');
    }
    return [
      for (final row in result) _read(row),
    ];
  }

  SyncChange _read(Object? row) {
    if (row is! Map || row['household_id'] != scope.householdId) {
      throw const FormatException('Wrong change scope');
    }
    final key = SyncRecordKey(
      SyncKind.parse(row['record_kind'] as String), row['record_id'] as String,
    );
    final value = SyncValue.parse(key.kind, row['payload']);
    if (row['operation'] != (value.deleted ? 'delete' : 'put')) {
      throw const FormatException('Bad change operation');
    }
    return SyncChange(
      scopeKey: scope.key, key: key,
      cursor: row['change_cursor'] as int, revision: row['revision'] as int,
      value: value, actor: row['changed_by'] as String,
      changedAt: DateTime.parse(row['changed_at'] as String),
    );
  }

  @override
  Future<SyncPushResult> push(PendingSyncEdit edit) async {
    if (edit.scopeKey != scope.key || edit.conflict) {
      throw ArgumentError('Wrong edit scope or unresolved conflict.');
    }
    final result = await _api._request(
      'POST', '/rest/v1/rpc/recipe_apply_household_change',
      token: _checkedToken(),
      body: {
        'target': scope.householdId, 'kind': edit.key.kind.wire,
        'item': edit.key.id, 'op_id': edit.operationId,
        'expected_revision': edit.baseRevision,
        'action': edit.value.deleted ? 'delete' : 'put',
        'new_payload': edit.value.payload,
      },
    );
    _checkedToken();
    if (result is! List || result.length != 1 || result.single is! Map) {
      throw const FormatException('Invalid sync acknowledgement');
    }
    final row = result.single as Map;
    final status = switch (row['status']) {
      'applied' => SyncPushStatus.applied,
      'replayed' => SyncPushStatus.replayed,
      'conflict' => SyncPushStatus.conflict,
      _ => throw const FormatException('Unrecognized sync status'),
    };
    final revision = row['revision'] as int;
    final cursor = row['change_cursor'] as int;
    if (revision < 1 || cursor < 1) {
      throw const FormatException('Invalid acknowledgement version');
    }
    return (status: status, revision: revision, cursor: cursor);
  }
}

class DemoCloudHouseholds implements CloudHouseholdsApi {
  final _names = <String, String>{'demo-home': 'Sample kitchen'};
  final _members = <String, Set<String>>{'demo-home': {'Alex'}};
  final _invites = <String, (String, CloudInvite)>{};
  String? _person;
  int _next = 0;

  void choose(String name) => _person = name;

  String get _actor =>
      _person ?? (throw const CloudFailure(CloudFailureKind.expired));

  @override
  Future<void> signIn(String email, String password) async {
    throw const CloudFailure(CloudFailureKind.signIn);
  }

  @override
  Future<void> signOut() async {
    _person = null;
  }

  @override
  void close() {
    _person = null;
    _invites.clear();
    _names.clear();
    _members.clear();
  }

  @override
  Future<List<CloudHousehold>> listHouseholds() async => [
    for (final entry in _names.entries)
      if (_members[entry.key]!.contains(_actor))
        CloudHousehold(entry.key, entry.value),
  ];

  @override
  Future<void> createHousehold(String name) async {
    final id = 'demo-${++_next}';
    _names[id] = name;
    _members[id] = {_actor};
  }

  @override
  Future<void> joinHousehold(String code) async {
    final entry = _invites[code];
    if (entry == null || !entry.$2.expiresAt.isAfter(DateTime.now())) {
      throw const CloudFailure(CloudFailureKind.invalidInvite);
    }
    if (_members[entry.$1]!.add(_actor)) _invites.remove(code);
  }

  @override
  Future<CloudInvite> issueInvite(String householdId) async {
    if (_members[householdId]?.contains(_actor) != true) {
      throw const CloudFailure(CloudFailureKind.unavailable);
    }
    final code = (++_next).toRadixString(16).padLeft(64, '0');
    final invite = CloudInvite(
      code, code, DateTime.now().add(const Duration(hours: 24)),
    );
    _invites[code] = (householdId, invite);
    return invite;
  }

  @override
  Future<void> revokeInvite(String householdId, String inviteId) async {
    if (_members[householdId]?.contains(_actor) == true &&
        _invites[inviteId]?.$1 == householdId) {
      _invites.remove(inviteId);
    }
  }
}
