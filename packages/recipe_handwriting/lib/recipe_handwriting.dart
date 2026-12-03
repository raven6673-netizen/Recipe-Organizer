import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart';

class HandwritingLine {
  const HandwritingLine(this.text, this.confidence, this.bounds);
  final String text;
  final double confidence;
  final Rect bounds;
}

class RecipeHandwriting {
  static const _channel = MethodChannel('com.recipeorganizer/handwriting');

  static Future<List<HandwritingLine>> readPage(Uint8List uprightImage) async {
    final rows = await _channel.invokeListMethod<Object?>('readPage', uprightImage) ?? [];
    return [
      for (final row in rows)
        if (row is Map &&
            row['text'] is String && row['score'] is num &&
            row['left'] is num && row['top'] is num &&
            row['right'] is num && row['bottom'] is num)
          HandwritingLine(
            row['text'] as String,
            (row['score'] as num).toDouble(),
            Rect.fromLTRB(
              (row['left'] as num).toDouble(),
              (row['top'] as num).toDouble(),
              (row['right'] as num).toDouble(),
              (row['bottom'] as num).toDouble(),
            ),
          ),
    ];
  }
}
