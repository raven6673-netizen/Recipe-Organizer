import 'package:flutter/material.dart';

import 'pantry_database.dart';

typedef PantryDateCandidate = ({String dateKey, String kind, String printed});

/// Conservative OCR parsing: no yearless dates, lot-code decoding, or guessing
/// when a numeric stamp fits both month/day and day/month order.
class PantryDateScan {
  static final _dateLabel = RegExp(
    r'\b(?:best\s*(?:(?:if\s+)?used\s*)?(?:by|before)|use\s*by|sell\s*by|exp(?:iry|iration|ires)?(?:\s+date)?|bb(?:e|d)?)(?=\b|\d)',
    caseSensitive: false,
  );
  static final _otherLabel = RegExp(
    r'\b(?:mfg|mfd|manufactur(?:ed|ing|e)|packed|pack\s+date|prod(?:uced|uction)?|(?:batch|lot)(?:\s*(?:no|code|number))?)(?=\b|\d)',
    caseSensitive: false,
  );
  static final _leading = RegExp(r'^[\s:.\-]+');
  static final _yearFirst =
      RegExp(r'^(\d{4})\s*([/.\-])\s*(\d{1,2})\s*\2\s*(\d{1,2})$');
  static final _yearLast =
      RegExp(r'^(\d{1,2})\s*([/.\-])\s*(\d{1,2})\s*\2\s*(\d{4}|\d{2})$');
  static final _dayMonth = RegExp(
      r'^(\d{1,2})[ ,./\-]*([A-Za-z]{3,9})[ ,./\-]*(\d{4}|\d{2})(?!\d)(.*)$');
  static final _monthDay = RegExp(
      r'^([A-Za-z]{3,9})[ ,./\-]*(\d{1,2})[ ,./\-]*(\d{4}|\d{2})(?!\d)(.*)$');
  static final _monthYearOnly = RegExp(
    r'^[A-Za-z]{3,9}[ ,./\-]*(?:19\d{2}|20\d{2}|21\d{2}|2200)(?!\d)',
  );
  static final _printedSuffix =
      RegExp(r'^\s+[A-Z0-9]{1,8}(?:[ .:A-Z0-9-]{0,35})$');
  static final _compact = RegExp(r'^(\d{6}|\d{8})$');
  static final _spaced = RegExp(r'^\d{1,4}\s+\d{1,2}\s+\d{2,4}$');
  static final _numericOcr = RegExp(r'^[0-9OoIl|\s/.\-]+$');
  static final _time = RegExp(r'\s+\d{1,2}:\d{2}(?::\d{2})?\s*$');
  static const _months = [
    'january',
    'february',
    'march',
    'april',
    'may',
    'june',
    'july',
    'august',
    'september',
    'october',
    'november',
    'december',
  ];

  static int _year(String text) =>
      int.parse(text) + (text.length == 2 ? 2000 : 0);

  static int? _month(String text) {
    final value = text.toLowerCase();
    final index =
        _months.indexWhere((m) => m == value || m.substring(0, 3) == value);
    return index < 0 ? (value == 'sept' ? 9 : null) : index + 1;
  }

  static Set<String> _dates(String text, {bool labeled = false}) {
    final dates = <String>{};
    var stamp = text
        .trim()
        .replaceAll(RegExp(r'[‐‑–—]'), '-')
        .replaceAllMapped(RegExp(r'\s*([/.-])\s*'), (match) => match[1]!);
    // Letter corrections apply only to an explicitly labeled numeric stamp.
    if (labeled && _numericOcr.hasMatch(stamp)) {
      stamp = stamp
          .replaceAll(RegExp(r'[Oo]'), '0')
          .replaceAll(RegExp(r'[Il|]'), '1');
    }
    if (labeled && _spaced.hasMatch(stamp)) {
      stamp = stamp.replaceAll(RegExp(r'\s+'), '/');
    }
    void add(int year, int? month, int day) {
      if (year < 1900 ||
          year > 2200 ||
          month == null ||
          month < 1 ||
          month > 12 ||
          day < 1 ||
          day > 31) {
        return;
      }
      final date = DateTime.utc(year, month, day);
      if (date.year == year && date.month == month && date.day == day) {
        dates.add(PantryItem.dateKey(date));
      }
    }

    if (_monthYearOnly.hasMatch(stamp)) return dates;
    if (labeled && _compact.hasMatch(stamp)) {
      final a = int.parse(stamp.substring(0, 2));
      final b = int.parse(stamp.substring(2, 4));
      final year = _year(stamp.substring(4));
      add(year, a, b);
      add(year, b, a);
      if (stamp.length == 8) {
        add(int.parse(stamp.substring(0, 4)), int.parse(stamp.substring(4, 6)),
            int.parse(stamp.substring(6)));
      }
    } else if (_yearFirst.firstMatch(stamp) case final match?) {
      add(_year(match[1]!), int.parse(match[3]!), int.parse(match[4]!));
    } else if (_yearLast.firstMatch(stamp) case final match?) {
      final a = int.parse(match[1]!);
      final b = int.parse(match[3]!);
      final year = _year(match[4]!);
      add(year, a, b);
      add(year, b, a);
    } else if (_dayMonth.firstMatch(stamp) case final match?
        when _namedSuffix(match, labeled)) {
      add(_year(match[3]!), _month(match[2]!), int.parse(match[1]!));
    } else if (_monthDay.firstMatch(stamp) case final match?
        when _namedSuffix(match, labeled)) {
      add(_year(match[3]!), _month(match[1]!), int.parse(match[2]!));
    }
    return dates;
  }

  static bool _namedSuffix(RegExpMatch match, bool labeled) {
    final suffix = match[4]!;
    if (suffix.isEmpty) return true;
    return labeled
        ? RegExp(r'^[ A-Z]').hasMatch(suffix)
        : match[3]!.length == 4 && _printedSuffix.hasMatch(suffix);
  }

  static String _kind(String label) {
    final lower = label.toLowerCase();
    if (lower.startsWith('best') || lower.startsWith('bb')) {
      return 'Best before';
    }
    if (lower.startsWith('sell')) return 'Sell by';
    if (lower.startsWith('use')) return 'Use by';
    return 'Expiration';
  }

  static List<PantryDateCandidate> candidates(String text) {
    if (text.length > 12000) return const [];
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(80)
        .toList();
    final labeled = <PantryDateCandidate>{};
    final standalone = <PantryDateCandidate>{};
    var hasDateLabel = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.length > 160) continue;
      final labels = _dateLabel.allMatches(line).toList();
      if (labels.isNotEmpty) {
        hasDateLabel = true;
        for (var j = 0; j < labels.length; j++) {
          final label = labels[j];
          final next =
              j + 1 < labels.length ? labels[j + 1].start : line.length;
          var stamp =
              line.substring(label.end, next).replaceFirst(_leading, '');
          if (j == labels.length - 1 &&
              i + 1 < lines.length &&
              (stamp.isEmpty || RegExp(r'[/.-]$').hasMatch(stamp.trim()))) {
            final nextLine = lines[i + 1];
            if (!_dateLabel.hasMatch(nextLine) &&
                _otherLabel.matchAsPrefix(nextLine) == null) {
              stamp = '$stamp $nextLine'.trim();
            }
          }
          final other = _otherLabel.firstMatch(stamp);
          if (other != null) stamp = stamp.substring(0, other.start);
          stamp = stamp.replaceFirst(_time, '').trim();
          for (final date in _dates(stamp, labeled: true)) {
            labeled
                .add((dateKey: date, kind: _kind(label[0]!), printed: stamp));
          }
        }
      } else if (i == 0 || !_otherLabel.hasMatch(lines[i - 1])) {
        // For unmarked dates, require a complete stamp on its own line.
        for (final date in _dates(line)) {
          standalone
              .add((dateKey: date, kind: 'Unlabeled date', printed: line));
        }
      }
    }
    return List<PantryDateCandidate>.unmodifiable(
        (hasDateLabel ? labeled : standalone).take(12));
  }
}

typedef PantryDateReviewResult = ({String? date, bool manual, bool retry});

class PantryDateReview extends StatefulWidget {
  const PantryDateReview({
    super.key,
    required this.recognized,
    required this.currentDate,
  });

  final String recognized;
  final String? currentDate;

  @override
  State<PantryDateReview> createState() => _PantryDateReviewState();
}

class _PantryDateReviewState extends State<PantryDateReview> {
  late final options = PantryDateScan.candidates(widget.recognized);
  late int? _selected = options.length == 1 ? 0 : null;

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    return AlertDialog(
      scrollable: true,
      title: const Text('Review printed date'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.currentDate case final current?)
            Text('Current pantry date: $current'),
          const Text(
              'Check the date against the package. A printed date is not a safety check.'),
          if (options.isEmpty) ...[
            const Text(
                'No complete date was found. Frame just the date stamp and its label.'),
            if (widget.recognized.trim().isNotEmpty)
              SelectableText(
                  'Read: ${String.fromCharCodes(widget.recognized.trim().runes.take(160))}'),
          ] else ...[
            const Text(
                'Select the matching date. Numeric stamps can have more than one interpretation.'),
            for (final (index, option) in options.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_selected == index
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked),
                selected: _selected == index,
                title:
                    Text(dates.formatFullDate(DateTime.parse(option.dateKey))),
                subtitle: Text('${option.kind} · Read: ${option.printed}'),
                onTap: () => setState(() => _selected = index),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop<PantryDateReviewResult>(
              context, (date: null, manual: true, retry: false)),
          child: const Text('Pick manually'),
        ),
        if (options.isEmpty)
          FilledButton(
            onPressed: () => Navigator.pop<PantryDateReviewResult>(
              context,
              (date: null, manual: false, retry: true),
            ),
            child: const Text('Scan again'),
          )
        else
          FilledButton(
            onPressed: _selected == null
                ? null
                : () => Navigator.pop<PantryDateReviewResult>(
                      context,
                      (
                        date: options[_selected!].dateKey,
                        manual: false,
                        retry: false
                      ),
                    ),
            child: const Text('Use date'),
          ),
      ],
    );
  }
}
