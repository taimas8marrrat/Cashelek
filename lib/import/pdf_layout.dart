/// One character of a PDF page with its position. [top] grows downwards.
class LayoutChar {
  const LayoutChar(this.text, this.left, this.right, this.top, this.size);

  final String text;
  final double left;
  final double right;
  final double top;

  /// Height of the glyph box, a stand-in for the font size.
  final double size;
}

/// Rebuilds layout-style text lines from characters and their positions, the
/// shape that the statement parsers expect: one table row per line, columns
/// separated by three spaces, a blank line between blocks.
///
/// The boxes of the PDF engine are tight around each glyph: a comma or a
/// hyphen is tiny and sits much lower or higher than a letter. So characters
/// are never compared one by one. They are first joined into runs in the
/// order of the text (keeping its spaces), and runs are then put into lines
/// by the vertical centre of the whole run. Line breaks in the input ('\n')
/// end a run.
///
/// Block separation is relative: the most common small distance between
/// lines is the line pitch, and a distance above [blockFactor] pitches starts
/// a new block.
List<String> rebuildLayoutLines(
  List<List<LayoutChar>> pages, {
  double wordGap = 0.45,
  double columnGap = 0.7,
  double blockFactor = 2.8,
}) {
  final grouped = <List<_Line>>[];
  final allGaps = <double>[];

  for (final page in pages) {
    final runs = <_Run>[];
    for (final raw in _rawLines(page)) {
      _splitRuns(raw, runs, wordGap, columnGap);
    }
    // Tall runs define the lines, so that lone punctuation joins them.
    runs.sort((a, b) {
      var order = b.height.compareTo(a.height);
      if (order == 0) {
        order = a.top.compareTo(b.top);
      }
      return order != 0 ? order : a.left.compareTo(b.left);
    });
    final lines = <_Line>[];
    for (final run in runs) {
      _Line? best;
      for (final line in lines) {
        final distance = (line.centre - run.centre).abs();
        if (distance < 0.6 * line.height &&
            (best == null || distance < (best.centre - run.centre).abs())) {
          best = line;
        }
      }
      if (best == null) {
        lines.add(_Line(run.centre, run.height)..runs.add(run));
      } else {
        best.runs.add(run);
      }
    }
    lines.sort((a, b) => a.centre.compareTo(b.centre));
    for (var i = 1; i < lines.length; i++) {
      final gap = lines[i].centre - lines[i - 1].centre;
      if (gap > 1.5) {
        allGaps.add(gap);
      }
    }
    grouped.add(lines);
  }

  final base = _linePitch(allGaps);
  final out = <String>[];
  for (final lines in grouped) {
    double? previous;
    for (final line in lines) {
      if (previous != null && line.centre - previous > blockFactor * base) {
        out.add('');
      }
      previous = line.centre;
      line.runs.sort((a, b) => a.left.compareTo(b.left));
      final text = StringBuffer();
      double? prevRight;
      for (final run in line.runs) {
        if (prevRight != null) {
          final gap = run.left - prevRight;
          if (gap >= columnGap * line.height) {
            text.write('   ');
          } else if (gap >= 0.2 * line.height) {
            text.write(' ');
          }
        }
        text.write(run.text);
        prevRight = run.right;
      }
      out.add(text.toString());
    }
    out.add('');
  }
  return out;
}

List<List<LayoutChar>> _rawLines(List<LayoutChar> page) {
  final lines = <List<LayoutChar>>[[]];
  for (final c in page) {
    if (c.text == '\n' || c.text == '\r') {
      lines.add([]);
    } else {
      lines.last.add(c);
    }
  }
  return lines;
}

void _splitRuns(
  List<LayoutChar> raw,
  List<_Run> out,
  double wordGap,
  double columnGap,
) {
  var height = 0.0;
  for (final c in raw) {
    if (c.text.trim().isNotEmpty && c.size > height) {
      height = c.size;
    }
  }
  _Run? run;
  var space = false;
  for (final c in raw) {
    if (c.text.trim().isEmpty) {
      space = true;
      continue;
    }
    // The engine reports a hyphen at the end of a wrapped line as U+0002.
    final text = c.text == '\u0002' || c.text == '￾' ? '-' : c.text;
    final current = run;
    if (current == null ||
        c.left - current.right >= columnGap * height ||
        c.left <= current.right - 0.5 * height ||
        (c.top + c.size / 2 - current.centre).abs() > 0.8 * height) {
      run = _Run(c, text);
      out.add(run);
    } else {
      current.add(c, text, spaced: space || c.left - current.right >= wordGap * height);
    }
    space = false;
  }
}

/// Smallest gap value (rounded to half a unit) that covers at least 15% of
/// all gaps. Falls back to 10 when there is nothing to measure.
double _linePitch(List<double> gaps) {
  if (gaps.isEmpty) {
    return 10;
  }
  final counts = <double, int>{};
  for (final g in gaps) {
    final key = (g * 2).round() / 2;
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final keys = counts.keys.toList()..sort();
  for (final k in keys) {
    if (counts[k]! >= 0.15 * gaps.length) {
      return k;
    }
  }
  return keys.first;
}

class _Run {
  _Run(LayoutChar c, String first)
      : left = c.left,
        right = c.right,
        top = c.top,
        bottom = c.top + c.size {
    _text.write(first);
  }

  final double left;
  double right;
  double top;
  double bottom;
  final _text = StringBuffer();

  void add(LayoutChar c, String next, {required bool spaced}) {
    if (spaced) {
      _text.write(' ');
    }
    _text.write(next);
    if (c.right > right) {
      right = c.right;
    }
    if (c.top < top) {
      top = c.top;
    }
    if (c.top + c.size > bottom) {
      bottom = c.top + c.size;
    }
  }

  String get text => _text.toString();
  double get height => bottom - top;
  double get centre => (top + bottom) / 2;
}

class _Line {
  _Line(this.centre, this.height);

  final double centre;
  final double height;
  final List<_Run> runs = [];
}
