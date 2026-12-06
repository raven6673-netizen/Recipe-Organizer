import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/live_text_camera.dart';
import 'package:recipe_organizer/live_text_engine.dart';
import 'package:recipe_organizer/live_text_scan_page.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';

class FakeLiveCamera implements LiveTextCamera {
  ValueChanged<LiveFrame>? emit;
  int closes = 0, photos = 0;

  @override
  Future<void> start(ValueChanged<LiveFrame> onFrame, VoidCallback onCameraError) async => emit = onFrame;

  @override
  Widget buildPreview() => const Text('Live preview');

  @override
  Future<String?> takePhoto() async {
    photos++;
    return '/tmp/steady.jpg';
  }

  @override
  Future<void> close() async => closes++;
}

LiveLine line(String text, double left, double top, {double right = 0.45}) =>
    LiveLine(text, LiveBox(left, top, right, top + 0.03));

void main() {
  late FakeLiveCamera camera;
  setUp(() {
    camera = FakeLiveCamera();
    PantryLabelScanner.testLiveCamera = (_) => camera;
  });
  tearDown(() => PantryLabelScanner.testLiveCamera = null);

  Future<void> open(WidgetTester tester, Future<void> Function(BuildContext) action) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
        TextButton(onPressed: () => action(context), child: const Text('Scan')))));
    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
  }

  testWidgets('label scan votes over frames and keeps nutrition rows together', (tester) async {
    ({String text, String? alignedNutrition})? result;
    await open(tester, (context) async =>
        result = await PantryLabelScanner.capture(context: context, alignNutrition: true));
    expect(find.text('Live preview'), findsOneWidget);
    for (final misread in ['Tota1 Fat 2g', 'Total Fat 2g', 'Total Fat 2g', 'Total Fat 2g']) {
      camera.emit!(LiveFrame([
        line('Nutrition Facts', 0.1, 0.1),
        line('Calories 120', 0.1, 0.2),
        line(misread, 0.1, 0.3),
        line('3%', 0.8, 0.301, right: 0.9),
      ]));
    }
    await tester.pump();
    expect(find.text('Lines read: 4 · confirmed: 4'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('use-live-text')));
    await tester.pumpAndSettle();
    expect(result!.text, 'Nutrition Facts\nCalories 120\nTotal Fat 2g 3%');
    expect(result!.alignedNutrition, contains('Total Fat 2g 3%'));
    expect(camera.closes, 1);
  });

  testWidgets('"Take a photo instead" falls back to the photo reader', (tester) async {
    PantryLabelScanner.testCapture = () async => 'From a photo';
    addTearDown(() => PantryLabelScanner.testCapture = null);
    ({String text, String? alignedNutrition})? result;
    await open(tester, (context) async => result = await PantryLabelScanner.capture(context: context));
    await tester.tap(find.text('Take a photo instead'));
    await tester.pumpAndSettle();
    expect(result!.text, 'From a photo');
  });

  testWidgets('fine print and gallery never open the live camera', (tester) async {
    PantryLabelScanner.testCapture = () async => 'Photo';
    addTearDown(() => PantryLabelScanner.testCapture = null);
    ({String text, String? alignedNutrition})? result;
    await open(tester, (context) async =>
        result = await PantryLabelScanner.capture(context: context, finePrint: true));
    expect(find.text('Live preview'), findsNothing);
    expect(result!.text, 'Photo');
  });

  testWidgets('steady mode takes the photo once the page holds still', (tester) async {
    LiveScanResult? result;
    await open(tester, (context) async => result = await Navigator.of(context).push<LiveScanResult>(
      MaterialPageRoute(builder: (_) => LiveTextScanPage(
        mode: LiveScanMode.steady, title: 'Page', hint: 'Hold still', createCamera: (_) => camera,
      )),
    ));
    LiveFrame at(double y, {double sharpness = 0.9}) =>
        LiveFrame([line('2 cups flour', 0.1, y), line('1 egg', 0.1, y + 0.1)], sharpness: sharpness);
    // Moving, then still but blurred: no photo yet.
    camera.emit!(at(0.1));
    camera.emit!(at(0.2));
    camera.emit!(at(0.3));
    camera.emit!(at(0.3, sharpness: 0.2));
    await tester.pump();
    expect(camera.photos, 0);
    for (var i = 0; i < 3; i++) {
      camera.emit!(at(0.3));
    }
    await tester.pumpAndSettle();
    expect(camera.photos, 1);
    expect(result!.photoPath, '/tmp/steady.jpg');
    expect(camera.closes, 1);
  });

  testWidgets('an ingredient column beside the nutrition table stays apart', (tester) async {
    ({String text, String? alignedNutrition})? result;
    await open(tester, (context) async =>
        result = await PantryLabelScanner.capture(context: context, alignNutrition: true));
    const ingredients = LiveBox(0.05, 0.3, 0.45, 0.42);
    const names = LiveBox(0.55, 0.3, 0.75, 0.42);
    const values = LiveBox(0.8, 0.3, 0.95, 0.42);
    LiveLine at(String text, LiveBox block, double top) =>
        LiveLine(text, LiveBox(block.left, top, block.right, top + 0.03), const [], block);
    for (var i = 0; i < 3; i++) {
      camera.emit!(LiveFrame([
        at('INGREDIENTS: Chicken Stock, Enriched', ingredients, 0.30),
        at('Egg Noodles, Cream, Potassium', ingredients, 0.34),
        at('Chloride, Soy Protein Isolate.', ingredients, 0.38),
        at('Calories', names, 0.30),
        at('Total Fat 3g', names, 0.34),
        at('Sodium 690mg', names, 0.38),
        at('110', values, 0.30),
        at('4%', values, 0.34),
        at('30%', values, 0.38),
      ]));
    }
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('use-live-text')));
    await tester.pumpAndSettle();
    expect(result!.text, contains('INGREDIENTS: Chicken Stock, Enriched\nEgg Noodles, Cream, Potassium\nChloride, Soy Protein Isolate.'));
    expect(result!.alignedNutrition, contains('Total Fat 3g 4%'));
    expect(result!.alignedNutrition, contains('Sodium 690mg 30%'));
    expect(result!.alignedNutrition, isNot(contains('Potassium')));
  });

  test('ingredient lists are not taken for nutrition tables', () {
    expect(PantryLabelScanner.nutritionBlock(['Calories 110', 'Total Fat 3g 4%']), isTrue);
    expect(PantryLabelScanner.nutritionBlock(['Isolate, Whey Powder, Parsley,', 'Sodium Phosphate, Garlic Powder,']), isFalse);
    expect(PantryLabelScanner.nutritionBlock(['INGREDIENTS: Soy Protein']), isFalse);
  });
}
