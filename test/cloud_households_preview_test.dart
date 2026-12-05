import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cloud_households_api.dart';
import 'package:recipe_organizer/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _origin = 'https://abcdefghijklmnopqrst.supabase.co';
const _key = 'sb_publishable_mock_only_0123456789012345';

void main() {
  test('staging configuration rejects arbitrary origins and secret keys', () {
    expect(CloudPreviewConfig.parse(_origin, _key), isNotNull);
    for (final url in [
      'http://abcdefghijklmnopqrst.supabase.co',
      'https://abcdefghijklmnopqrst.supabase.co.evil.invalid',
      '$_origin/auth',
      '$_origin?tenant=test',
      '$_origin:443',
      'https://account@abcdefghijklmnopqrst.supabase.co',
    ]) {
      expect(CloudPreviewConfig.parse(url, _key), isNull);
    }
    expect(CloudPreviewConfig.parse(_origin, 'sb_secret_not-a-public-key'), isNull);
    expect(CloudPreviewConfig.parse(_origin, ''), isNull);
  });

  test('staging client limits credentials to sign-in and scopes RPCs', () async {
    const memberId = '20000000-0000-4000-a000-000000000001';
    final invite = 'a' * 64;
    final history = <(String, Uri, Map<String, String>, Map<String, Object?>?)>[];
    var revoked = false;
    final api = StagingCloudHouseholds(
      CloudPreviewConfig.parse(_origin, _key)!,
      transport: (method, uri, headers, body) async {
        history.add((method, uri, headers, body));
        return switch (uri.path) {
          '/auth/v1/token' => (status: 200, data: {
            'access_token': 'synthetic.account.token',
            'refresh_token': 'discard-this-synthetic-refresh',
          }),
          '/rest/v1/recipe_households' => revoked
              ? (status: 401, data: {'message': 'do not show raw errors'})
              : (status: 200, data: [{'id': memberId, 'name': 'Staging kitchen'}]),
          '/rest/v1/rpc/recipe_issue_household_invite' => (status: 200, data: [{
            'invite_id': memberId, 'code': invite, 'expires_at': '2026-12-04T00:00:00Z',
          }]),
          '/rest/v1/rpc/recipe_accept_household_invite' => (status: 200, data: memberId),
          '/auth/v1/logout' => (status: 204, data: null),
          _ => (status: 404, data: null),
        };
      },
    );
    addTearDown(api.close);

    await expectLater(api.listHouseholds(),
        throwsA(isA<CloudFailure>().having((e) => e.kind, 'kind', CloudFailureKind.expired)));
    expect(history, isEmpty);
    await api.signIn('alex@example.invalid', 'demo-test-password');
    expect(history.first.$2.queryParameters, {'grant_type': 'password'});
    expect(history.first.$3, isNot(contains('authorization')));
    expect(history.first.$4, {
      'email': 'alex@example.invalid', 'password': 'demo-test-password',
    });

    expect((await api.listHouseholds()).single.name, 'Staging kitchen');
    expect((await api.issueInvite(memberId)).code, invite);
    await api.joinHousehold(invite);
    for (final request in history.skip(1)) {
      expect(request.$2.origin, _origin);
      expect(request.$3['authorization'], 'Bearer synthetic.account.token');
      expect(request.$3['apikey'], _key);
      expect(request.$4?.containsKey('password') ?? false, isFalse);
    }
    expect(history.last.$4, {'invite_code': invite});

    await api.signOut();
    expect(history.last.$2.queryParameters, {'scope': 'local'});
    final recorded = history.length;
    await expectLater(api.listHouseholds(), throwsA(isA<CloudFailure>()));
    expect(history.length, recorded);
    await api.signIn('alex@example.invalid', 'demo-test-password');
    revoked = true;
    await expectLater(api.listHouseholds(), throwsA(isA<CloudFailure>()));
    final afterExpired = history.length;
    await expectLater(api.listHouseholds(), throwsA(isA<CloudFailure>()));
    expect(history.length, afterExpired);
  });

  testWidgets('two demo accounts walk through a real invite screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();

    final tab = find.descendant(
      of: find.byType(NavigationBar), matching: find.text('Household'),
    );
    await tester.tap(tab);
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Previews for testing');
    await tap('Shared households preview');
    expect(find.textContaining('Demo only.'), findsOneWidget);
    await tap('Try as Alex');
    await tap('Create invite');
    final invite = tester
        .widget<SelectableText>(find.byKey(const ValueKey('invite-code')))
        .data!;
    await tap('Switch demo account');
    await tap('Try as Sam');
    expect(find.text('No shared households yet.'), findsOneWidget);
    await tap('Join with code');
    await tester.enterText(find.byType(TextFormField), invite);
    await tap('Join household');
    expect(find.text('Sample kitchen'), findsOneWidget);
    await tap('Join with code');
    await tester.enterText(find.byType(TextFormField), invite);
    await tap('Join household');
    expect(find.textContaining('already used'), findsOneWidget);
    expect(find.text('Sample kitchen'), findsOneWidget);
  });
}
