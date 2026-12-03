import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/pantry_sweep_camera.dart';
import 'package:recipe_organizer/pantry_sweep_readings.dart';
import 'package:recipe_organizer/pantry_wraparound_scan.dart';

class FakePantrySweepCamera implements PantrySweepCamera {
  late ValueChanged<String> emitText;
  int starts = 0, closes = 0;

  @override
  Future<void> start(ValueChanged<String> onText, VoidCallback onCameraError) async {
    starts++;
    emitText = onText;
  }

  @override
  Widget buildPreview() => const Text('Test camera preview');

  @override
  Future<void> close() async {
    closes++;
  }
}

void main() {
  test('keeps novel sections and printed warnings, bounded and in order', () {
    final data = PantrySweepReadings();
    expect(data.add('1234'), isFalse);
    expect(data.add('Ingredients: Tomatoes, sea salt, vegetable broth,'), isTrue);
    expect(data.add('INGREDIENTS: TOMATOES, SEA SALT, VEGETABLE BROTH,'), isFalse);
    expect(data.add('sea salt, vegetable broth, celery.'), isTrue);
    expect(data.add('Contains: Celery.'), isTrue);
    expect(data.add('Whey.'), isTrue);
    expect(data.snapshot(), hasLength(4));
    for (var i = 0; i < PantrySweepReadings.limit; i++) {
      data.add('tomato extract number $i');
    }
    expect(data.snapshot(), hasLength(PantrySweepReadings.limit));
    expect(data.add('New read more words'), isFalse);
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
    camera.emitText('Ingredients: Tomatoes, sea salt, vegetable broth,');
    camera.emitText('Ingredients: Tomatoes, sea salt, vegetable broth,');
    camera.emitText('sea salt, vegetable broth, celery.\nContains: celery.');
    await tester.pump();
    expect(find.text('Text sections read: 2'), findsOneWidget);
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
