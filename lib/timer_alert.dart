import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';

/// What the cooking screen does when a countdown reaches zero.
abstract class TimerAlert {
  /// Starts ringing and vibrating. Calling it again while ringing is ignored.
  void start();

  /// Stops any sound and vibration. Safe to call when nothing is ringing.
  void stop();
}

/// Rings the device alarm sound and vibrates until stopped or [limit] passes.
///
/// Only works while the cooking screen is open; it is not a background alarm.
class DeviceTimerAlert implements TimerAlert {
  DeviceTimerAlert({
    this.limit = const Duration(minutes: 1),
    this.vibrateEvery = const Duration(milliseconds: 1500),
  });

  final Duration limit, vibrateEvery;
  final _ringtone = FlutterRingtonePlayer();
  Timer? _vibration, _timeout;

  bool get ringing => _timeout != null;

  @override
  void start() {
    if (ringing) return;
    _timeout = Timer(limit, stop);
    unawaited(_playSound());
    _vibrate();
    _vibration = Timer.periodic(vibrateEvery, (_) => _vibrate());
  }

  @override
  void stop() {
    if (!ringing) return;
    _timeout?.cancel();
    _vibration?.cancel();
    _timeout = _vibration = null;
    if (Platform.isAndroid || Platform.isIOS) {
      unawaited(_ignoreErrors(_ringtone.stop()));
    }
  }

  Future<void> _playSound() async {
    if (Platform.isAndroid || Platform.isIOS) {
      // The user's alarm tone on the alarm volume stream. The plugin does not
      // await its channel call, so it is only used where it is registered.
      await _ignoreErrors(_ringtone.playAlarm(looping: true, asAlarm: true));
    } else {
      // Desktop has no ringtone plugin. (Android ignores this sound type.)
      await _ignoreErrors(SystemSound.play(SystemSoundType.alert));
    }
  }

  void _vibrate() => unawaited(_ignoreErrors(HapticFeedback.vibrate()));

  static Future<void> _ignoreErrors(Future<void> action) async {
    try {
      await action;
    } catch (_) {
      // An alert must never interrupt cooking.
    }
  }
}
