import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_date_scan.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  List<String> read(String text) =>
      PantryDateScan.candidates(text).map((item) => item.dateKey).toList();

  test('reads stamped dates and does not guess ambiguous month/day order', () {
    expect(read('BEST IF USED BY\n29 FEB 2028 LOT 3'), ['2028-02-29']);
    expect(read('EXP: 2027-12-31 14:35'), ['2027-12-31']);
    expect(read('USE BY 17SEP27'), ['2027-09-17']);
    expect(read('Best before September 17, 2027'), ['2027-09-17']);
    expect(read('Sell by 01/04/27'), ['2027-01-04', '2027-04-01']);
    expect(read('31.12.2027'), ['2027-12-31']);
    expect(read('MFG 2026-02-03 EXP 2027-04-05'), ['2027-04-05']);
    expect(PantryDateScan.candidates('Best by 2027-12-31').single.kind,
        'Best before');
  });

  test('reads faint and wrapped stamps while keeping compact lots out', () {
    expect(read('BBE: 2028–O2–29'), ['2028-02-29']);
    expect(read('EXP 12/\n31/2027 LOT 543'), ['2027-12-31']);
    expect(read('BEST USED BY 2027 12 31'), ['2027-12-31']);
    expect(read('EXP 123127'), ['2027-12-31']);
    expect(read('EXP 010427'), ['2027-01-04', '2027-04-01']);
    expect(read('LOT 123127'), isEmpty);
    expect(read('EXP\nMFG 123127'), isEmpty);
  });

  test('reads named stamps next to the printing codes seen on packages', () {
    expect(
        read('BEST IF USED BY SEP1627MUF 06:30 L06 60724 3'), ['2027-09-16']);
    expect(read('BEST BEFORE:MAR/02/2027'), ['2027-03-02']);
    expect(read('AUG 23 2028 CSP 06246'), ['2028-08-23']);
    expect(read('BEST IF USED BY\n07 DEC 2027 ST'), ['2027-12-07']);
    expect(read('A L2009 BBD:03.31.2026'), ['2026-03-31']);
    expect(read('MFG AUG 23 2028 CSP'), isEmpty);
  });

  test('requires a complete valid date and skips manufacture and lot text', () {
    for (final input in [
      'EXP 29 FEB 2027',
      'EXP 04/31/2027',
      'Use by 03/04',
      'LOT 27APR26',
      'MFG\n2026-04-27',
      'MFG 24 SEP 2026',
      'LOT 24ABC\n42726',
      'Best by JAN 2027',
      'Best by JAN2027',
      'EXP ABC\nMFG 2027-12-31',
      '12/2027',
    ]) {
      expect(read(input), isEmpty, reason: input);
    }
  });

  testWidgets('scanned expiry changes only after date choice and Save item',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1050);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    var scan = 'EXP 01/04/27';
    PantryLabelScanner.testCapture = () async => scan;
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryLabelScanner.testCapture = null;
      db.close();
    });
    db.put(const PantryItem(
        name: 'Example sauce', quantity: 1, expiry: '2027-02-01'));
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Finder inReview(String label) => find.descendant(
          of: find.byType(PantryDateReview),
          matching: find.text(label),
        );

    await tap(find.text('Example sauce'));
    await tap(find.text('Scan date'));
    expect(find.text('Current pantry date: 2027-02-01'), findsOneWidget);
    final use = find.widgetWithText(FilledButton, 'Use date');
    expect(tester.widget<FilledButton>(use).onPressed, isNull);
    await tap(inReview('Cancel'));
    expect(db.load().single.expiry, '2027-02-01');

    scan = 'LOT 27APR27';
    await tap(find.text('Scan date'));
    expect(find.textContaining('No complete date was found'), findsOneWidget);
    expect(find.text('Use date'), findsNothing);
    expect(find.text('Pick manually'), findsOneWidget);
    scan = 'EXP 01/04/27';
    await tap(inReview('Scan again'));
    await tap(find.textContaining('April 1, 2027'));
    await tap(use);
    expect(db.load().single.expiry, '2027-02-01');
    await tap(find.text('Save item'));
    expect(db.load().single.expiry, '2027-04-01');
  });
}
