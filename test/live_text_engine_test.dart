import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/live_text_engine.dart';

/// A line at row [y] spanning [left]..[right], words spread evenly.
LiveLine line(String text, double y, {double left = 0.1, double right = 0.9}) {
  final words = text.split(' ');
  final step = (right - left) / words.length;
  return LiveLine(text, LiveBox(left, y, right, y + 0.03), [
    for (var i = 0; i < words.length; i++)
      LiveWord(words[i], LiveBox(left + step * i, y, left + step * (i + 1) - 0.01, y + 0.03)),
  ]);
}

/// Swaps one character for a look-alike, the way OCR slips.
String slip(String text, math.Random random) {
  const swaps = {'l': '1', 'o': '0', 'e': 'c', 'a': 'o', 'n': 'm', 'r': 'n', 'i': 'l'};
  final positions = [for (var i = 0; i < text.length; i++) if (swaps.containsKey(text[i])) i];
  if (positions.isEmpty) return text;
  final at = positions[random.nextInt(positions.length)];
  return text.replaceRange(at, at + 1, swaps[text[at]]!);
}

const card = [
  'Grandma Kica Almond Poppy Seed Cookies',
  '1 cup butter softened',
  '1 1/2 cups sugar',
  '1 egg',
  '1 teaspoon almond extract',
  'Preheat oven to 350 degrees F',
];

void main() {
  test('votes each line back to the true text through per-frame slips', () {
    final random = math.Random(7);
    final reader = LivePageReader();
    for (var frame = 0; frame < 9; frame++) {
      // Each frame misreads about half the lines in one character.
      reader.add(LiveFrame([
        for (final (index, text) in card.indexed)
          line(random.nextBool() ? slip(text, random) : text, 0.1 + index * 0.08),
      ], sharpness: 1));
    }
    expect(reader.text.split('\n'), card);
    expect(reader.settled, card.length);
  });

  test('follows lines while the hand moves the phone', () {
    final reader = LivePageReader();
    for (var frame = 0; frame < 6; frame++) {
      final dx = frame * 0.02, dy = frame * 0.015;
      reader.add(LiveFrame([
        for (final (index, text) in card.indexed)
          LiveLine(text, LiveBox(0.1 + dx, 0.1 + index * 0.08 + dy, 0.9 + dx, 0.13 + index * 0.08 + dy)),
      ]));
    }
    expect(reader.lines, hasLength(card.length), reason: 'no line split into two tracks');
    expect(reader.text.split('\n'), card);
  });

  test('a sharp frame outweighs blurry ones', () {
    final reader = LivePageReader(settleAfter: 2);
    reader.add(LiveFrame([line('1 cup butter softened', 0.2)], sharpness: 5));
    reader.add(LiveFrame([line('1 cup buttec softenc', 0.2)], sharpness: 1));
    reader.add(LiveFrame([line('1 cup buttec softenc', 0.2)], sharpness: 1));
    reader.add(LiveFrame([line('1 cup butter softened', 0.2)], sharpness: 5));
    expect(reader.text, '1 cup butter softened');
  });

  test('keeps two columns apart: each item on its own line, left column first', () {
    final reader = LivePageReader();
    for (var frame = 0; frame < 3; frame++) {
      reader.add(LiveFrame([
        line('1 cup butter', 0.2, left: 0.05, right: 0.45),
        line('1 teaspoon vanilla', 0.2, left: 0.55, right: 0.95),
        line('1 egg', 0.3, left: 0.05, right: 0.3),
      ]));
    }
    expect(reader.text, '1 cup butter\n1 teaspoon vanilla\n1 egg');
  });

  test('ignores text seen in only one frame', () {
    final reader = LivePageReader();
    reader.add(LiveFrame([line('1 egg', 0.3), line('glare noise', 0.6)]));
    reader.add(LiveFrame([line('1 egg', 0.3)]));
    reader.add(LiveFrame([line('1 egg', 0.3)]));
    expect(reader.text, '1 egg');
  });

  const label = 'INGREDIENTS WATER TOMATO PASTE DISTILLED VINEGAR HIGH FRUCTOSE CORN SYRUP SALT SPICE ONION POWDER';

  /// The can turned so the label slides left; words near the edges are
  /// squeezed by the curve and misread.
  LiveFrame turned(int frame, {bool garbleEdges = true, double speed = 0.17}) {
    final words = label.split(' ');
    const spacing = 0.12;
    final offset = frame * speed;
    return LiveFrame([
      LiveLine(label, const LiveBox(0, 0.4, 1, 0.43), [
        for (var i = 0; i < words.length; i++)
          () {
            final x = 0.5 + i * spacing - offset;
            final edge = (x - 0.5).abs() > 0.3;
            return LiveWord(garbleEdges && edge ? 'x${words[i]}z' : words[i], LiveBox(x - 0.05, 0.4, x + 0.05, 0.43));
          }(),
      ].where((word) => word.box.centerX > -0.1 && word.box.centerX < 1.1).toList()),
    ]);
  }

  test('stitches a turning label from the flat middle strip only', () {
    final reader = LiveWrapReader();
    for (var frame = 0; frame < 9; frame++) {
      reader.add(turned(frame));
    }
    expect(reader.text, label);
    expect(reader.text, isNot(contains('x')), reason: 'squeezed edge words are never used');
  });

  test('stitches when the item turns the other way too', () {
    final reader = LiveWrapReader();
    for (var frame = 8; frame >= 0; frame--) {
      reader.add(turned(frame));
    }
    expect(reader.text, label);
  });

  test('a misread in one frame is outvoted when the item turns slowly', () {
    final reader = LiveWrapReader();
    var misread = false;
    for (var frame = 0; frame < 16; frame++) {
      final f = turned(frame, garbleEdges: false, speed: 0.09);
      final words = [
        for (final word in f.lines.single.words)
          LiveWord(!misread && word.text == 'VINEGAR' && (word.box.centerX - 0.5).abs() <= 0.22
              ? 'VIMEGAR' : word.text, word.box),
      ];
      misread = misread || words.any((word) => word.text == 'VIMEGAR');
      reader.add(LiveFrame([LiveLine(label, f.lines.single.box, words)]));
    }
    expect(reader.text, label);
  });

  test('waits for still, sharp frames before taking the photo', () {
    final watch = LiveSteadyWatch();
    LiveFrame at(double x, double sharpness) =>
        LiveFrame([LiveLine('Grandma cookies', LiveBox(x, 0.2, x + 0.5, 0.25))], sharpness: sharpness);
    expect(watch.add(at(0.10, 5)), isFalse);
    expect(watch.add(at(0.15, 5)), isFalse, reason: 'moving');
    expect(watch.add(at(0.15, 1)), isFalse, reason: 'blurry');
    expect(watch.add(at(0.15, 5)), isFalse);
    expect(watch.add(at(0.151, 5)), isFalse);
    expect(watch.add(at(0.152, 5)), isTrue);
  });

  test('dense print split differently between frames never mixes sentences', () {
    // Seen on a Nutrition Facts footnote: the same spot read as two
    // different line splits with the same word count.
    const first = 'a serving of food contributes to a daily';
    const typo = 'a serving of fond contributes to a daily';
    const other = 'of food contributes to a daily diet 2000';
    const box = LiveBox(0.1, 0.5, 0.9, 0.53);
    final reader = LivePageReader();
    for (final (text, sharpness) in [(first, 0.55), (other, 0.6), (typo, 0.5), (first, 0.55), (other, 0.6), (typo, 0.5)]) {
      reader.add(LiveFrame([LiveLine(text, box)], sharpness: sharpness));
    }
    final texts = reader.lines.map((line) => line.text).toList();
    expect(texts, contains(first));
    for (final text in texts) {
      expect([first, other], contains(text), reason: 'never a mix of the two splits');
    }
    expect(texts, hasLength(1), reason: 'one line per spot');
  });

  test('frames survive a round trip through the recording format', () {
    const frame = LiveFrame([
      LiveLine('Total Fat 3g', LiveBox(0.1, 0.2, 0.4, 0.23), [LiveWord('Total', LiveBox(0.1, 0.2, 0.2, 0.23))], LiveBox(0.1, 0.2, 0.5, 0.6)),
    ], sharpness: 0.75);
    final back = LiveFrame.fromJson(frame.toJson());
    expect(back.sharpness, 0.75);
    expect(back.lines.single.text, 'Total Fat 3g');
    expect(back.lines.single.block?.bottom, 0.6);
    expect(back.lines.single.words.single.box.right, 0.2);
  });
}
