import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_alarm/kitchen_alarm.dart';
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

  group('Android alarm vibration', () {
    late List<String> platform, alarm;
    Future<Object?> Function(MethodCall call)? alarmReply;

    setUp(() {
      platform = [];
      alarm = [];
      alarmReply = null;
    });

    void mockChannels(WidgetTester tester) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platform.add(call.method);
        return null;
      });
      messenger.setMockMethodCallHandler(KitchenAlarm.channel, (call) async {
        alarm.add('${call.method}${call.arguments == null ? '' : ':${call.arguments}'}');
        return alarmReply == null ? true : await alarmReply!(call);
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(KitchenAlarm.channel, null);
      });
    }

    int haptics() => platform.where((m) => m == 'HapticFeedback.vibrate').length;

    testWidgets('asks once for a repeating alarm vibration and cancels it on stop', (tester) async {
      mockChannels(tester);
      final alert = DeviceTimerAlert(alarmVibration: true);
      alert.start();
      await tester.pump(const Duration(seconds: 5));
      expect(alarm, ['vibrate:{pattern: [0, 800, 700], repeat: true}']);
      expect(haptics(), 0, reason: 'touch feedback is not used when the alarm vibration starts');
      alert.stop();
      await tester.pump();
      expect(alarm.last, 'cancel');
    });

    testWidgets('falls back to touch feedback when the device cannot vibrate', (tester) async {
      mockChannels(tester);
      alarmReply = (_) async => false;
      final alert = DeviceTimerAlert(alarmVibration: true, vibrateEvery: const Duration(seconds: 2));
      alert.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(haptics(), 3);
      alert.stop();
      await tester.pump();
      expect(alarm.where((c) => c == 'cancel'), isEmpty);
    });

    testWidgets('falls back to touch feedback when the plugin is missing', (tester) async {
      mockChannels(tester);
      alarmReply = (_) async => throw MissingPluginException();
      final alert = DeviceTimerAlert(alarmVibration: true, vibrateEvery: const Duration(seconds: 2));
      alert.start();
      await tester.pump();
      expect(haptics(), 1);
      alert.stop();
      await tester.pump(const Duration(seconds: 4));
      expect(haptics(), 1);
    });

    testWidgets('a stop during the request cancels the vibration it started', (tester) async {
      mockChannels(tester);
      final reply = Completer<Object?>();
      alarmReply = (_) => reply.future;
      final alert = DeviceTimerAlert(alarmVibration: true);
      alert.start();
      await tester.pump();
      alert.stop();
      reply.complete(true);
      await tester.pump();
      expect(alarm.last, 'cancel');
      expect(haptics(), 0);
    });

    testWidgets('the time limit cancels the alarm vibration', (tester) async {
      mockChannels(tester);
      final alert = DeviceTimerAlert(alarmVibration: true, limit: const Duration(seconds: 10));
      alert.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 11));
      expect(alert.ringing, isFalse);
      expect(alarm.last, 'cancel');
    });
  });
}
