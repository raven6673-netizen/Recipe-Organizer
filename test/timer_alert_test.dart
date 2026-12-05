import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/recipe_cook_page.dart';
import 'package:recipe_organizer/timer_alert.dart';

class FakeAlert implements TimerAlert {
  int starts = 0, stops = 0;
  bool ringing = false;
  @override
  void start() { starts++; ringing = true; }
  @override
  void stop() { stops++; ringing = false; }
}

void main() {
  Future<void> setTimerSeconds(WidgetTester tester, String seconds) async {
    await tester.tap(find.text('Set timer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '0');
    await tester.enterText(find.byType(TextField).at(1), seconds);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start timer'));
    await tester.pumpAndSettle();
  }

  testWidgets('rings once when the countdown reaches zero and stops on Clear', (tester) async {
    var micros = 0;
    final alert = FakeAlert();
    await tester.pumpWidget(MaterialApp(home: RecipeCookPage(
      title: 'Tea', steps: const ['Steep.'], ingredients: const [],
      elapsedMicros: () => micros, alert: alert,
    )));
    await setTimerSeconds(tester, '3');
    micros = 2000000;
    await tester.pump(const Duration(milliseconds: 250));
    expect(alert.ringing, isFalse);
    micros = 3000000;
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Time’s up'), findsOneWidget);
    expect(alert.ringing, isTrue);
    // Later frames and rebuilds must not restart it.
    await tester.pump(const Duration(seconds: 1));
    tester.element(find.byType(RecipeCookPage)).markNeedsBuild();
    await tester.pump();
    expect(alert.starts, 1);
    await tester.tap(find.text('Clear timer'));
    await tester.pumpAndSettle();
    expect(alert.ringing, isFalse);
    expect(find.text('Set timer'), findsOneWidget);
  });

  testWidgets('a cancelled timer never rings; leaving the screen stops a ringing one', (tester) async {
    var micros = 0;
    final alert = FakeAlert();
    await tester.pumpWidget(MaterialApp(home: RecipeCookPage(
      title: 'Tea', steps: const ['Steep.'], ingredients: const [],
      elapsedMicros: () => micros, alert: alert,
    )));
    await setTimerSeconds(tester, '3');
    await tester.tap(find.text('Cancel timer'));
    await tester.pumpAndSettle();
    micros = 10000000;
    await tester.pump(const Duration(seconds: 1));
    expect(alert.starts, 0);

    await setTimerSeconds(tester, '3');
    micros = 14000000;
    await tester.pump(const Duration(milliseconds: 250));
    expect(alert.ringing, isTrue);
    await tester.pumpWidget(const MaterialApp(home: Text('Elsewhere')));
    expect(alert.ringing, isFalse);
  });

  testWidgets('device alert vibrates until stopped or the time limit passes', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add('${call.method}:${call.arguments}');
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    int count(String prefix) => calls.where((c) => c.startsWith(prefix)).length;

    final alert = DeviceTimerAlert(limit: const Duration(seconds: 10), vibrateEvery: const Duration(seconds: 2));
    alert.start();
    alert.start(); // ignored while ringing
    await tester.pump();
    expect(alert.ringing, isTrue);
    expect(count('HapticFeedback.vibrate'), 1);
    // Tests run on the desktop host, so the desktop alert sound is used.
    expect(count('SystemSound.play'), 1);
    await tester.pump(const Duration(seconds: 4));
    expect(count('HapticFeedback.vibrate'), 3);
    alert.stop();
    await tester.pump(const Duration(seconds: 4));
    expect(count('HapticFeedback.vibrate'), 3);
    expect(alert.ringing, isFalse);

    alert.start();
    await tester.pump(const Duration(seconds: 11));
    expect(alert.ringing, isFalse, reason: 'stops by itself after the limit');
    final afterLimit = count('HapticFeedback.vibrate');
    await tester.pump(const Duration(seconds: 6));
    expect(count('HapticFeedback.vibrate'), afterLimit);
  });
}
