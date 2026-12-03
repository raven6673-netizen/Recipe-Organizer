import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/recipe_scan_review.dart';

void main() {
  test('suggests left turn for clockwise text and preserves upside-down sign', () {
    const horizontal = ScanLineEvidence(22, 1, 0.85);
    const right = ScanLineEvidence(22, 89, 0.75);
    const flipped = ScanLineEvidence(22, -179, 0.75);
    final original = RecipeScanQuality.measure([right, right, right]);
    expect(original.suggestedQuarterTurns, 3);
    expect(original.prefers(RecipeScanQuality.measure([horizontal, horizontal, horizontal])), isTrue);
    expect(RecipeScanQuality.measure([flipped, flipped, flipped]).suggestedQuarterTurns, 2);
    expect(RecipeScanQuality.measure([right]).suggestedQuarterTurns, 0);
    expect(RecipeScanQuality.measure([right, right, horizontal, horizontal]).suggestedQuarterTurns, 0);
  });

  test('does not replace a page with an upright but much shorter recognition', () {
    final original = RecipeScanQuality.measure(List.filled(5, const ScanLineEvidence(25, 89, 0.85)));
    final partial = RecipeScanQuality.measure(List.filled(3, const ScanLineEvidence(9, 0, 0.9)));
    expect(original.prefers(partial), isFalse);
    expect(partial.needsCare, isTrue);
    expect(RecipeScanQuality.measure(List.filled(4, const ScanLineEvidence(20, 0, 0.4))).needsCare, isTrue);
  });
}
