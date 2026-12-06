import 'dart:async';

import 'package:flutter/material.dart';

import 'live_text_camera.dart';
import 'live_text_engine.dart';
import 'pantry_label_report.dart';

/// The can sweep reads from the shared live text camera.
typedef PantrySweepCamera = LiveTextCamera;
typedef AndroidPantrySweepCamera = AndroidLiveTextCamera;

class PantrySweepPage extends StatefulWidget {
  const PantrySweepPage({super.key, this.createCamera = AndroidPantrySweepCamera.new});
  final PantrySweepCamera Function() createCamera;

  @override
  State<PantrySweepPage> createState() => _PantrySweepPageState();
}

class _PantrySweepPageState extends State<PantrySweepPage> with WidgetsBindingObserver {
  PantrySweepCamera? _camera;
  // The flat middle strip of each frame, stitched as the can turns. The
  // page reader is a fallback for a flat label held still.
  static int _words(String text) => text.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).length;
  LiveWrapReader _wrap = LiveWrapReader();
  LivePageReader _page = LivePageReader();
  LiveColumnWatch _watch = LiveColumnWatch();
  ({String text, int lines, int confirmed, bool complete})? _column;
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
      _wrap = LiveWrapReader();
      _page = LivePageReader();
      _watch = LiveColumnWatch();
      _column = null;
      _message = null;
      _starting = true;
      _camera = camera;
    });
    try {
      await camera.start((frame) {
        if (!mounted || !_active || _finishing) return;
        _wrap.add(frame);
        _page.add(frame);
        _column = _page.columnOf(LivePageReader.ingredientsHeading);
        // Stop by itself once every line of the list is confirmed and the
        // words have held steady.
        if (_watch.add(_column)) {
          unawaited(_stop());
          return;
        }
        setState(() {});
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
    // When the whole ingredient column fits in view, the lines under the
    // "Ingredients" heading read cleaner than strips stitched as the can
    // turned; stitching is for lists that wrap out of view.
    // A misread heading ("Ingredlents:") is written out properly, so the
    // review recognises where the list starts.
    final column = (_page.columnFrom(LivePageReader.ingredientsHeading)?.trim() ?? '')
        .replaceFirst(LivePageReader.ingredientsHeading, 'Ingredients');
    final wrapped = _wrap.text.trim();
    final flat = _page.text.trim();
    final useColumn = column.isNotEmpty && _words(column) * 2 >= _words(wrapped);
    // Caution, storage and claim text printed beside the list goes with
    // it, so the review files it under warnings.
    final statements = [
      for (final line in PantryLabelReport.statementLines(_page.lines, skip: column))
        if (!column.contains(line)) line,
    ];
    final best = useColumn ? [column, ...statements].join('\n') : wrapped;
    final result = [if (best.isNotEmpty) best else if (flat.isNotEmpty) flat];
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
                    ? 'Keep the phone steady and turn the can slowly in one direction. '
                        'Only the middle of the picture is read, so every word passes through it. '
                        'The scan stops by itself once the whole list and warnings are confirmed.'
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
                    if (_active)
                      Semantics(
                        liveRegion: true,
                        child: Text(switch (_column) {
                          null => 'Words read: ${_wrap.words}. Looking for the Ingredients heading…',
                          final column when column.complete =>
                            'All ${column.lines} lines confirmed. Holding steady to finish…',
                          final column => 'Lines confirmed: ${column.confirmed} of ${column.lines}',
                        }),
                      ),
                    if (_active) const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _starting || _finishing
                          ? null
                          : _active
                              ? () => unawaited(_stop())
                              : _start,
                      child: Text(_starting
                          ? 'Opening camera…'
                          : _finishing
                              ? 'Preparing review…'
                              : _active
                                  ? 'Stop and review'
                                  : 'Start continuous scan'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}
