class ScanLineEvidence {
  const ScanLineEvidence(this.characters, this.angle, this.confidence);
  final int characters;
  final double? angle, confidence;
}

/// Advisory signals only. The app never uses them to infer recipe quantities.
class RecipeScanQuality {
  const RecipeScanQuality(this.characters, this.lines, this.dominantAngleBucket, this.orientationShare, this.meanConfidence);
  final int characters, lines;
  final int? dominantAngleBucket;
  final double orientationShare;
  final double? meanConfidence;

  static RecipeScanQuality measure(Iterable<ScanLineEvidence> input) {
    final weights = List<int>.filled(4, 0);
    var characters = 0, lines = 0, angularWeight = 0, confidenceWeight = 0;
    var confidenceSum = 0.0;
    for (final item in input) {
      if (item.characters < 4) continue;
      final weight = item.characters.clamp(4, 40).toInt();
      characters += item.characters;
      lines++;
      final angle = item.angle;
      if (angle != null && angle.isFinite) {
        final quarter = (angle / 90).round();
        if ((angle - quarter * 90).abs() <= 22) {
          weights[quarter % 4] += weight;
          angularWeight += weight;
        }
      }
      final confidence = item.confidence;
      if (confidence != null && confidence > 0 && confidence <= 1) {
        confidenceSum += confidence * weight;
        confidenceWeight += weight;
      }
    }
    var best = 0;
    for (var i = 1; i < weights.length; i++) {
      if (weights[i] > weights[best]) best = i;
    }
    return RecipeScanQuality(characters, lines, angularWeight == 0 ? null : best,
        angularWeight == 0 ? 0 : weights[best] / angularWeight,
        confidenceWeight == 0 ? null : confidenceSum / confidenceWeight);
  }

  int get suggestedQuarterTurns {
    final bucket = dominantAngleBucket;
    if (lines < 3 || characters < 40 || bucket == null || orientationShare < 0.72) return 0;
    return (4 - bucket) % 4;
  }

  bool get needsCare => characters < 30 || lines < 3 ||
      (meanConfidence ?? 0) < 0.72 || (dominantAngleBucket ?? 0) != 0;

  bool prefers(RecipeScanQuality alternative) =>
      suggestedQuarterTurns != 0 && alternative.dominantAngleBucket == 0 &&
      alternative.orientationShare >= 0.72 && alternative.characters >= characters * 0.7 &&
      (alternative.meanConfidence ?? 0.75) + 0.12 >= (meanConfidence ?? 0.75);
}
