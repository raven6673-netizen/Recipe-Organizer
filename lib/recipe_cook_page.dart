import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cooking_timer.dart';
import 'recipe_cook_estimate.dart';
import 'timer_alert.dart';

/// A read-only cooking session. Only the step position can be saved.
class RecipeCookPage extends StatefulWidget {
  const RecipeCookPage({
    super.key, required this.title, required this.steps, required this.ingredients,
    this.elapsedMicros, this.initialStep = 0, this.saveStep, this.alert,
  });

  final String title;
  final List<String> steps, ingredients;
  final int Function()? elapsedMicros;
  final int initialStep;
  final bool Function(int?)? saveStep;
  /// Rings when the countdown reaches zero. Defaults to the device alarm.
  final TimerAlert? alert;

  @override
  State<RecipeCookPage> createState() => _RecipeCookPageState();
}

class _RecipeCookPageState extends State<RecipeCookPage> {
  late final _steps = widget.steps.where((step) => step.trim().isNotEmpty).toList(growable: false);
  late final _ingredients = widget.ingredients.where((line) => line.trim().isNotEmpty).toList(growable: false);
  late int _step = widget.initialStep >= 0 && widget.initialStep < _steps.length
      ? widget.initialStep : 0;
  bool _confirmingExit = false;
  final _stopwatch = Stopwatch()..start();
  late final _timer = CookingCountdown(
    widget.elapsedMicros ?? () => _stopwatch.elapsedMicroseconds,
  );
  late final _reading = ValueNotifier<CookingTimerReading>(_timer.reading);
  Timer? _ticker;
  late final TimerAlert _alert = widget.alert ?? DeviceTimerAlert();

  @override
  void dispose() {
    _ticker?.cancel();
    _alert.stop();
    _reading.dispose();
    _stopwatch.stop();
    super.dispose();
  }

  static bool _inProgress(CookingTimerReading reading) =>
      reading.phase == CookingTimerPhase.running ||
      reading.phase == CookingTimerPhase.paused;

  void _publishTimer() {
    final reading = _timer.reading;
    final wasFinished = _reading.value.phase == CookingTimerPhase.finished;
    final finished = reading.phase == CookingTimerPhase.finished;
    if (finished && !wasFinished) _alert.start();
    if (!finished) _alert.stop();
    _reading.value = reading;
    if (reading.phase == CookingTimerPhase.running) {
      _ticker ??= Timer.periodic(const Duration(milliseconds: 200), (_) => _publishTimer());
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  Future<void> _setTimer() async {
    final suggestion = _steps.isEmpty ? null : RecipeCookEstimate.singleTimerFor(_steps[_step]);
    final time = await showDialog<Duration>(
      context: context,
      builder: (_) => _TimerDialog(suggestion: suggestion),
    );
    if (!mounted || time == null) return;
    _timer.start(time);
    _publishTimer();
  }

  void _saveStep(int? step) {
    try {
      if (widget.saveStep?.call(step) != false) return;
    } catch (_) {
      // Cooking can continue even if local storage is temporarily unavailable.
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Couldn’t save your cooking progress on this device.'),
    ));
  }

  void _moveTo(int step) {
    setState(() => _step = step);
    _saveStep(step);
  }

  Future<void> _leaveCooking({bool finished = false}) async {
    if (_confirmingExit) return;
    if (!_inProgress(_timer.reading)) {
      if (finished) _saveStep(null);
      Navigator.pop(context, finished);
      return;
    }
    _confirmingExit = true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave cooking mode?'),
        content: const Text('Leaving this session will stop the timer.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep cooking'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave and stop timer'),
          ),
        ],
      ),
    );
    _confirmingExit = false;
    if (!mounted || leave != true) return;
    if (finished) _saveStep(null);
    _timer.clear();
    _publishTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop(finished);
    });
  }

  Widget _timerStrip() => ValueListenableBuilder<CookingTimerReading>(
    valueListenable: _reading,
    builder: (context, reading, _) {
      final phase = reading.phase;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (phase == CookingTimerPhase.idle)
                OutlinedButton.icon(
                  onPressed: _setTimer,
                  icon: const Icon(Icons.timer_outlined),
                  label: const Text('Set timer'),
                )
              else ...[
                Semantics(
                  liveRegion: phase == CookingTimerPhase.finished,
                  child: Text(
                    phase == CookingTimerPhase.finished
                        ? 'Time’s up'
                        : 'Timer ${CookingCountdown.display(reading.seconds)}'
                            '${phase == CookingTimerPhase.paused ? ' (paused)' : ''}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_inProgress(reading))
                  TextButton(
                    onPressed: () {
                      if (phase == CookingTimerPhase.paused) {
                        _timer.resume();
                      } else {
                        _timer.pause();
                      }
                      _publishTimer();
                    },
                    child: Text(phase == CookingTimerPhase.paused ? 'Resume timer' : 'Pause timer'),
                  ),
                TextButton(
                  onPressed: () {
                    _timer.clear();
                    _publishTimer();
                  },
                  child: Text(phase == CookingTimerPhase.finished ? 'Clear timer' : 'Cancel timer'),
                ),
              ],
            ],
          ),
          const Text('Rings and vibrates when time is up while this screen is open. No background alarm.'),
        ],
      );
    },
  );

  Future<void> _showIngredients() async {
    await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => FractionallySizedBox(
      heightFactor: .75,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
            child: Row(
              children: [
                Expanded(child: Text('Ingredients',
                    style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                  tooltip: 'Close ingredients',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          ValueListenableBuilder<CookingTimerReading>(
            valueListenable: _reading,
            builder: (context, reading, _) {
              if (reading.phase == CookingTimerPhase.idle) {
                return const SizedBox.shrink();
              }
              return Semantics(
                liveRegion: reading.phase == CookingTimerPhase.finished,
                child: Text(reading.phase == CookingTimerPhase.finished
                    ? 'Time’s up'
                    : 'Timer ${CookingCountdown.display(reading.seconds)}'
                        '${reading.phase == CookingTimerPhase.paused ? ' (paused)' : ''}'),
              );
            },
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              children: [
                if (_ingredients.isEmpty) const Text('No ingredients were added.'),
                for (final line in _ingredients)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: SelectableText('• $line'),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSteps = _steps.isNotEmpty;
    final last = _step + 1 == _steps.length;
    return ValueListenableBuilder<CookingTimerReading>(
      valueListenable: _reading,
      builder: (context, reading, child) => PopScope<bool>(
        canPop: !_inProgress(reading),
        onPopInvokedWithResult: (popped, _) {
          if (!popped && _inProgress(reading)) _leaveCooking();
        },
        child: child!,
      ),
      child: Scaffold(
      appBar: AppBar(title: const Text('Cooking mode')),
      body: SafeArea(
        child: SingleChildScrollView(
          key: ValueKey(_step),
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.title, style: theme.textTheme.headlineMedium),
                  const SizedBox(height: 16),
                  if (!hasSteps)
                    const Text('This recipe has no instructions.')
                  else ...[
                    Semantics(
                      liveRegion: true,
                      child: Text('Step ${_step + 1} of ${_steps.length}',
                          style: theme.textTheme.titleMedium),
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: (_step + 1) / _steps.length),
                    const SizedBox(height: 24),
                    SelectableText(_steps[_step], style: theme.textTheme.headlineSmall),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _timerStrip(),
            Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _showIngredients,
              icon: const Icon(Icons.format_list_bulleted),
              label: const Text('Ingredients'),
            ),
            if (hasSteps) ...[
              TextButton(
                onPressed: _step == 0 ? null : () => _moveTo(_step - 1),
                child: const Text('Previous step'),
              ),
              FilledButton(
                onPressed: last ? () => _leaveCooking(finished: true)
                    : () => _moveTo(_step + 1),
                child: Text(last ? 'Finish cooking' : 'Next step'),
              ),
            ],
          ],
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _TimerDialog extends StatefulWidget {
  const _TimerDialog({required this.suggestion});
  final Duration? suggestion;

  @override
  State<_TimerDialog> createState() => _TimerDialogState();
}

class _TimerDialogState extends State<_TimerDialog> {
  late final _minutes = TextEditingController(
    text: widget.suggestion?.inMinutes.toString() ?? '',
  );
  late final _seconds = TextEditingController(
    text: widget.suggestion == null ? '' : (widget.suggestion!.inSeconds % 60).toString(),
  );

  @override
  void dispose() {
    _minutes.dispose();
    _seconds.dispose();
    super.dispose();
  }

  Duration? get _time {
    final minutes = int.tryParse(_minutes.text.isEmpty ? '0' : _minutes.text);
    final seconds = int.tryParse(_seconds.text.isEmpty ? '0' : _seconds.text);
    if (minutes == null || seconds == null || minutes < 0 || seconds < 0 ||
        minutes > 1440 || seconds > 59) {
      return null;
    }
    final time = Duration(minutes: minutes, seconds: seconds);
    return time <= Duration.zero || time > CookingCountdown.limit ? null : time;
  }

  Widget _input(String label, TextEditingController controller, int characters) => TextField(
    controller: controller,
    decoration: InputDecoration(labelText: label),
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(characters)],
    onChanged: (_) => setState(() {}),
  );

  @override
  Widget build(BuildContext context) {
    final duration = _time;
    return AlertDialog(
      title: const Text('Set cooking timer'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.suggestion != null)
              const Text('Suggested from this step. Adjust it before starting if needed.')
            else
              const Text('Enter the time you want.'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _input('Minutes', _minutes, 4)),
                const SizedBox(width: 12),
                Expanded(child: _input('Seconds (0–59)', _seconds, 2)),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: duration == null ? null : () => Navigator.pop(context, duration),
          child: const Text('Start timer'),
        ),
      ],
    );
  }
}
