import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/base64_image_cache.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:sqlite3/sqlite3.dart';

// 1x1 transparent PNG.
const pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  test('decodes once and returns the same bytes', () {
    final cache = Base64ImageCache();
    final first = cache.bytes(pixel);
    expect(first, base64Decode(pixel));
    expect(identical(cache.bytes(pixel), first), isTrue);
    expect(cache.decodeCount, 1);
  });

  test('empty and invalid text return null; invalid text is not retried', () {
    final cache = Base64ImageCache();
    expect(cache.bytes(''), isNull);
    expect(cache.bytes('not base64!'), isNull);
    expect(cache.bytes('not base64!'), isNull);
    expect(cache.decodeCount, 1);
  });

  test('evicts least recently used entries to stay within the budget', () {
    final a = base64Encode(List.filled(30, 1));
    final b = base64Encode(List.filled(30, 2));
    final c = base64Encode(List.filled(30, 3));
    // Each entry costs 40 chars + 30 bytes = 70; the budget fits two.
    final cache = Base64ImageCache(maxBytes: 150);
    cache.bytes(a);
    cache.bytes(b);
    cache.bytes(a); // a is now most recent
    cache.bytes(c); // evicts b
    expect(cache.cachedBytes, lessThanOrEqualTo(150));
    expect(cache.decodeCount, 3);
    cache.bytes(a);
    expect(cache.decodeCount, 3, reason: 'a stayed cached');
    cache.bytes(b);
    expect(cache.decodeCount, 4, reason: 'b was evicted');
  });

  test('an attachment larger than the budget is decoded but not kept', () {
    final big = base64Encode(List.filled(300, 7));
    final cache = Base64ImageCache(maxBytes: 100);
    expect(cache.bytes(big), hasLength(300));
    expect(cache.cachedBytes, 0);
    cache.bytes(big);
    expect(cache.decodeCount, 2);
  });

  testWidgets('recipe card rebuilds reuse one decoded cover photo', (tester) async {
    final db = RecipeDatabase(sqlite3.openInMemory());
    RecipeStore.testDatabase = db;
    addTearDown(() { RecipeStore.testDatabase = null; db.close(); });
    Base64ImageCache.shared.clear();
    final before = Base64ImageCache.shared.decodeCount;
    await RecipeStore().save(const [
      Recipe(id: 'photo', title: 'Toast', ingredients: ['Bread'], steps: ['Toast.'], photoBase64: pixel),
    ]);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Cookbook()),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toast'));
    await tester.pumpAndSettle();
    final images = find.byType(Image);
    expect(images, findsOneWidget);
    final firstBytes = (tester.widget<Image>(images).image as MemoryImage).bytes;
    // Force rebuilds of the card.
    for (var i = 0; i < 3; i++) {
      tester.element(find.byType(RecipeCardPage)).markNeedsBuild();
      await tester.pump();
    }
    expect(identical((tester.widget<Image>(find.byType(Image)).image as MemoryImage).bytes, firstBytes), isTrue);
    expect(Base64ImageCache.shared.decodeCount - before, 1);
  });
}
