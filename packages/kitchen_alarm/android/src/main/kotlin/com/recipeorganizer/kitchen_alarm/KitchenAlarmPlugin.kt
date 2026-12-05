package com.recipeorganizer.kitchen_alarm

import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Alarm-usage vibration: not muted by the touch-feedback setting. */
class KitchenAlarmPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private var vibrator: Vibrator? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        vibrator = findVibrator(binding.applicationContext)
        channel = MethodChannel(binding.binaryMessenger, "com.recipeorganizer/kitchen_alarm")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        vibrator?.cancel()
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "vibrate" -> {
                val pattern = call.argument<List<Number>>("pattern")
                    ?.map { it.toLong().coerceIn(0L, 60_000L) }?.toLongArray()
                val repeat = if (call.argument<Boolean>("repeat") == true) 0 else -1
                result.success(vibrate(pattern ?: LongArray(0), repeat))
            }
            "cancel" -> {
                vibrator?.cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION") // pre-33 overloads still needed down to minSdk 24
    private fun vibrate(pattern: LongArray, repeat: Int): Boolean {
        val device = vibrator ?: return false
        if (!device.hasVibrator() || pattern.size < 2) return false
        device.cancel()
        when {
            Build.VERSION.SDK_INT >= 33 -> device.vibrate(
                VibrationEffect.createWaveform(pattern, repeat),
                VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM),
            )
            Build.VERSION.SDK_INT >= 26 -> device.vibrate(
                VibrationEffect.createWaveform(pattern, repeat),
                alarmAudioAttributes(),
            )
            else -> device.vibrate(pattern, repeat, alarmAudioAttributes())
        }
        return true
    }

    private fun alarmAudioAttributes(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ALARM)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    private fun findVibrator(context: Context): Vibrator? =
        if (Build.VERSION.SDK_INT >= 31) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
}
