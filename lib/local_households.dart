import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalHousehold {
  const LocalHousehold._(this.id, this.name);

  final int id;
  final String name;
}

/// On-device profiles, not memberships or cloud accounts.
class LocalHouseholds extends ChangeNotifier {
  static const storageKey = 'localHouseholds.v1';
  static const maxProfiles = 12;
  static const primary = LocalHousehold._(0, 'My kitchen');

  List<LocalHousehold> _profiles = const [primary];
  LocalHousehold _active = primary;
  bool _ready = false;
  bool _failed = false;
  bool _busy = false;
  bool _disposed = false;

  List<LocalHousehold> get profiles => _profiles;
  LocalHousehold get active => _active;
  bool get ready => _ready;
  bool get failed => _failed;
  bool get busy => _busy;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    if (_ready || _busy) return;
    _busy = true;
    _failed = false;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      if (raw != null) {
        final doc = jsonDecode(raw) as Map<String, dynamic>;
        final entries = doc['names'] as List<dynamic>;
        final active = doc['active'] as int;
        if (entries.isEmpty ||
            entries.length > maxProfiles ||
            entries.first != primary.name ||
            active < 0 ||
            active >= entries.length) {
          throw const FormatException('Invalid local households.');
        }
        final profiles = <LocalHousehold>[];
        final unique = <String>{};
        for (final entry in entries) {
          final name = entry as String;
          if (name != name.trim() ||
              !_validName(name) ||
              !unique.add(name.toLowerCase())) {
            throw const FormatException('Invalid local household name.');
          }
          profiles.add(LocalHousehold._(profiles.length, name));
        }
        _profiles = List.unmodifiable(profiles);
        _active = _profiles[active];
      }
      _ready = true;
    } catch (_) {
      _failed = true;
    } finally {
      _busy = false;
      _notify();
    }
  }

  String? nameError(String value) {
    final name = value.trim();
    if (!_validName(name)) return 'Enter a name (1–40 characters).';
    if (_profiles.any((p) => p.name.toLowerCase() == name.toLowerCase())) {
      return 'A household with that name already exists.';
    }
    return null;
  }

  static bool _validName(String name) =>
      name.isNotEmpty &&
      name.runes.length <= 40 &&
      !name.runes.any((rune) => rune < 32 || rune == 127);

  Future<void> add(String value) async {
    if (_profiles.length >= maxProfiles || nameError(value) != null) {
      throw const FormatException('Cannot add household.');
    }
    // IDs are stable on-device slots. This preview does not delete profiles.
    final next = LocalHousehold._(_profiles.length, value.trim());
    await _commit([..._profiles, next], next.id);
  }

  Future<void> select(int id) async {
    if (id < 0 || id >= _profiles.length) {
      throw ArgumentError.value(id, 'id', 'Unknown household');
    }
    if (id == _active.id) return;
    await _commit(_profiles, id);
  }

  Future<void> _commit(List<LocalHousehold> profiles, int active) async {
    if (!_ready || _busy) throw StateError('Households unavailable.');
    _busy = true;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(storageKey, jsonEncode({
        'active': active,
        'names': [for (final profile in profiles) profile.name],
      }));
      if (!saved) throw StateError('Could not save households.');
      _profiles = List.unmodifiable(profiles);
      _active = _profiles[active];
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}

/// Slot zero keeps the original database files and preference keys in place.
class HouseholdStorage {
  @visibleForTesting
  static Directory? testDirectory;

  static bool get usingTestDirectory => testDirectory != null;

  static Future<Directory> directory(int id) async {
    _validate(id);
    final support = testDirectory ?? await getApplicationSupportDirectory();
    final folder = id == 0
        ? support
        : Directory(
            '${support.path}${Platform.pathSeparator}household-$id',
          );
    return folder.create(recursive: true);
  }

  static String preferenceKey(String base, int id) {
    _validate(id);
    return id == 0 ? base : '$base.household.$id';
  }

  static void _validate(int id) {
    if (id < 0 || id >= LocalHouseholds.maxProfiles) {
      throw ArgumentError.value(id, 'id', 'Invalid household ID');
    }
  }
}
