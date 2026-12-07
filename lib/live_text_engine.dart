import 'dart:math' as math;

/// A box in a camera frame, as fractions of the upright frame (0 to 1).
class LiveBox {
  const LiveBox(this.left, this.top, this.right, this.bottom);
  final double left, top, right, bottom;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
  double get height => bottom - top;
  LiveBox shift(double dx, double dy) => LiveBox(left + dx, top + dy, right + dx, bottom + dy);
  double verticalOverlap(LiveBox other) {
    final overlap = math.min(bottom, other.bottom) - math.max(top, other.top);
    final smaller = math.min(height, other.height);
    return smaller <= 0 ? 0 : (overlap / smaller).clamp(0, 1).toDouble();
  }

  bool overlapsHorizontally(LiveBox other) => math.min(right, other.right) > math.max(left, other.left);

  /// Shared width as a share of the narrower box.
  double sharesWidth(LiveBox other) {
    final shared = math.min(right, other.right) - math.max(left, other.left);
    final narrower = math.min(right - left, other.right - other.left);
    return shared <= 0 || narrower <= 0 ? 0 : shared / narrower;
  }
}

class LiveWord {
  const LiveWord(this.text, this.box);
  final String text;
  final LiveBox box;
}

class LiveLine {
  const LiveLine(this.text, this.box, [this.words = const [], this.block]);
  final String text;
  final LiveBox box;
  final List<LiveWord> words;

  /// The paragraph the recognizer put this line in, if it said. Keeps
  /// columns (an ingredient list beside a nutrition table) apart.
  final LiveBox? block;
}

/// One camera frame's text, with how sharp the frame was (higher is sharper).
class LiveFrame {
  const LiveFrame(this.lines, {this.sharpness = 1, this.brightness});
  final List<LiveLine> lines;
  final double sharpness;

  /// Mean brightness of the middle of the picture, 0 (black) to 1, when
  /// the camera measured it.
  final double? brightness;

  /// A compact form, so scans recorded on a phone can be replayed in tests.
  Map<String, Object?> toJson() {
    List<double> box(LiveBox b) => [
          for (final v in [b.left, b.top, b.right, b.bottom]) (v * 10000).round() / 10000
        ];
    return {
      's': (sharpness * 1000).round() / 1000,
      if (brightness case final value?) 'v': (value * 1000).round() / 1000,
      'l': [
        for (final line in lines)
          {
            't': line.text,
            'b': box(line.box),
            if (line.block case final block?) 'k': box(block),
            'w': [
              for (final word in line.words) [word.text, ...box(word.box)]
            ],
          },
      ],
    };
  }

  factory LiveFrame.fromJson(Map<String, Object?> json) {
    LiveBox box(Object? value) {
      final v = [for (final n in value! as List) (n as num).toDouble()];
      return LiveBox(v[0], v[1], v[2], v[3]);
    }

    return LiveFrame([
      for (final line in json['l']! as List)
        if (line case final Map<String, Object?> line)
          LiveLine(
              line['t']! as String,
              box(line['b']),
              [
                for (final word in line['w']! as List)
                  if (word case [final String text, ...final rest]) LiveWord(text, box(rest)),
              ],
              line['k'] == null ? null : box(line['k'])),
    ], sharpness: (json['s']! as num).toDouble(), brightness: (json['v'] as num?)?.toDouble());
  }
}

/// Shared string tools.
class LiveText {
  const LiveText._();

  static String key(String text) => text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Levenshtein distance, cut off early once it passes [limit].
  static int distance(String a, String b, {int limit = 1 << 30}) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0)..[0] = i;
      var best = current[0];
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        current[j] = math.min(math.min(current[j - 1] + 1, previous[j] + 1), previous[j - 1] + cost);
        if (current[j] < best) best = current[j];
      }
      if (best > limit) return best;
      previous = current;
    }
    return previous[b.length];
  }

  /// 1 for the same text, 0 for nothing in common.
  static double similarity(String a, String b) {
    final x = key(a), y = key(b);
    final longest = math.max(x.length, y.length);
    if (longest == 0) return 1;
    return 1 - distance(x, y) / longest;
  }
}

/// A line of text seen in many frames, and what each frame read.
class _Track {
  _Track(this.box);
  LiveBox box;
  LiveBox? block;
  final readings = <String, double>{};

  /// Where each reading was seen: a piece cut off by the edge of the
  /// picture sits apart from the full line.
  final places = <String, LiveBox>{};
  int seen = 0;

  /// Where the chosen reading was seen.
  LiveBox get place => places[consensus] ?? box;
  double get weight => readings.values.fold(0, (sum, value) => sum + value);
  String? _consensus;

  void add(LiveLine line, double weight) {
    // Ease toward the new position so a shaky hand does not jump the track.
    box = LiveBox(
      box.left * 0.7 + line.box.left * 0.3,
      box.top * 0.7 + line.box.top * 0.3,
      box.right * 0.7 + line.box.right * 0.3,
      box.bottom * 0.7 + line.box.bottom * 0.3,
    );
    final next = line.block;
    final last = block;
    block = next == null || last == null
        ? next ?? last
        : LiveBox(
            last.left * 0.7 + next.left * 0.3,
            last.top * 0.7 + next.top * 0.3,
            last.right * 0.7 + next.right * 0.3,
            last.bottom * 0.7 + next.bottom * 0.3,
          );
    final text = line.text.trim();
    readings.update(text, (sum) => sum + weight, ifAbsent: () => weight);
    final seenAt = places[text];
    places[text] = seenAt == null
        ? line.box
        : LiveBox(
            seenAt.left * 0.7 + line.box.left * 0.3,
            seenAt.top * 0.7 + line.box.top * 0.3,
            seenAt.right * 0.7 + line.box.right * 0.3,
            seenAt.bottom * 0.7 + line.box.bottom * 0.3,
          );
    if (readings.length > 12) {
      // Keep the cost bounded: drop the weakest one-off misread.
      final weakest = readings.entries.reduce((a, b) => b.value < a.value ? b : a).key;
      readings.remove(weakest);
      places.remove(weakest);
    }
    seen++;
    _consensus = null;
  }

  /// The reading closest to all the others (weighted medoid), then a
  /// word-by-word vote among readings of that same text (ROVER style).
  ///
  /// Only readings close to the medoid vote: the recognizer splits dense
  /// print into lines differently from frame to frame, and voting word by
  /// word across different splits mixed neighbouring sentences.
  String get consensus => _consensus ??= _vote();

  String _vote() {
    final entries = readings.entries.toList();
    if (entries.length == 1) return entries.single.key;
    var medoid = entries.first.key;
    var lowest = double.infinity;
    for (final candidate in entries) {
      var cost = 0.0;
      for (final other in entries) {
        cost += LiveText.distance(LiveText.key(candidate.key), LiveText.key(other.key)) * other.value;
      }
      if (cost < lowest) {
        lowest = cost;
        medoid = candidate.key;
      }
    }
    // A line cut off by the edge of the picture reads as a piece of
    // itself; a fuller reading that holds the medoid wins if read enough.
    final core = LiveText.key(medoid).split(' ');
    final medoidWeight = readings[medoid]!;
    bool holds(String text) {
      final words = LiveText.key(text).split(' ');
      return core.every((word) => words.any((other) => LiveText.similarity(other, word) >= 0.6));
    }

    final fuller = entries
        .where((entry) => entry.key.length > medoid.length + 3 && holds(entry.key) && entry.value * 4 >= medoidWeight)
        .fold<MapEntry<String, double>?>(
            null, (best, entry) => best == null || entry.value > best.value ? entry : best);
    if (fuller != null) medoid = fuller.key;
    final length = medoid.split(RegExp(r'\s+')).length;
    final same = [
      for (final entry in entries)
        if (LiveText.similarity(entry.key, medoid) >= 0.75)
          (words: entry.key.split(RegExp(r'\s+')), weight: entry.value),
    ]..removeWhere((reading) => reading.words.length != length);
    if (same.length < 2) return medoid;
    return [
      for (var i = 0; i < length; i++)
        () {
          final votes = <String, double>{};
          for (final reading in same) {
            votes.update(reading.words[i], (sum) => sum + reading.weight, ifAbsent: () => reading.weight);
          }
          return votes.entries.reduce((a, b) => b.value > a.value ? b : a).key;
        }(),
    ].join(' ');
  }

  /// Share of the weight that agrees closely with the consensus.
  double get agreement {
    final total = readings.values.fold<double>(0, (sum, value) => sum + value);
    final text = consensus;
    final agreeing = readings.entries
        .where((entry) => LiveText.similarity(entry.key, text) >= 0.8)
        .fold<double>(0, (sum, entry) => sum + entry.value);
    return total == 0 ? 0 : agreeing / total;
  }
}

/// A line the scanner has settled on, with where it sits in the frame.
typedef LiveResultLine = ({String text, LiveBox box, bool settled, LiveBox? block});

/// Reads a flat page (recipe card, label panel) over many frames. Each line
/// is followed across frames by position, allowing for the hand moving, and
/// its text is voted on, so one blurry or glary frame cannot spoil it.
class LivePageReader {
  LivePageReader({this.settleAfter = 3});

  /// Frames that must have read a line before it counts as settled.
  final int settleAfter;
  final _tracks = <_Track>[];
  int frames = 0;

  /// Where the page sits against the first frames that read it.
  double _shiftX = 0, _shiftY = 0;

  void add(LiveFrame frame) {
    frames++;
    final weight = frame.sharpness <= 0 ? 0.1 : frame.sharpness;
    final lines = [
      for (final line in frame.lines)
        if (line.text.trim().isNotEmpty) line
    ];
    if (lines.isEmpty) return;
    // How far the page moved: the median offset of lines read before. The
    // search starts where the last frame put the page, so a long pan across
    // the label keeps its place ("Sugar, Cream" read at x 0.45, then 0.01).
    final dx = <double>[], dy = <double>[];
    for (final line in lines) {
      final expected = line.box.shift(_shiftX, _shiftY);
      // Only nearby tracks: a hand moves the page a little between frames.
      final match = _best(
          LiveLine(line.text, expected, line.words, line.block),
          (track) =>
              (track.box.centerY - expected.centerY).abs() <= 0.2 &&
              (track.box.centerX - expected.centerX).abs() <= 0.3,
          minimum: 0.75);
      if (match != null) {
        dx.add(match.box.centerX - line.box.centerX);
        dy.add(match.box.centerY - line.box.centerY);
      }
    }
    // A frame that matches nothing keeps the last known place.
    if (dx.isNotEmpty) {
      _shiftX = _median(dx);
      _shiftY = _median(dy);
    }
    final shiftX = _shiftX, shiftY = _shiftY;
    final used = <_Track>{};
    for (final original in lines) {
      final line = LiveLine(
          original.text, original.box.shift(shiftX, shiftY), original.words, original.block?.shift(shiftX, shiftY));
      final track = _best(
          line,
          (track) =>
              !used.contains(track) &&
              track.box.verticalOverlap(line.box) >= 0.5 &&
              track.box.overlapsHorizontally(line.box),
          minimum: 0.6);
      final target = track ?? (_Track(line.box)..box = line.box);
      if (track == null) _tracks.add(target);
      // Print near the edges of the picture is squeezed on a curved
      // package and often out of focus: it counts for less.
      final edge = math.min(1.0, (original.box.centerX - 0.5).abs() * 2);
      target.add(line, weight * (1 - 0.5 * edge));
      used.add(target);
    }
  }

  /// [longer] holds all of [shorter]'s words and more, and was read often
  /// enough to trust.
  /// How much text a track has confirmed: a full line read nine times
  /// outweighs a fragment of it read a dozen times.
  static double _mass(_Track track) => track.weight * LiveText.key(track.consensus).split(' ').length;

  static bool _extends(_Track longer, _Track shorter) {
    final a = LiveText.key(longer.consensus), b = LiveText.key(shorter.consensus);
    if (a.length <= b.length || longer.seen < 3) return false;
    if (a.contains(b)) return true;
    return _covers(longer.consensus, shorter.consensus);
  }

  /// Whether every word of [shorter] is in [longer], misreads aside
  /// ("Butter, Guar Gum, Soy" in "Buttermilk*, Butter, Guar Gum, Soy"), a
  /// word cut off at the frame's edge counting as the word it begins
  /// ("Potassium Chlor" in "Potassium Chloride, Chicken Fat").
  static bool _covers(String longer, String shorter) {
    final words = _bareWords(longer), parts = _bareWords(shorter);
    if (parts.isEmpty || parts.length > words.length) return false;
    return parts.every((part) => words.any(
        (word) => LiveText.similarity(word, part) >= 0.75 || (word.length > part.length && word.startsWith(part))));
  }

  _Track? _best(LiveLine line, bool Function(_Track) allowed, {required double minimum}) {
    _Track? best;
    var score = minimum;
    for (final track in _tracks) {
      if (!allowed(track)) continue;
      final similarity = LiveText.similarity(track.consensus, line.text);
      if (similarity >= score) {
        score = similarity;
        best = track;
      }
    }
    return best;
  }

  static double _median(List<double> values) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2];
  }

  /// Lines read in at least two frames, top to bottom.
  List<LiveResultLine> get lines {
    // Where two tracks cover the same spot (the same print split two ways),
    // keep the one read more.
    final tracks = [
      for (final track in _tracks)
        if (track.seen >= math.min(2, settleAfter)) track
    ]..sort((a, b) => _mass(b).compareTo(_mass(a)));
    final kept = <_Track>[];
    for (final track in tracks) {
      // Overlapping tracks with unrelated words ("*Dried" beside
      // "CONTAINS EGG, MILK") are separate print, and both are kept.
      final index = kept.indexWhere((other) =>
          other.place.verticalOverlap(track.place) >= 0.5 &&
          other.place.sharesWidth(track.place) >= 0.5 &&
          _related(other.consensus, track.consensus));
      if (index < 0) {
        kept.add(track);
      } else if (_extends(track, kept[index])) {
        // A fuller read of the same line ("CONTAINS EGG, MILK, SOY AND"
        // over "CONTAINS", read more often while the can turned) wins.
        kept[index] = track;
      }
    }
    return [
      for (final track in kept)
        (
          text: track.consensus,
          box: track.place,
          settled: track.seen >= settleAfter && track.agreement >= 0.5,
          block: track.block,
        ),
    ]..sort((a, b) => a.box.centerY.compareTo(b.box.centerY));
  }

  /// A line that started left of the column, without the capitalised
  /// words bled in from the panel beside it ("EFCAL SOURCES Buttermilk."
  /// is "Buttermilk."). Kept whole when it is capitals throughout.
  static String _withoutBleed(String text) {
    final words = text.split(' ');
    var skip = 0;
    while (skip < words.length - 1 && RegExp(r'^[^a-z]*[A-Z]{2,}[^a-z]*$').hasMatch(words[skip])) {
      skip++;
    }
    final rest = words.skip(skip).join(' ');
    return RegExp(r'[a-z]').hasMatch(rest) ? rest : text;
  }

  /// Words without punctuation: "Cream,Serving" is two words, "Oil," is "oil".
  static List<String> _bareWords(String text) => text
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9%]+'))
      .where((word) => word.isNotEmpty)
      .toList();

  /// Accents misread onto plain letters ("Natúral", "Maltodextín").
  static String _plain(String text) {
    text = text.toLowerCase();
    const from = 'àáâäãåèéêëìíîïòóôöõùúûüñçő', to = 'aaaaaaeeeeiiiiooooouuuuncoo';
    final out = StringBuffer();
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      final index = from.indexOf(char);
      out.write(index < 0 ? char : to[index]);
    }
    return out.toString();
  }

  /// Whether the shorter reading's words appear in the other.
  static bool _related(String a, String b) {
    final first = _bareWords(a), second = _bareWords(b);
    if (first.isEmpty || second.isEmpty) return false;
    final (short, long) = first.length <= second.length ? (first, second) : (second, first);
    final shared = short
        .where((word) => long.any((other) =>
            LiveText.similarity(other, word) >= 0.6 || (other.length > word.length && other.startsWith(word))))
        .length;
    // One garbled word ("ROina wheat, egg" under "(semolina wheat, egg")
    // still marks the same print.
    return shared >= (short.length * 2 / 3).ceil();
  }

  int get settled => lines.where((line) => line.settled).length;

  /// Every tracked line with all its readings, for tuning on recordings.
  List<({LiveBox box, Map<String, double> readings, int seen})> get debugTracks => [
        for (final track in _tracks) (box: track.box, readings: Map.of(track.readings), seen: track.seen),
      ];

  /// The page as text: paragraph by paragraph, as the recognizer grouped
  /// them, joining lines that sit side by side within a paragraph.
  String get text => [for (final block in blocksOf(lines)) rowsOf(block).join('\n')].join('\n');

  /// An "Ingredients" heading at the start of a line, allowing the
  /// misreads seen on cans ("Ingredlents:", "lngredients", "1NGREDIENTS").
  static final ingredientsHeading = RegExp(
    r'^\W*[il1|!]?n[gq][rn][eéc]d[il1|!]?[eéc]?n[tf]s?\b',
    caseSensitive: false,
  );

  // "CONTAINS EGG, MILK…", not "Contains less than 2% of:" inside the list.
  static final _allergens = RegExp(r'^\W*contains\b(?!\s*(?:less|2\s*%|one or more))', caseSensitive: false);
  // "DIST. BY", misread as "LST. BY" or "UST. BY", or an address line
  // ("INC, MINNEAPOLIS, MN 55440").
  static final _distributor = RegExp(
    r'^\W*(?:dist|dst|distributed|manufactured for|mfd)\b|\bdistributed\s+by\b|^\W*\w{0,4}[.,]?\s*by\s+[A-Z]{3,}|\binc\b[.,]|\b[A-Z]{2}\s+\d{5}\b',
    caseSensitive: false,
  );

  /// The column that starts at a heading ("Ingredients:"): lines aligned
  /// with the heading's left edge, from the heading down until a gap. Text
  /// printed beside the column (a nutrition table, a barcode) is left out.
  /// Null when no line matches [heading].
  String? columnFrom(RegExp heading) => columnOf(heading)?.text;

  /// The column under [heading] with its lines, and whether it is
  /// complete: its end was seen (the allergen sentence, an address or a
  /// gap below) and every line in it is confirmed.
  ({String text, int lines, int confirmed, bool complete})? columnOf(RegExp heading) {
    final all = lines;
    // A heading read at the edge of the picture as the camera panned
    // ("Ingredlents: Chlc.") sits apart from the list: the heading is the
    // one with the most confirmed lines under it.
    final candidates = [
      for (final start in all.where((line) => heading.hasMatch(line.text))) (start: start, column: _columnUnder(start, all)),
    ];
    if (candidates.isEmpty) return null;
    // Among settled headings with about the most confirmed lines under
    // them, the fullest read of the heading row.
    final settled = candidates.where((candidate) => candidate.start.settled).toList();
    final pool = settled.isNotEmpty ? settled : candidates;
    final most = pool.map((candidate) => candidate.column.confirmed).reduce(math.max);
    final close = [for (final candidate in pool) if (candidate.column.confirmed >= most - 2) candidate];
    close.sort((a, b) {
      final words = _bareWords(b.start.text).length.compareTo(_bareWords(a.start.text).length);
      if (words != 0) return words;
      final confirmed = b.column.confirmed.compareTo(a.column.confirmed);
      return confirmed != 0 ? confirmed : b.column.lines.compareTo(a.column.lines);
    });
    return close.first.column;
  }

  ({String text, int lines, int confirmed, bool complete}) _columnUnder(
      LiveResultLine start, List<LiveResultLine> all) {
    var ended = false;
    final height = start.box.height;
    bool aligned(LiveResultLine line) => (line.box.left - start.box.left).abs() <= math.max(0.06, 3 * height);
    final picked = [start];
    // The row that ended the allergen sentence: other reads of that row
    // ("RFS9TE WHEAT INGREDIENTS." and "WHEAT INGREDIENTS.") still count.
    LiveResultLine? lastRow, address;
    for (final line in all) {
      if (identical(line, start) || line.box.top < start.box.top) continue;
      if (lastRow != null) {
        if (line.box.top > lastRow.box.bottom + height) break;
        // Only other reads of that row: the panel beside the list carries
        // on at the same height ("DO NOT USE IF TAB IS LIFTED").
        if (!_covers(line.text, lastRow.text) && !_covers(lastRow.text, line.text)) continue;
      }
      // A line can start a little left of the column when the panel beside
      // it bled in ("SOURCES Buttermilk, Butter"), as long as it runs on
      // across the column.
      final bled = line.box.left < start.box.left &&
          line.box.left >= start.box.left - 0.2 &&
          line.box.right >= start.box.left + 0.25;
      if (!aligned(line) && !bled) continue;
      if (line.box.top - picked.last.box.bottom > 3 * height) {
        ended = true;
        break;
      }
      // The distributor's address follows the list, not part of it. Beside
      // the list it is the next panel, at the same height as the end of the
      // list.
      if (_distributor.hasMatch(line.text)) {
        if (!aligned(line)) continue;
        // The list's last row can be logged at the address's height
        // ("SALES DISTRIBUTED BY" beside "WHEAT INGREDIENTS."): it ends
        // once the reading is past that row.
        address ??= line;
        continue;
      }
      if (address != null && line.box.top > address.box.bottom - 0.3 * height) {
        ended = true;
        break;
      }
      picked.add(line);
      // The allergen statement ends the list once its sentence ends.
      if (lastRow == null &&
          picked.any((other) => _allergens.hasMatch(other.text)) &&
          line.text.trimRight().endsWith('.')) {
        ended = true;
        lastRow = line;
      }
    }
    // A short piece whose words all sit in a fuller line of the column
    // was logged in the wrong place while the item turned.
    bool echo(LiveResultLine line) {
      // Allergen and warning lines are never dropped.
      if (RegExp(r'\b(?:contains?|may|allerg|warning|manufactured|processed)', caseSensitive: false)
          .hasMatch(line.text)) {
        return false;
      }
      // Bare words: "te')," is the end of "white\"),".
      final words = LiveText.key(line.text).split(' ');
      return words.length <= 3 &&
          picked.any((other) {
            if (identical(other, line) || other.text.length * 2 < line.text.length * 3) return false;
            // A piece on the same row as a fuller line is a cut-off part of it
            // ("noina" from "(semolina"), so a looser match will do.
            final minimum = other.box.verticalOverlap(line.box) >= 0.5 ? 0.6 : 0.75;
            return words.every((word) => LiveText.key(other.text)
                .split(' ')
                .any((w) => w.contains(word) || LiveText.similarity(w, word) >= minimum));
          });
    }

    // Two reads of one printed row ("Carrots, Celery," under "Carrots,
    // Celery, Cooked White"): keep the confirmed one, then the one that
    // stays inside the column (no "Serving size" from the next panel),
    // then the fuller one.
    // The column's right edge from its full rows: cut-off pieces
    // ("Cooked", "soked") would pull it in and push whole rows outside.
    final full = [for (final line in picked) if (line.settled && _bareWords(line.text).length >= 3) line];
    final rights = [for (final line in full.length >= 3 ? full : picked) line.box.right]..sort();
    final edge = rights[rights.length ~/ 2] + 0.08;
    int rank(LiveResultLine line) => (line.settled ? 4 : 0) + (line.box.right <= edge ? 2 : 0);
    final doubled = <LiveResultLine>{};
    for (final (i, a) in picked.indexed) {
      for (final b in picked.skip(i + 1)) {
        if (doubled.contains(a) || doubled.contains(b)) continue;
        // Two reads of one row overlap and share most words ("Mod Fed Food
        // Starch." and "Modified Food Starch."). Rows that only overlap
        // are kept: a moving camera can set two real rows close together.
        final overlap = a.box.verticalOverlap(b.box);
        // A short piece on a fuller row is a misread of part of it: an
        // unconfirmed one ("bofed" on "Modified Food Starch", "Nen let,
        // Egg" on "Chicken Meat, Egg Noodle"), or a confirmed one that
        // shares a word ("Onion F" on "Onion Powder, Chicken").
        bool scrapOf(LiveResultLine piece, LiveResultLine row) {
          final words = _bareWords(piece.text), others = _bareWords(row.text);
          if (identical(piece, start) || words.isEmpty || piece.text.length >= row.text.length) return false;
          // A garbled read of the same row ends as it does ("bae lnt Eg9
          // Noodle" on "Chicken Meat, Egg Noodle").
          if (others.isNotEmpty && LiveText.similarity(words.last, others.last) >= 0.8) return true;
          if (!piece.settled) return words.length <= 3;
          // One word lying across most of a fuller row ("Bterm" on
          // "Buttermilk, Butter") is part of it, however badly read.
          if (words.length == 1 && overlap >= 0.8) return true;
          return words.length <= 2 &&
              words.any((word) => others.any((other) =>
                  LiveText.similarity(other, word) >= 0.6 || (other.length > word.length && other.startsWith(word))));
        }

        final scrap = overlap >= 0.5 && (scrapOf(a, b) || scrapOf(b, a));
        // The same row logged a row or two away while the item turned
        // ("Coked White Chicken Meat, Egg" under "Cooked White Chicken
        // Meat, Egg"): the read inside the column wins.
        final gap = math.max(a.box.top, b.box.top) - math.min(a.box.bottom, b.box.bottom);
        // Two rows of a list next to each other never start with the same
        // two words ("Salt, Water, Maltodextin, Chidenht" under "Salt,
        // Water, Maltodextrin, Chicken Fat,").
        bool sameStart() {
          final x = _bareWords(a.text), y = _bareWords(b.text);
          if (x.length < 2 || y.length < 2) return false;
          return LiveText.similarity(x[0], y[0]) >= 0.75 && LiveText.similarity(x[1], y[1]) >= 0.75;
        }

        if (!scrap &&
            overlap < 0.4 &&
            gap <= 2 * height &&
            (LiveText.similarity(LiveText.key(a.text), LiveText.key(b.text)) >= 0.8 || sameStart())) {
          final first = rank(a), second = rank(b);
          final loser = identical(a, start)
              ? b
              : identical(b, start)
                  ? a
                  : first != second
                      ? (first > second ? b : a)
                      : (a.text.length >= b.text.length ? b : a);
          doubled.add(loser);
          continue;
        }
        if (!scrap && (overlap < 0.4 || !(_related(a.text, b.text) || sameStart()))) continue;
        // The heading line is never the one dropped.
        if (identical(a, start) || identical(b, start)) {
          doubled.add(identical(a, start) ? b : a);
          continue;
        }
        // A read that holds all of the other one and more ("Oil, Salt,
        // Sugar…" over "Oil, S") wins, confirmed or not, unless its extra
        // words run past the column ("Soybean Oil, Seriny" from "Serving
        // size" beside it).
        bool inside(LiveResultLine line) => line.box.right <= edge;
        if (a.text.length > b.text.length && _covers(a.text, b.text) && (inside(a) || !inside(b))) {
          doubled.add(b);
          continue;
        }
        if (b.text.length > a.text.length && _covers(b.text, a.text) && (inside(b) || !inside(a))) {
          doubled.add(a);
          continue;
        }
        final first = rank(a), second = rank(b);
        doubled.add(first != second ? (first > second ? b : a) : (a.text.length >= b.text.length ? b : a));
      }
    }
    // A line starting left of the heading carries words from the panel
    // beside it ("LSURCS Buttermilk").
    // An unconfirmed second read of a confirmed row, logged a row away
    // while the can turned ("Carots, Celery," below "Carrots, Celery,
    // Cooked White"): it starts like that row and shares half its words.
    bool stray(LiveResultLine line) {
      if (line.settled) return false;
      // A rougher read whose words all sit in a confirmed row beside it
      // ("e , Celery, Modified Fo" by "white\"), Celery, Modified Food
      // Starch.").
      if (picked.any((row) =>
          !identical(row, line) &&
          row.settled &&
          row.text.length > line.text.length &&
          (row.box.verticalOverlap(line.box) >= 0.3 ||
              math.max(row.box.top, line.box.top) - math.min(row.box.bottom, line.box.bottom) <= 2 * height) &&
          _covers(row.text, [for (final word in _bareWords(line.text)) if (word.length > 1) word].join(' ')))) {
        return true;
      }
      final words = _bareWords(line.text);
      if (words.isEmpty) return false;
      bool same(String a, String b) => LiveText.similarity(a, b) >= 0.75 || (b.length > a.length && b.startsWith(a));
      return picked.any((row) {
        if (identical(row, line) || !row.settled || doubled.contains(row)) return false;
        final others = _bareWords(row.text);
        if (others.isEmpty || !same(words.first, others.first)) return false;
        return words.where((word) => others.any((other) => same(word, other))).length * 2 >= words.length;
      });
    }

    // A second read that starts partway along a row beside it and runs on
    // past it ("Natural Flavor, Whey Powder, Calora" by "Extract, Natural
    // Flavor, Whey Powder,"), or a scrap with no real word ("te'),").
    bool partOfRow(LiveResultLine line) {
      final words = _bareWords(_plain(line.text));
      if (!words.any((word) => word.length >= 3)) return true;
      if (words.length < 3) return false;
      bool same(String a, String b) => LiveText.similarity(a, b) >= 0.75;
      return picked.any((row) {
        if (identical(row, line) || doubled.contains(row)) return false;
        final near = row.box.verticalOverlap(line.box) >= 0.3 ||
            math.max(row.box.top, line.box.top) - math.min(row.box.bottom, line.box.bottom) <= height;
        if (!near) return false;
        final others = _bareWords(_plain(row.text));
        if (others.length < 3 || same(words.first, others.first)) return false;
        final startsInside = others.skip(1).any((other) => same(words.first, other));
        final shared = words.where((word) => others.any((other) => same(word, other))).length;
        return startsInside && shared * 3 >= words.length * 2;
      });
    }

    final kept = [
      for (final line in picked)
        if (identical(line, start) || (!echo(line) && !doubled.contains(line) && !stray(line) && !partOfRow(line))) line,
    ];
    final confirmed = kept.where((line) => line.settled).length;
    return (
      text: [
        for (final line in kept) line.box.left < start.box.left - 0.03 ? _withoutBleed(line.text) : line.text,
      ].join('\n'),
      lines: kept.length,
      confirmed: confirmed,
      // An allergen statement must be read to its end ("…SOY AND" is not).
      complete: ended &&
          kept.length >= 3 &&
          confirmed == kept.length &&
          (!kept.any((line) => _allergens.hasMatch(line.text)) || kept.last.text.trimRight().endsWith('.')),
    );
  }

  /// Lines grouped into paragraphs, top to bottom. Lines whose paragraphs
  /// overlap are one paragraph; lines with no paragraph form one together.
  static List<List<LiveResultLine>> blocksOf(List<LiveResultLine> lines) {
    final groups = <({LiveBox? area, List<LiveResultLine> lines})>[];
    for (final line in lines) {
      final area = line.block;
      final index = groups.indexWhere((group) => area == null
          ? group.area == null
          : group.area != null && group.area!.verticalOverlap(area) > 0 && group.area!.sharesWidth(area) >= 0.5);
      if (index < 0) {
        groups.add((area: area, lines: [line]));
      } else {
        final group = groups[index];
        final joined = group.area == null || area == null
            ? null
            : LiveBox(
                math.min(group.area!.left, area.left),
                math.min(group.area!.top, area.top),
                math.max(group.area!.right, area.right),
                math.max(group.area!.bottom, area.bottom),
              );
        groups[index] = (area: joined, lines: [...group.lines, line]);
      }
    }
    double top(List<LiveResultLine> block) => block.map((line) => line.box.top).reduce(math.min);
    return [for (final group in groups) group.lines]..sort((a, b) => top(a).compareTo(top(b)));
  }

  /// Lines joined into rows where they sit side by side, top to bottom.
  /// Pieces of one printed line are merged where they overlap (a partial
  /// read beside the full one); lines across a wide gap, such as a column
  /// gutter, stay on lines of their own.
  static List<String> rowsOf(List<LiveResultLine> lines) {
    final rows = <List<LiveResultLine>>[];
    for (final line in [...lines]..sort((a, b) => a.box.centerY.compareTo(b.box.centerY))) {
      final row = rows.where((row) => row.first.box.verticalOverlap(line.box) >= 0.5).firstOrNull;
      if (row == null) {
        rows.add([line]);
      } else {
        row.add(line);
      }
    }
    final out = <String>[];
    for (final row in rows) {
      row.sort((a, b) => a.box.left.compareTo(b.box.left));
      var words = row.first.text.split(RegExp(r'\s+'));
      var right = row.first.box.right;
      for (final line in row.skip(1)) {
        final height = math.min(row.first.box.height, line.box.height);
        final next = line.text.split(RegExp(r'\s+'));
        if (line.box.left - right > 1.5 * height) {
          out.add(words.join(' '));
          words = next;
        } else {
          words = _joinWords(words, next);
        }
        right = math.max(right, line.box.right);
      }
      out.add(words.join(' '));
    }
    return out;
  }

  static bool _sameWord(String a, String b) =>
      LiveText.similarity(a, b) >= (math.max(a.length, b.length) <= 3 ? 1 : 0.6);

  /// [right] continues [left]: drop it if [left] already holds it, else
  /// join at the longest overlap of [left]'s end with [right]'s start.
  static List<String> _joinWords(List<String> left, List<String> right) {
    for (var start = 0; start + right.length <= left.length; start++) {
      if (Iterable<int>.generate(right.length).every((i) => _sameWord(left[start + i], right[i]))) return left;
    }
    for (var start = 0; start + left.length <= right.length; start++) {
      if (Iterable<int>.generate(left.length).every((i) => _sameWord(right[start + i], left[i]))) return right;
    }
    for (var k = math.min(left.length, right.length); k >= 1; k--) {
      if (Iterable<int>.generate(k).every((i) => _sameWord(left[left.length - k + i], right[i]))) {
        return [...left, ...right.skip(k)];
      }
    }
    return [...left, ...right];
  }
}

/// A row of words being stitched together while a can or jar turns.
class _Row {
  _Row(this.centerY);
  double centerY;
  final words = <Map<String, double>>[];
  List<String> get text => [for (final votes in words) votes.entries.reduce((a, b) => b.value > a.value ? b : a).key];
}

/// Reads a curved label while the item turns in front of the camera. Only
/// words in the flat middle strip of each frame are used (the edges of a can
/// are squeezed and misread), and each row is stitched where the new words
/// overlap what was already read, voting on overlapping words.
class LiveWrapReader {
  LiveWrapReader({this.band = 0.22, this.rowTolerance = 0.035});

  /// Half the width of the middle strip, as a fraction of the frame.
  final double band;
  final double rowTolerance;
  final _rows = <_Row>[];
  int frames = 0, stitched = 0;

  static bool _same(String a, String b) => LiveText.similarity(a, b) >= (math.max(a.length, b.length) <= 3 ? 1 : 0.75);

  void add(LiveFrame frame) {
    frames++;
    final weight = frame.sharpness <= 0 ? 0.1 : frame.sharpness;
    for (final line in frame.lines) {
      final words = [
        for (final word in line.words)
          if ((word.box.centerX - 0.5).abs() <= band && word.text.trim().isNotEmpty) word,
      ]..sort((a, b) => a.box.left.compareTo(b.box.left));
      if (words.isEmpty) continue;
      final y = words.map((word) => word.box.centerY).reduce((a, b) => a + b) / words.length;
      final row = _rows.where((row) => (row.centerY - y).abs() <= rowTolerance).firstOrNull ?? (_Row(y)..centerY = y);
      if (!_rows.contains(row)) _rows.add(row);
      row.centerY = row.centerY * 0.8 + y * 0.2;
      _merge(row, [for (final word in words) word.text.trim()], weight);
    }
  }

  void _merge(_Row row, List<String> fragment, double weight) {
    if (row.words.isEmpty) {
      row.words.addAll([
        for (final word in fragment) {word: weight}
      ]);
      return;
    }
    final current = row.text;
    // The longest run where the row's end matches the fragment's start
    // (turning one way) or the fragment's end matches the row's start.
    int overlap(List<String> left, List<String> right) {
      for (var k = math.min(left.length, right.length); k >= 1; k--) {
        var match = true;
        for (var i = 0; i < k; i++) {
          if (!_same(left[left.length - k + i], right[i])) {
            match = false;
            break;
          }
        }
        if (match && (k >= 2 || right.length == 1 || left.length == 1)) return k;
      }
      return 0;
    }

    // Already inside the row: vote on those words.
    for (var start = 0; start + fragment.length <= current.length; start++) {
      if (Iterable<int>.generate(fragment.length).every((i) => _same(current[start + i], fragment[i]))) {
        for (var i = 0; i < fragment.length; i++) {
          row.words[start + i].update(fragment[i], (sum) => sum + weight, ifAbsent: () => weight);
        }
        return;
      }
    }
    final forward = overlap(current, fragment);
    final backward = overlap(fragment, current);
    if (forward >= backward && forward > 0) {
      for (var i = 0; i < forward; i++) {
        row.words[current.length - forward + i].update(fragment[i], (sum) => sum + weight, ifAbsent: () => weight);
      }
      row.words.addAll([
        for (final word in fragment.skip(forward)) {word: weight}
      ]);
      stitched++;
    } else if (backward > 0) {
      for (var i = 0; i < backward; i++) {
        row.words[i].update(fragment[fragment.length - backward + i], (sum) => sum + weight, ifAbsent: () => weight);
      }
      row.words.insertAll(0, [
        for (final word in fragment.take(fragment.length - backward)) {word: weight}
      ]);
      stitched++;
    }
    // No overlap: the item turned too far between frames; skip this piece.
  }

  /// Rows top to bottom.
  String get text {
    final rows = [..._rows]..sort((a, b) => a.centerY.compareTo(b.centerY));
    return [
      for (final row in rows)
        if (row.words.isNotEmpty) row.text.join(' ')
    ].join('\n');
  }

  int get words => _rows.fold(0, (sum, row) => sum + row.words.length);
}

/// Watches frames for a steady, sharp moment to take a full photo, for the
/// handwriting reader, which reads one still picture slowly.
class LiveSteadyWatch {
  LiveSteadyWatch({this.steadyFrames = 3, this.maxMove = 0.012});
  final int steadyFrames;
  final double maxMove;
  LiveFrame? _last;
  int _steady = 0;
  double _sharpest = 0;

  /// True once the last few frames held still and were close to the
  /// sharpest seen so far.
  bool add(LiveFrame frame) {
    _sharpest = math.max(_sharpest, frame.sharpness);
    final previous = _last;
    _last = frame;
    if (previous == null || frame.lines.isEmpty) {
      _steady = 0;
      return false;
    }
    final moves = <double>[];
    for (final line in frame.lines) {
      final match = previous.lines.where((other) => LiveText.similarity(other.text, line.text) >= 0.6).firstOrNull;
      if (match != null) {
        moves.add(math.max((match.box.centerX - line.box.centerX).abs(), (match.box.centerY - line.box.centerY).abs()));
      }
    }
    moves.sort();
    final still = moves.isNotEmpty && moves[moves.length ~/ 2] <= maxMove;
    final sharp = frame.sharpness >= _sharpest * 0.8;
    _steady = still && sharp ? _steady + 1 : 0;
    return _steady >= steadyFrames;
  }
}

/// Decides when a column scan can stop by itself: the column is complete
/// and its words have not changed for [steadyFrames] reads in a row.
class LiveColumnWatch {
  LiveColumnWatch({this.steadyFrames = 10, this.minimumFrames = 20});

  /// Reads in a row with the same words (about 1.5 to 3 seconds).
  final int steadyFrames;

  /// Reads before stopping at all, so a first rough pass is not kept.
  final int minimumFrames;
  int _frames = 0, _steady = 0;
  String? _last;

  /// Whether to stop after this read of the column.
  bool add(({String text, int lines, int confirmed, bool complete})? column) {
    _frames++;
    final words = column?.text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    _steady = column != null && column.complete && words == _last ? _steady + 1 : 0;
    _last = words;
    return _frames >= minimumFrames && _steady >= steadyFrames;
  }
}
