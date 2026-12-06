import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/live_text_camera.dart';
import 'package:recipe_organizer/live_text_engine.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/pantry_sweep_camera.dart';
import 'package:recipe_organizer/pantry_wraparound_scan.dart';

class FakePantrySweepCamera implements PantrySweepCamera {
  late ValueChanged<LiveFrame> emitFrame;
  int starts = 0, closes = 0;

  @override
  Future<void> start(ValueChanged<LiveFrame> onFrame, VoidCallback onCameraError) async {
    starts++;
    emitFrame = onFrame;
  }

  @override
  Widget buildPreview() => const Text('Test camera preview');

  @override
  Future<String?> takePhoto() async => null;

  @override
  Future<void> close() async {
    closes++;
  }
}

/// A can label turned past the camera: word [i] of each row sits at
/// 0.5 + 0.09 × (i − turn), so a few words are in the middle at a time.
LiveFrame canFrame(List<List<String>> rows, int turn, {Map<String, String> misread = const {}}) => LiveFrame([
  for (final (r, row) in rows.indexed)
    LiveLine(row.join(' '), LiveBox(0, 0.3 + r * 0.1, 1, 0.34 + r * 0.1), [
      for (final (i, word) in row.indexed)
        if (0.5 + 0.09 * (i - turn) case final x when x > 0 && x < 1)
          LiveWord(misread[word] ?? word, LiveBox(x - 0.04, 0.3 + r * 0.1, x + 0.04, 0.34 + r * 0.1)),
    ]),
]);

void main() {
  test('sharpness drops when the frame is blurred', () {
    const width = 64, height = 64;
    final sharp = Uint8List(width * height);
    final flat = Uint8List(width * height)..fillRange(0, width * height, 128);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        sharp[y * width + x] = (x ~/ 2 + y ~/ 2).isEven ? 20 : 230;
      }
    }
    expect(LiveSharpness.ofLuma(sharp, width, height, width, step: 1), greaterThan(0.9));
    expect(LiveSharpness.ofLuma(flat, width, height, width, step: 1), 0);
  });

  testWidgets('one start, multiple frames, and one stop open editable review', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(520, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final camera = FakePantrySweepCamera();
    Map<PantryLabelField, String>? reviewed;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) {
      return TextButton(
        onPressed: () async => reviewed = await Navigator.of(context).push<Map<PantryLabelField, String>>(
          MaterialPageRoute(builder: (_) => PantryWraparoundScan(
            existingWarnings: '',
            createSweepCamera: () => camera,
          )),
        ),
        child: const Text('Open label scanner'),
      );
    }))));
    Future<void> tap(String name) async {
      final finder = find.text(name);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap('Open label scanner');
    expect(find.text('Take first photo'), findsOneWidget);
    await tap('Continuous scan');
    await tap('Start continuous scan');
    expect(find.text('Test camera preview'), findsOneWidget);
    const label = [
      ['Ingredients:', 'Tomatoes,', 'sea', 'salt,', 'vegetable', 'broth,', 'celery.'],
      ['Contains:', 'celery.'],
    ];
    for (var turn = 0; turn <= 5; turn++) {
      camera.emitFrame(canFrame(label, turn));
      // The same view again, with the edge of the can misread.
      if (turn.isOdd) camera.emitFrame(canFrame(label, turn, misread: {'salt,': 'sait,'}));
    }
    await tester.pump();
    expect(find.text('Words read: 9'), findsOneWidget);
    await tap('Stop and review');
    expect(camera.starts, 1);
    expect(camera.closes, 1);
    expect(find.text('Tomatoes, sea salt, vegetable broth, celery.'), findsOneWidget);
    expect(reviewed, isNull);
    await tap('I checked the full ingredient list and warnings against the can');
    await tap('Use reviewed ingredients');
    expect(reviewed![PantryLabelField.ingredients], 'Tomatoes, sea salt, vegetable broth, celery.');
    expect(reviewed![PantryLabelField.claims], 'Contains: celery.');
  });
}
