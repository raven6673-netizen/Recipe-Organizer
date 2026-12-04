import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/offline_sync_demo.dart';
import 'package:recipe_organizer/offline_sync_demo_page.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('queued edit survives a reopen and retries without applying twice', () {
    final folder = Directory.systemTemp.createTempSync();
    final file = '${folder.path}${Platform.pathSeparator}demo.sqlite';
    addTearDown(() => folder.deleteSync(recursive: true));

    final first = OfflineSyncDemo(sqlite3.open(file));
    first.queueEdit(5);
    final id = first.pending!.id;
    first.close();

    final reopened = OfflineSyncDemo(sqlite3.open(file));
    addTearDown(reopened.close);
    expect(reopened.pending?.id, id);
    expect(reopened.local, (revision: 1, quantity: 2));
    reopened.sync(loseReply: true);
    expect(reopened.shared, (revision: 2, quantity: 5));
    expect(reopened.pending?.id, id);
    reopened.sync();
    expect(reopened.shared, (revision: 2, quantity: 5));
    expect(reopened.local, reopened.shared);
    expect(reopened.pending, isNull);
  });

  test('keeping an edit queues a new operation based on the reviewed version', () {
    final demo = OfflineSyncDemo(sqlite3.openInMemory());
    addTearDown(demo.close);
    demo.queueEdit(6);
    final original = demo.pending!.id;
    demo.otherDeviceEdit(9);
    demo.sync();
    expect(demo.pending?.conflict, (revision: 2, quantity: 9));
    expect(demo.shared.quantity, 9);
    demo.resolve(keepMine: true);
    expect(demo.pending?.id, isNot(original));
    expect(demo.pending?.base, 2);
    expect(demo.pending?.quantity, 6);
    demo.otherDeviceEdit(8);
    demo.sync();
    expect(demo.pending?.conflict, (revision: 3, quantity: 8));
    demo.resolve(keepMine: false);
    expect(demo.pending, isNull);
    expect(demo.local, (revision: 3, quantity: 8));
    expect(demo.shared, demo.local);

    demo.queueEdit(3);
    demo.otherDeviceEdit(4);
    demo.sync();
    demo.resolve(keepMine: true);
    demo.sync();
    expect(demo.shared, (revision: 5, quantity: 3));
    expect(demo.pending, isNull);
  });

  testWidgets('shows a queued offline edit and resolves a newer shared edit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 950);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final demo = OfflineSyncDemo(sqlite3.openInMemory());
    await tester.pumpWidget(MaterialApp(
      home: OfflineSyncDemoPage(open: () async => demo),
    ));
    await tester.pumpAndSettle();

    Future<void> tap(String text) async {
      final button = find.text(text);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tap('Edit quantity');
    await tester.enterText(find.byType(TextFormField), '5');
    await tap('Queue edit');
    expect(find.text('Queued: 5 cans'), findsOneWidget);
    expect(tester.widget<FilledButton>(
      find.ancestor(of: find.text('Sync now'), matching: find.byWidgetPredicate((widget) => widget is FilledButton)).first,
    ).onPressed, isNull);

    await tap('Simulate another device edit');
    await tester.enterText(find.byType(TextFormField), '8');
    await tap('Save shared change');
    await tap('Simulated connection');
    await tap('Sync now');
    expect(find.text('Choose a version'), findsOneWidget);
    expect(find.text('Your queued edit: 5 cans'), findsOneWidget);
    expect(find.text('The shared edit: 8 cans'), findsOneWidget);
    await tap('Keep shared edit');
    expect(find.text('Last synced on this device: 8 cans'), findsOneWidget);
    expect(find.text('Choose a version'), findsNothing);
    expect(demo.pending, isNull);
  });
}
