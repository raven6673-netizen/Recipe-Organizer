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

  Future<void> _read(CameraController controller, CameraImage frame,
      ValueChanged<LiveFrame> onFrame, VoidCallback onCameraError) async {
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
      final sharpness = LiveSharpness.ofLuma(plane.bytes, frame.width, frame.height, plane.bytesPerRow,
          step: math.max(4, frame.width ~/ 320));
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
        final live = liveFrameOf(result, width, height, sharpness: sharpness);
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
      _recording ??= File('${Directory.systemTemp.path}/live-scan-${DateTime.now().millisecondsSinceEpoch}.jsonl')
          .openWrite();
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
LiveFrame liveFrameOf(RecognizedText result, double width, double height, {double sharpness = 1}) {
  LiveBox box(Rect rect) => LiveBox(rect.left / width, rect.top / height, rect.right / width, rect.bottom / height);
  return LiveFrame([
    for (final block in result.blocks)
      for (final line in block.lines)
        LiveLine(line.text, box(line.boundingBox), [
          for (final element in line.elements) LiveWord(element.text, box(element.boundingBox)),
        ], box(block.boundingBox)),
  ], sharpness: sharpness);
}

class LiveSharpness {
  const LiveSharpness._();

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
