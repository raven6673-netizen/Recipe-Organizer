import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'live_text_engine.dart';

/// A camera that keeps reading text while it is open, the way a phone's own
/// text extractor does, and hands every read over as a [LiveFrame].
///
/// An interface so scan pages can be tested without a physical camera.
abstract interface class LiveTextCamera {
  Future<void> start(ValueChanged<LiveFrame> onFrame, VoidCallback onCameraError);
  Widget buildPreview();

  /// A full-resolution photo of what the camera sees now, saved to a
  /// temporary file. Reading stops once the photo is taken.
  Future<String?> takePhoto();
  Future<void> close();
}

/// Android camera stream read by ML Kit on the device, as often as the
/// recognizer keeps up (one read in flight at a time).
///
/// The stream-to-ML-Kit conversion follows the example app of
/// flutter-ml/google_ml_kit_flutter (MIT).
class AndroidLiveTextCamera implements LiveTextCamera {
  AndroidLiveTextCamera({
    this.interval = const Duration(milliseconds: 150),
    this.resolution = ResolutionPreset.high,
  });

  /// Shortest gap between reads.
  final Duration interval;

  /// Higher for photos that are kept (recipe pages), lower for fast reads.
  final ResolutionPreset resolution;
  CameraController? _controller;
  TextRecognizer? _recognizer;
  Future<void>? _startTask, _readTask, _closeTask;
  bool _closed = false, _reading = true;
  final _clock = Stopwatch();
  int _lastRead = -1 << 20;
  int _errors = 0;
  final _light = LiveLight();

  static const _orientation = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  @override
  Future<void> start(ValueChanged<LiveFrame> onFrame, VoidCallback onCameraError) =>
      _startTask ??= _start(onFrame, onCameraError);

  Future<void> _start(ValueChanged<LiveFrame> onFrame, VoidCallback onCameraError) async {
    final cameras = await availableCameras();
    if (_closed) return;
    final back = cameras.where((camera) => camera.lensDirection == CameraLensDirection.back);
    if (back.isEmpty) throw StateError('No back camera');
    // Camera2 supplies tightly packed NV21 with the pinned camera_android.
    final controller = CameraController(
      back.first,
      resolution,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.nv21,
    );
    _controller = controller;
    await controller.initialize();
    if (_closed) return;
    try {
      await controller.setFocusMode(FocusMode.auto);
    } catch (_) {
      // Fixed-focus cameras keep their default.
    }
    _recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    _clock.start();
    await controller.startImageStream((frame) {
      final now = _clock.elapsedMilliseconds;
      if (_closed || !_reading || _readTask != null || now - _lastRead < interval.inMilliseconds) return;
      _lastRead = now;
      _readTask = _read(controller, frame, onFrame, onCameraError).whenComplete(() => _readTask = null);
    });
  }

  Future<void> _read(CameraController controller, CameraImage frame, ValueChanged<LiveFrame> onFrame,
      VoidCallback onCameraError) async {
    try {
      final offset = _orientation[controller.value.deviceOrientation];
      if (offset == null || frame.format.group != ImageFormatGroup.nv21 || frame.planes.length != 1) {
        throw StateError('Unsupported camera frame');
      }
      final plane = frame.planes.single;
      final degrees = (controller.description.sensorOrientation - offset + 360) % 360;
      final inputRotation = InputImageRotationValue.fromRawValue(degrees);
      if (inputRotation == null || plane.bytes.length != frame.width * frame.height * 3 ~/ 2) {
        throw StateError('Unexpected NV21 buffer');
      }
      final step = math.max(4, frame.width ~/ 320);
      final sharpness = LiveSharpness.ofLuma(plane.bytes, frame.width, frame.height, plane.bytesPerRow, step: step);
      final brightness =
          LiveSharpness.brightness(plane.bytes, frame.width, frame.height, plane.bytesPerRow, step: step);
      // Low light blurs and blots small print: turn the light on by itself.
      if (_light.add(brightness)) {
        try {
          await controller.setFlashMode(FlashMode.torch);
        } catch (_) {
          // Phones without a light keep reading as they are.
        }
      }
      final result = await _recognizer!.processImage(InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(frame.width.toDouble(), frame.height.toDouble()),
          rotation: inputRotation,
          format: InputImageFormat.nv21,
          bytesPerRow: plane.bytesPerRow,
        ),
      ));
      _errors = 0;
      // ML Kit reports boxes on the upright picture.
      final sideways = degrees == 90 || degrees == 270;
      final width = (sideways ? frame.height : frame.width).toDouble();
      final height = (sideways ? frame.width : frame.height).toDouble();
      if (!_closed && _reading) {
        final live = liveFrameOf(result, width, height, sharpness: sharpness, brightness: brightness);
        _record(live);
        onFrame(live);
      }
    } catch (_) {
      if (!_closed && ++_errors == 3) onCameraError();
    }
  }

  IOSink? _recording;

  /// Debug builds keep every read in the app's cache folder, so a real
  /// scan can be pulled off the phone and replayed in tests.
  void _record(LiveFrame frame) {
    if (!kDebugMode) return;
    try {
      _recording ??=
          File('${Directory.systemTemp.path}/live-scan-${DateTime.now().millisecondsSinceEpoch}.jsonl').openWrite();
      _recording!.writeln(jsonEncode(frame.toJson()));
    } catch (_) {
      // Recording is a debugging aid only.
    }
  }

  @override
  Widget buildPreview() => CameraPreview(_controller!);

  @override
  Future<String?> takePhoto() async {
    final controller = _controller;
    if (_closed || controller == null || !controller.value.isInitialized) return null;
    _reading = false;
    if (controller.value.isStreamingImages) await controller.stopImageStream();
    await _readTask;
    final photo = await controller.takePicture();
    return photo.path;
  }

  @override
  Future<void> close() => _closeTask ??= _close();

  Future<void> _close() async {
    _closed = true;
    try {
      await _recording?.close();
    } catch (_) {
      // Recording is a debugging aid only.
    }
    try {
      await _startTask;
    } catch (_) {
      // Also release a controller that only partially initialized.
    }
    final controller = _controller;
    try {
      if (controller?.value.isStreamingImages == true) {
        await controller!.stopImageStream();
      }
    } catch (_) {
      // Disposal below still releases the native camera.
    } finally {
      try {
        await controller?.dispose();
      } finally {
        await _readTask;
        await _recognizer?.close();
      }
    }
  }
}

/// Turns an ML Kit result into a [LiveFrame] with boxes as fractions of the
/// picture, so frames of any size can be compared.
LiveFrame liveFrameOf(RecognizedText result, double width, double height, {double sharpness = 1, double? brightness}) {
  LiveBox box(Rect rect) => LiveBox(rect.left / width, rect.top / height, rect.right / width, rect.bottom / height);
  return LiveFrame([
    for (final block in result.blocks)
      for (final line in block.lines)
        LiveLine(
            line.text,
            box(line.boundingBox),
            [
              for (final element in line.elements) LiveWord(element.text, box(element.boundingBox)),
            ],
            box(block.boundingBox)),
  ], sharpness: sharpness, brightness: brightness);
}

/// Decides when to turn the camera light on: after a few dark reads in a
/// row, so a passing shadow does not switch it. Once on, it stays on until
/// the camera closes; with the light on the picture is no longer dark, so
/// switching off by brightness would flicker.
class LiveLight {
  LiveLight({this.dark = 0.3, this.reads = 4});

  /// Brightness below which a read counts as dark.
  final double dark;

  /// Dark reads in a row before the light goes on.
  final int reads;
  int _dark = 0;
  bool on = false;

  /// Whether to turn the light on now.
  bool add(double brightness) {
    if (on) return false;
    _dark = brightness < dark ? _dark + 1 : 0;
    if (_dark < reads) return false;
    on = true;
    return true;
  }
}

class LiveSharpness {
  const LiveSharpness._();

  /// Mean brightness of the middle half of a frame, 0 (black) to 1.
  static double brightness(Uint8List luma, int width, int height, int stride, {int step = 4}) {
    var count = 0, sum = 0;
    for (var y = height ~/ 4; y < height - height ~/ 4; y += step) {
      final row = y * stride;
      for (var x = width ~/ 4; x < width - width ~/ 4; x += step) {
        if (row + x >= luma.length) continue;
        sum += luma[row + x];
        count++;
      }
    }
    return count == 0 ? 0 : sum / count / 255;
  }

  /// How sharp the middle of a camera frame is, from 0 (blurred) toward 1.
  ///
  /// The variance of the Laplacian over the brightness channel, sampled on a
  /// grid: shake and lost focus wash out edges and drop it sharply.
  static double ofLuma(Uint8List luma, int width, int height, int stride, {int step = 4}) {
    final left = width ~/ 4, right = width - width ~/ 4;
    final top = height ~/ 4, bottom = height - height ~/ 4;
    var count = 0;
    var sum = 0.0, squares = 0.0;
    for (var y = math.max(top, step); y < math.min(bottom, height - step); y += step) {
      final row = y * stride;
      for (var x = math.max(left, step); x < math.min(right, width - step); x += step) {
        final at = row + x;
        if (at + stride >= luma.length) continue;
        final value = luma[at - 1] + luma[at + 1] + luma[at - stride] + luma[at + stride] - 4 * luma[at];
        sum += value;
        squares += value * value;
        count++;
      }
    }
    if (count == 0) return 0;
    final mean = sum / count;
    final variance = squares / count - mean * mean;
    return variance / (variance + 200);
  }
}
