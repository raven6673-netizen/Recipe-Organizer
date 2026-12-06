import 'dart:async';

import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter/material.dart';

import 'live_nutrition_reader.dart';
import 'live_text_camera.dart';
import 'live_text_engine.dart';

enum LiveScanMode {
  /// Printed text held flat: lines are voted on over many frames.
  page,

  /// A page kept as a photo (handwritten or printed recipe): a full photo is
  /// taken by itself once the camera is steady and sharp.
  steady,
}

/// What a live scan read. [lines] keep their place on the page so callers
/// can rebuild tables, such as nutrition rows.
class LiveScanResult {
  const LiveScanResult({
    required this.text,
    this.lines = const [],
    this.nutrition = '',
    this.ingredients,
    this.photoPath,
    this.usePhotoInstead = false,
  });
  final String text;

  /// The ingredient list read as the column under its heading, with the
  /// heading written out ("Ingredlents:" as "Ingredients:"), when found.
  final String? ingredients;

  /// A Nutrition Facts table voted on across frames, or empty.
  final String nutrition;
  final List<LiveResultLine> lines;
  final String? photoPath;

  /// The person chose an ordinary photo instead.
  final bool usePhotoInstead;
}

/// A camera page that keeps reading while it is open, like a phone's own
/// text extractor, and shows what it has settled on as it goes.
class LiveTextScanPage extends StatefulWidget {
  const LiveTextScanPage({
    super.key,
    required this.mode,
    required this.title,
    required this.hint,
    this.createCamera = androidCamera,
    this.offerPhoto = true,
  });

  static LiveTextCamera androidCamera(LiveScanMode mode) => AndroidLiveTextCamera(
        resolution: mode == LiveScanMode.steady ? ResolutionPreset.max : ResolutionPreset.veryHigh,
      );

  final LiveScanMode mode;
  final String title, hint;
  final LiveTextCamera Function(LiveScanMode mode) createCamera;

  /// Show a "Take a photo instead" choice.
  final bool offerPhoto;

  @override
  State<LiveTextScanPage> createState() => _LiveTextScanPageState();
}

class _LiveTextScanPageState extends State<LiveTextScanPage> with WidgetsBindingObserver {
  LiveTextCamera? _camera;
  final _page = LivePageReader();
  final _nutrition = LiveNutritionReader();
  final _steady = LiveSteadyWatch();
  bool _active = false, _finishing = false;
  String? _message;
  Timer? _limit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_active && state != AppLifecycleState.resumed) {
      unawaited(_release(interrupted: true));
    }
  }

  Future<void> _start() async {
    if (_active || _finishing) return;
    final camera = widget.createCamera(widget.mode);
    setState(() {
      _camera = camera;
      _message = null;
    });
    try {
      await camera.start(_onFrame, () {
        if (mounted && _active) unawaited(_release(failed: true));
      });
      if (!mounted || _camera != camera) return;
      setState(() => _active = true);
      _limit = Timer(const Duration(minutes: 2), () => unawaited(_release(interrupted: true)));
    } catch (_) {
      if (mounted && _camera == camera) await _release(failed: true);
    }
  }

  void _onFrame(LiveFrame frame) {
    if (!mounted || !_active || _finishing) return;
    _page.add(frame);
    if (widget.mode == LiveScanMode.page) _nutrition.add(frame);
    if (widget.mode == LiveScanMode.steady && _steady.add(frame)) {
      unawaited(_finish());
      return;
    }
    setState(() {});
  }

  Future<void> _finish() async {
    if (_finishing || !_active) return;
    final camera = _camera;
    setState(() => _finishing = true);
    String? photo;
    try {
      if (widget.mode == LiveScanMode.steady) photo = await camera?.takePhoto();
    } catch (_) {
      // Fall through: without a photo the steady scan reports a problem.
    }
    _limit?.cancel();
    _camera = null;
    _active = false;
    await _close(camera);
    if (!mounted) return;
    if (widget.mode == LiveScanMode.steady && photo == null) {
      setState(() {
        _finishing = false;
        _active = false;
        _camera = null;
        _message = 'The photo could not be taken. Try again or take a photo instead.';
      });
      return;
    }
    final column = _page.columnFrom(LivePageReader.ingredientsHeading);
    Navigator.pop(
      context,
      LiveScanResult(
        text: _page.text,
        lines: _page.lines,
        nutrition: _nutrition.text,
        ingredients: column?.replaceFirst(LivePageReader.ingredientsHeading, 'Ingredients'),
        photoPath: photo,
      ),
    );
  }

  Future<void> _release({bool interrupted = false, bool failed = false}) async {
    _limit?.cancel();
    final camera = _camera;
    setState(() {
      _active = false;
      _camera = null;
      _message = failed
          ? 'Live camera unavailable. Check camera permission or take a photo instead.'
          : 'Scan paused. Start again to keep reading.';
    });
    await _close(camera);
  }

  static Future<void> _close(LiveTextCamera? camera) async {
    try {
      await camera?.close();
    } catch (_) {
      // Closing is best effort.
    }
  }

  void _photoInstead() {
    _limit?.cancel();
    unawaited(_close(_camera));
    _camera = null;
    Navigator.pop(context, const LiveScanResult(text: '', usePhotoInstead: true));
  }

  @override
  void dispose() {
    _limit?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_close(_camera));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lines = _page.lines;
    final settled = lines.where((line) => line.settled).length;
    final steady = widget.mode == LiveScanMode.steady;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: Text(widget.hint)),
            Expanded(
              flex: 3,
              child: Center(
                child: _active && _camera != null
                    ? _camera!.buildPreview()
                    : Icon(_finishing ? Icons.fact_check_outlined : Icons.center_focus_strong, size: 72),
              ),
            ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Semantics(liveRegion: true, child: Text(_message!)),
              ),
            if (!steady && lines.isNotEmpty)
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: theme.colorScheme.outlineVariant),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ListView(
                      key: const ValueKey('live-text'),
                      padding: const EdgeInsets.all(10),
                      children: [
                        for (final line in lines)
                          Text(line.text, style: line.settled ? null
                              : TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_active)
                    Text(steady
                        ? (_finishing ? 'Taking the photo…' : 'Hold still over the page. The photo is taken when the picture is sharp.')
                        : 'Lines read: ${lines.length} · confirmed: $settled'),
                  const SizedBox(height: 8),
                  if (!_active && !_finishing)
                    FilledButton(onPressed: _start, child: const Text('Start again'))
                  else if (steady)
                    FilledButton(
                      onPressed: _active && !_finishing ? _finish : null,
                      child: const Text('Take photo now'),
                    )
                  else
                    FilledButton(
                      key: const ValueKey('use-live-text'),
                      onPressed: _active && !_finishing && lines.isNotEmpty ? _finish : null,
                      child: const Text('Use this text'),
                    ),
                  if (widget.offerPhoto)
                    TextButton(
                      onPressed: _finishing ? null : _photoInstead,
                      child: const Text('Take a photo instead'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
