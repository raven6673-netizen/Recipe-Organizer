import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'pantry_sweep_readings.dart';

/// Interface keeps the route testable without a physical camera.
abstract interface class PantrySweepCamera {
  Future<void> start(ValueChanged<String> onText, VoidCallback onCameraError);
  Widget buildPreview();
  Future<void> close();
}

class AndroidPantrySweepCamera implements PantrySweepCamera {
  CameraController? _controller;
  TextRecognizer? _recognizer;
  Future<void>? _startTask, _readTask, _closeTask;
  bool _closed = false;
  final _clock = Stopwatch();
  int _lastRead = -500;
  int _errors = 0;

  static const _orientation = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  @override
  Future<void> start(ValueChanged<String> onText, VoidCallback onCameraError) =>
      _startTask ??= _start(onText, onCameraError);

  Future<void> _start(ValueChanged<String> onText, VoidCallback onCameraError) async {
    final cameras = await availableCameras();
    if (_closed) return;
    final back = cameras.where((camera) => camera.lensDirection == CameraLensDirection.back);
    if (back.isEmpty) throw StateError('No back camera');
    // Camera2 supplies tightly packed NV21 with the pinned camera_android.
    final controller = CameraController(
      back.first,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.nv21,
    );
    _controller = controller;
    await controller.initialize();
    if (_closed) return;
    _recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    _clock.start();
    await controller.startImageStream((frame) {
      final now = _clock.elapsedMilliseconds;
      if (_closed || _readTask != null || now - _lastRead < 500) return;
      _lastRead = now;
      _readTask = _read(controller, frame, onText, onCameraError)
          .whenComplete(() => _readTask = null);
    });
  }

  Future<void> _read(CameraController controller, CameraImage frame,
      ValueChanged<String> onText, VoidCallback onCameraError) async {
    try {
      final offset = _orientation[controller.value.deviceOrientation];
      if (offset == null || frame.format.group != ImageFormatGroup.nv21 ||
          frame.planes.length != 1) {
        throw StateError('Unsupported camera frame');
      }
      final plane = frame.planes.single;
      final inputRotation = InputImageRotationValue.fromRawValue(
        (controller.description.sensorOrientation - offset + 360) % 360,
      );
      if (inputRotation == null ||
          plane.bytes.length != frame.width * frame.height * 3 ~/ 2) {
        throw StateError('Unexpected NV21 buffer');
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
      if (!_closed) onText(result.text);
    } catch (_) {
      if (!_closed && ++_errors == 3) onCameraError();
    }
  }

  @override
  Widget buildPreview() => CameraPreview(_controller!);

  @override
  Future<void> close() => _closeTask ??= _close();

  Future<void> _close() async {
    _closed = true;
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

class PantrySweepPage extends StatefulWidget {
  const PantrySweepPage({super.key, this.createCamera = AndroidPantrySweepCamera.new});
  final PantrySweepCamera Function() createCamera;

  @override
  State<PantrySweepPage> createState() => _PantrySweepPageState();
}

class _PantrySweepPageState extends State<PantrySweepPage> with WidgetsBindingObserver {
  PantrySweepCamera? _camera;
  PantrySweepReadings _readings = PantrySweepReadings();
  Timer? _limit;
  bool _starting = false, _active = false, _finishing = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A permission prompt may briefly go inactive during startup. A started
    // camera releases its resources on interruption, keeping the read text.
    if (_active && state != AppLifecycleState.resumed) {
      unawaited(_stop(interrupted: true));
    }
  }

  Future<void> _start() async {
    if (_starting || _active || _finishing) return;
    final camera = widget.createCamera();
    setState(() {
      _readings = PantrySweepReadings();
      _message = null;
      _starting = true;
      _camera = camera;
    });
    try {
      await camera.start((text) {
        if (!mounted || !_active || _finishing) return;
        if (_readings.add(text)) setState(() {});
        if (_readings.full) unawaited(_stop());
      }, () {
        if (mounted && _active) unawaited(_stop(cameraFailed: true));
      });
      if (!mounted || _camera != camera) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden ||
          lifecycle == AppLifecycleState.detached) {
        await _stop(interrupted: true);
        return;
      }
      setState(() {
        _starting = false;
        _active = true;
      });
      _limit = Timer(const Duration(seconds: 45), () => unawaited(_stop()));
    } catch (_) {
      if (mounted && _camera == camera) {
        await _stop(cameraFailed: true);
      }
    }
  }

  Future<void> _stop({bool interrupted = false, bool cameraFailed = false}) async {
    if (_finishing) return;
    _limit?.cancel();
    final camera = _camera;
    setState(() {
      _starting = false;
      _active = false;
      _finishing = true;
      _camera = null;
    });
    await _release(camera);
    if (!mounted) return;
    final result = _readings.snapshot();
    if (result.isNotEmpty) {
      Navigator.pop(context, result);
    } else {
      setState(() {
        _finishing = false;
        _message = cameraFailed
            ? 'Continuous camera unavailable. Check camera permission or go back to manual photos.'
            : interrupted
                ? 'Scan was interrupted. Start again or use manual photos.'
                : 'No readable ingredient text yet. Move closer and try again.';
      });
    }
  }

  static Future<void> _release(PantrySweepCamera? camera) async {
    try {
      await camera?.close();
    } catch (_) {
      // Closing is best effort; never lose text that was already read.
    }
  }

  @override
  void dispose() {
    _limit?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_release(_camera));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Continuous can scan')),
    body: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_active
                ? 'Keep the phone steady and rotate the can slowly in one direction. '
                  'Stop after the full ingredient list and warnings pass through.'
                : 'Aim at the Ingredients heading. Tap Start and wait for the live camera before rotating.'),
          ),
          Expanded(
            child: Center(
              child: _active && _camera != null
                  ? _camera!.buildPreview()
                  : Icon(_finishing ? Icons.fact_check_outlined : Icons.center_focus_strong, size: 72),
            ),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Semantics(liveRegion: true, child: Text(_message!)),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_active) Text('Text sections read: ${_readings.length}'),
                FilledButton(
                  onPressed: _starting || _finishing ? null
                      : _active ? () => unawaited(_stop()) : _start,
                  child: Text(_starting ? 'Opening camera…'
                      : _finishing ? 'Preparing review…'
                      : _active ? 'Stop and review' : 'Start continuous scan'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
