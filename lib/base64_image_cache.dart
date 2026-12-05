import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Decodes base64 image attachments once and reuses the bytes.
///
/// Returning the same [Uint8List] for the same text also lets Flutter's
/// image cache recognise the image: `MemoryImage` compares bytes by identity,
/// so a fresh decode in every `build()` used to re-decode the picture too.
class Base64ImageCache {
  Base64ImageCache({this.maxBytes = 48 * 1024 * 1024});

  static final shared = Base64ImageCache();

  /// Budget for cached text plus decoded bytes, least recently used first out.
  final int maxBytes;
  final _entries = <String, Uint8List?>{}; // insertion-ordered
  int _size = 0;

  @visibleForTesting
  int decodeCount = 0;

  @visibleForTesting
  int get cachedBytes => _size;

  /// The decoded bytes, or null when [base64] is empty or not valid base64.
  Uint8List? bytes(String base64) {
    if (base64.isEmpty) return null;
    if (_entries.containsKey(base64)) {
      final hit = _entries.remove(base64);
      _entries[base64] = hit;
      return hit;
    }
    decodeCount++;
    Uint8List? decoded;
    try {
      decoded = base64Decode(base64);
    } on FormatException {
      decoded = null;
    }
    final cost = _cost(base64, decoded);
    if (cost > maxBytes) return decoded;
    _entries[base64] = decoded;
    _size += cost;
    while (_size > maxBytes) {
      final oldest = _entries.keys.first;
      _size -= _cost(oldest, _entries.remove(oldest));
    }
    return decoded;
  }

  void clear() {
    _entries.clear();
    _size = 0;
  }

  static int _cost(String key, Uint8List? value) => key.length + (value?.length ?? 0);
}
