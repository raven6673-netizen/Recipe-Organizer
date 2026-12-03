import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
  Map<String, Object>? body,
);

class StagingCloudHouseholds implements CloudHouseholdsApi {
  StagingCloudHouseholds(this.config, {CloudTransport? transport})
    : _transport = transport;

  final CloudPreviewConfig config;
  final CloudTransport? _transport;
  HttpClient? _client;
  String? _accessToken;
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
  }

  @override
  Future<void> signOut() async {
    final token = _accessToken;
    _sessionVersion++;
    _accessToken = null;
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
    String function, Map<String, Object> body, {bool acceptingInvite = false}
  ) => _request(
    'POST', '/rest/v1/rpc/$function',
    token: _session, body: body, acceptingInvite: acceptingInvite,
  );

  Future<Object?> _request(
    String method, String path, {
    Map<String, String>? query,
    Map<String, Object>? body,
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
      if (token == _accessToken) _accessToken = null;
      throw const CloudFailure(CloudFailureKind.expired);
    }
    if (acceptingInvite && status == 400) {
      throw const CloudFailure(CloudFailureKind.invalidInvite);
    }
    // Do not surface transport, authentication, or server error bodies.
    throw const CloudFailure(CloudFailureKind.unavailable);
  }

  Future<CloudResponse> _send(
    String method, Uri uri, Map<String, String> headers, Map<String, Object>? body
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
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 262144) {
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
