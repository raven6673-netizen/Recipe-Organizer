import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cooking_timer.dart';
import 'package:recipe_organizer/recipe_cook_estimate.dart';
import 'package:recipe_organizer/recipe_cook_page.dart';

void main() {
  test('only suggests one explicit step duration, not a range or sequence', () {
    Duration? hint(String text) => RecipeCookEstimate.singleTimerFor(text);
    expect(hint('Simmer for 5 minutes.'), const Duration(minutes: 5));
    expect(hint('Rest for 1 hour 20 minutes.'), const Duration(minutes: 80));
    expect(hint('Whisk for 45 seconds.'), const Duration(seconds: 45));
    for (final ambiguous in [
      'Simmer for 5–7 minutes.',
      'Wait up to 5 minutes.',
      'Check after 5 minutes.',
      'Cook roughly 5 minutes.',
      'Bake 4 minutes, then broil 1 minute.',
      'Warm 30 seconds or 1 minute.',
      'Stir for 1/2 minute.',
      'Cook 5 minutes each side.',
      'Mix until combined.',
      'Rest for 30 hours.',
    ]) {
      expect(hint(ambiguous), isNull, reason: ambiguous);
    }
  });

  test('counts monotonic elapsed time and preserves remaining time when paused', () {
    var micros = 0;
    final timer = CookingCountdown(() => micros);
    expect(timer.reading.phase, CookingTimerPhase.idle);
    timer.start(const Duration(seconds: 5));
    micros += 1450000;
    expect(timer.reading.seconds, 4);
    timer.pause();
    micros += 65000000;
    expect(timer.reading, (phase: CookingTimerPhase.paused, seconds: 4));
    timer.resume();
    micros += 3800000;
    expect(timer.reading, (phase: CookingTimerPhase.finished, seconds: 0));
    timer.resume();
    expect(timer.reading.phase, CookingTimerPhase.finished);
    timer.clear();
    expect(timer.reading.phase, CookingTimerPhase.idle);
    expect(() => timer.start(Duration.zero), throwsArgumentError);
    expect(() => timer.start(const Duration(hours: 25)), throwsArgumentError);
    expect(CookingCountdown.display(3901), '1:05:01');
  });

  testWidgets('keeps the timer across steps and the ingredients sheet', (tester) async {
    var micros = 0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 950);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(home: RecipeCookPage(
      title: 'Example recipe',
      steps: const ['Stir for 3 seconds.', 'Serve.'],
      ingredients: const ['1 cup beans'],
      elapsedMicros: () => micros,
    )));
    await tester.pumpAndSettle();

    Future<void> tap(Finder control) async {
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Set timer'));
    expect(find.textContaining('Suggested from this step'), findsOneWidget);
    final fields = find.byType(TextField);
    expect(tester.widget<TextField>(fields.at(1)).controller?.text, '3');
    await tap(find.text('Start timer'));
    expect(find.text('Timer 00:03'), findsOneWidget);
    micros = 1000000;
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Timer 00:02'), findsOneWidget);
    await tap(find.text('Pause timer'));
    micros = 4000000;
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Timer 00:02 (paused)'), findsOneWidget);
    await tap(find.text('Resume timer'));
    await tap(find.text('Next step'));
    expect(find.text('Step 2 of 2'), findsOneWidget);
    await tap(find.text('Ingredients'));
    micros = 6100000;
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Time’s up'), findsWidgets);
    await tap(find.byTooltip('Close ingredients'));
    expect(find.text('Step 2 of 2'), findsOneWidget);
    expect(find.text('Time’s up'), findsOneWidget);
    await tap(find.text('Clear timer'));
    expect(find.text('Set timer'), findsOneWidget);
  });

  testWidgets('leaving with an active timer asks before discarding it', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => RecipeCookPage(title: 'Example recipe',
            steps: const ['Mix.'], ingredients: const [], elapsedMicros: () => 0),
        )),
        child: const Text('Open test recipe'),
      ),
    ))));

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Open test recipe');
    await tap('Set timer');
    expect(tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start timer')).onPressed, isNull);
    await tester.enterText(find.byType(TextField).first, '2');
    await tester.pumpAndSettle();
    await tap('Start timer');
    await tap('Finish cooking');
    expect(find.text('Leave cooking mode?'), findsOneWidget);
    await tap('Keep cooking');
    expect(find.text('Timer 02:00'), findsOneWidget);
    await tap('Finish cooking');
    await tap('Leave and stop timer');
    expect(find.text('Open test recipe'), findsOneWidget);
  });
}
