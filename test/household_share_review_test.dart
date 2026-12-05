import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/household_share_plan.dart';
import 'package:recipe_organizer/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('review snapshots the exact selection and sample copy never overwrites', () {
    final samples = ShareReviewSamples();
    final source = samples.sources.first;
    final destination = samples.destinations.first;
    final selection = {source.records.first.key};
    final plan = HouseholdSharePlan(
      source: source, destination: destination, selections: selection,
    );
    selection..clear()..add(source.records.last.key);
    expect(plan.records.single.title, 'Sample toast');
    expect(samples.recordsAt(destination), isEmpty);
    expect(samples.copy(plan), (copied: 1, skipped: 0));
    expect(samples.copy(plan), (copied: 0, skipped: 1));
    expect(samples.recordsAt(destination).single.title, 'Sample toast');
    expect(samples.recordsAt(samples.destinations.last), isEmpty);
    expect(source.records, hasLength(3));

    for (final invalid in [<String>{}, {'pantry_item:not-in-source'}]) {
      expect(() => HouseholdSharePlan(
        source: source, destination: destination, selections: invalid,
      ), throwsFormatException);
    }
    final forgedPlan = HouseholdSharePlan(
      source: source,
      destination: const ShareDestination('other', 'Not the sample destination'),
      selections: {source.records.first.key},
    );
    expect(() => samples.copy(forgedPlan), throwsFormatException);
  });

  testWidgets('requires a destination, exact review, and explicit confirmation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(540, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> choose(String key, String name) async {
      await tap(find.byKey(ValueKey(key)));
      await tap(find.text(name).last);
    }

    final nav = find.descendant(
      of: find.byType(NavigationBar), matching: find.text('Household'),
    );
    await tap(nav);
    await tap(find.text('Previews for testing'));
    await tap(find.text('Share review demo'));

    final review = find.widgetWithText(FilledButton, 'Review selected records');
    expect(tester.widget<FilledButton>(review).onPressed, isNull);
    await choose('share-source', 'My kitchen (sample)');
    await choose('share-destination', 'Family household (sample)');
    await tap(find.byKey(const ValueKey('share-recipe:toast')));
    expect(find.text('1 selected'), findsOneWidget);
    await choose('share-destination', 'Test household (sample)');
    expect(find.text('0 selected'), findsOneWidget);
    expect(tester.widget<FilledButton>(review).onPressed, isNull);
    await tap(find.byKey(const ValueKey('share-recipe:toast')));

    await tap(review);
    expect(find.text('To: Test household (sample)'), findsOneWidget);
    expect(find.text('2 slices of bread'), findsOneWidget);
    expect(find.text('Sample beans'), findsNothing);
    final copy = find.widgetWithText(FilledButton, 'Copy selected sample records');
    expect(tester.widget<FilledButton>(copy).onPressed, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('No sample records copied yet.'), findsOneWidget);
    await tap(review);
    expect(tester.widget<FilledButton>(copy).onPressed, isNull);
    await tap(find.byKey(const ValueKey('share-confirm')));
    await tap(copy);
    expect(find.textContaining('Copied 1 sample record.'), findsOneWidget);
    expect(find.text('Sample toast'), findsNWidgets(2));
    expect(find.text('Sample beans'), findsOneWidget);

    await choose('share-destination', 'Family household (sample)');
    expect(find.text('No sample records copied yet.'), findsOneWidget);
    await tap(find.byKey(const ValueKey('share-recipe:toast')));
    await choose('share-source', 'Weekend kitchen (sample)');
    expect(find.text('0 selected'), findsOneWidget);
    expect(tester.widget<FilledButton>(review).onPressed, isNull);
  });
}
