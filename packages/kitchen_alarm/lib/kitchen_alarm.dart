import 'package:flutter/services.dart';

/// Vibrates the device as an alarm, so it is not silenced by the
/// touch-feedback setting the way HapticFeedback is. Android only.
class KitchenAlarm {
  const KitchenAlarm._();

  static const channel = MethodChannel('com.recipeorganizer/kitchen_alarm');

  /// Plays [pattern] (off/on durations in milliseconds, starting with off).
  /// Returns false if the device cannot vibrate. Throws a
  /// [MissingPluginException] on platforms without the plugin.
  static Future<bool> vibrate(List<int> pattern, {bool repeat = false}) async =>
      await channel.invokeMethod<bool>('vibrate', {'pattern': pattern, 'repeat': repeat}) ?? false;

  static Future<void> cancel() => channel.invokeMethod<void>('cancel');
}
