import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_handwriting/recipe_handwriting.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('handwriting channel preserves raw text for human review', () async {
    const channel = MethodChannel('com.recipeorganizer/handwriting');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'readPage');
      expect(call.arguments, [1, 2, 3]);
      return [
        {'text': '2/4 cups test flour', 'score': 0.97, 'left': 3,
         'top': 4, 'right': 200, 'bottom': 22},
        {'text': 'malformed response'},
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final lines = await RecipeHandwriting.readPage(Uint8List.fromList([1, 2, 3]));
    expect(lines.single.text, '2/4 cups test flour');
    expect(lines.single.bounds.left, 3);
    expect(lines.single.confidence, closeTo(0.97, 0.001));
  });
}
