import 'dart:math' as math;

import 'package:xterm2/xterm.dart';

/// Text of [range] with the frame of the enclosing TUI pane left out.
///
/// Multiplexers and full-screen apps (zellij, tmux with borders, Claude Code's
/// input box) draw pane frames with box-drawing characters. A plain terminal
/// selection copies those characters along with the text, because to the
/// terminal they are ordinary cells.
///
/// The pane is found from the two cells the user anchored the selection on:
/// the nearest column on each side made of box-drawing characters on every
/// selected row is taken as that side's border. Each row is then cut to the
/// columns between the borders, and rows where a border column holds a corner
/// or junction (the frame's top or bottom edge, including zellij's title bar)
/// are dropped.
///
/// With [unwrap], rows the app wrapped are joined again ([unwrapSoftWraps]).
///
/// Returns null when neither border is found, so the caller can fall back to
/// the regular [Buffer.getText].
String? paneAwareSelectionText(
  Buffer buffer,
  BufferRange range, {
  bool unwrap = false,
}) {
  final selection = range.normalized;
  final width = buffer.viewWidth;
  final top = math.max(selection.begin.y, 0);
  final bottom = math.min(selection.end.y, buffer.lines.length - 1);
  if (width <= 0 || top > bottom) return null;

  int codePoint(int row, int column) {
    final line = buffer.lines[row];
    if (column < 0 || column >= line.length) return 0;
    return line.getCodePoint(column);
  }

  bool isBorderColumn(int column) {
    var vertical = false;
    for (var row = top; row <= bottom; row++) {
      final char = codePoint(row, column);
      if (!_isBoxDrawing(char)) return false;
      if (_isVertical(char)) vertical = true;
    }
    return vertical;
  }

  // The last selected cell is end.x - 1: segment ends are exclusive.
  final firstX = selection.begin.x.clamp(0, width - 1);
  final lastX = (selection.end.x - 1).clamp(0, width - 1);
  final low = math.min(firstX, lastX);
  final high = math.max(firstX, lastX);

  int? left;
  for (var column = low; column >= 0; column--) {
    if (isBorderColumn(column)) {
      left = column;
      break;
    }
  }
  int? right;
  for (var column = math.max(high, (left ?? -1) + 1);
      column < width;
      column++) {
    if (isBorderColumn(column)) {
      right = column;
      break;
    }
  }
  if (left == null && right == null) return null;

  final contentStart = (left ?? -1) + 1;
  final contentEnd = right ?? width;
  final rows = <String>[];
  for (final segment in selection.toSegments()) {
    final row = segment.line;
    if (row < top || row > bottom) continue;
    final frameRow = (left != null && !_isVertical(codePoint(row, left))) ||
        (right != null && !_isVertical(codePoint(row, right)));
    if (frameRow) continue;
    final from = math.max(segment.start ?? 0, contentStart);
    final to = math.min(segment.end ?? width, contentEnd);
    rows.add(
      from < to ? buffer.lines[row].getText(from, to).trimRight() : '',
    );
  }
  final text = rows.join('\n');
  return unwrap
      ? unwrapSoftWraps(text, width: contentEnd - contentStart)
      : text;
}

/// Unicode block "Box Drawing", U+2500–U+257F.
bool _isBoxDrawing(int char) => char >= 0x2500 && char <= 0x257f;

/// Plain vertical strokes, the only characters a border column holds on a
/// content row. Corners, tees and horizontals mark a frame edge instead.
bool _isVertical(int char) => const {
      0x2502, // │
      0x2503, // ┃
      0x2551, // ║
      0x2506, // ┆
      0x2507, // ┇
      0x250a, // ┊
      0x250b, // ┋
      0x254e, // ╎
      0x254f, // ╏
      0x2575, // ╵
      0x2577, // ╷
      0x2579, // ╹
      0x257b, // ╻
    }.contains(char);

/// Text of the framed pane that contains [point], without its frame.
///
/// Used by the full-screen copy sheet: in zellij (or any TUI that draws pane
/// frames) the user wants the pane they pressed, not the whole screen with
/// every border.
///
/// A pane side is a column of plain vertical strokes running through [point]'s
/// row, at least [minPaneRows] rows tall, and closed at both ends by a corner
/// or junction (or the screen edge). Requiring a closed, tall run skips the
/// short verticals of tables and inline boxes inside the pane. The right side
/// must span the same rows as the left one.
///
/// With [unwrap], rows the app wrapped are joined again ([unwrapSoftWraps]).
///
/// Returns null when no such frame surrounds [point].
String? paneTextAt(
  Buffer buffer,
  CellOffset point, {
  int minPaneRows = 3,
  bool unwrap = false,
}) {
  final width = buffer.viewWidth;
  final height = buffer.lines.length;
  if (width <= 0 || point.y < 0 || point.y >= height) return null;
  final y = point.y;
  final x = point.x.clamp(0, width - 1);

  int codePoint(int row, int column) {
    final line = buffer.lines[row];
    if (column < 0 || column >= line.length) return 0;
    return line.getCodePoint(column);
  }

  bool closes(int row, int column) =>
      row < 0 ||
      row >= height ||
      (_isBoxDrawing(codePoint(row, column)) &&
          !_isVertical(codePoint(row, column)));

  /// Rows [top, bottom] of the closed vertical run through row [y], or null.
  (int, int)? run(int column) {
    if (!_isVertical(codePoint(y, column))) return null;
    var top = y;
    while (top > 0 && _isVertical(codePoint(top - 1, column))) {
      top--;
    }
    var bottom = y;
    while (bottom < height - 1 && _isVertical(codePoint(bottom + 1, column))) {
      bottom++;
    }
    if (bottom - top + 1 < minPaneRows) return null;
    if (!closes(top - 1, column) || !closes(bottom + 1, column)) return null;
    return (top, bottom);
  }

  int? left;
  (int, int)? rows;
  for (var column = x - 1; column >= 0; column--) {
    final found = run(column);
    if (found != null) {
      left = column;
      rows = found;
      break;
    }
  }
  int? right;
  for (var column = x + 1; column < width; column++) {
    final found = run(column);
    if (found != null && (rows == null || found == rows)) {
      right = column;
      rows = found;
      break;
    }
  }
  if (rows == null) return null;

  final from = (left ?? -1) + 1;
  final to = right ?? width;
  final lines = <String>[
    for (var row = rows.$1; row <= rows.$2; row++)
      buffer.lines[row].getText(from, to).trimRight(),
  ];
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  final text = lines.join('\n');
  return unwrap ? unwrapSoftWraps(text, width: to - from) : text;
}

/// Joins rows that a full-screen app wrapped to fit the pane.
///
/// Inside zellij (and in TUIs such as Claude Code that wrap their own text)
/// the terminal never learns which line breaks are soft: every wrapped row is
/// a separate line, so copied commands came out cut into pieces and pasting
/// them ran each piece on its own.
///
/// A break is treated as a wrap when the row could not have held more:
/// - the row reaches the right edge ([width]), a hard wrap mid-word: the next
///   row is appended without a space;
/// - or the next row's first word would not have fitted after it on the row,
///   a word wrap: the rows are joined with one space.
///
/// Word wraps are measured against the pane width less [_wrapMargin]
/// columns, since apps such as Claude Code keep a margin and wrap short of the
/// pane edge. A break next to a shorter row is kept, so short output such as
/// `ls` stays one entry per row. Leading indentation of the
/// continuation row is dropped. Empty rows, rows of box-drawing characters
/// (rules, frames) and rows that start a list item or a prompt keep their
/// breaks.
String unwrapSoftWraps(String text, {required int width}) {
  final lines = text.split('\n');
  if (lines.length < 2) return text;
  final wrapWidth = math.max(width - _wrapMargin, width ~/ 2);

  bool isRule(String line) {
    final trimmed = line.trim();
    return trimmed.isEmpty ||
        trimmed.runes.every((c) => _isBoxDrawing(c) || c == 0x20);
  }

  final out = StringBuffer(lines.first);
  var current = lines.first.trimRight();
  for (var i = 1; i < lines.length; i++) {
    final next = lines[i];
    final body = next.trimLeft();
    var joined = false;
    if (!isRule(current) && !isRule(next) && !_startsItem.hasMatch(body)) {
      final used = current.runes.length;
      final firstWord = body.split(' ').first.runes.length;
      if (used >= width) {
        out.write(body);
        joined = true;
      } else if (used + 1 + firstWord > wrapWidth) {
        out.write(' ');
        out.write(body);
        joined = true;
      }
    }
    if (joined) {
      current = body.trimRight();
    } else {
      out.write('\n');
      out.write(next);
      current = next.trimRight();
    }
  }
  return out.toString();
}

/// A row starting a list item, an app's message marker or a prompt.
final _startsItem = RegExp(r'^([-*+•·⏺⎿●○◦▪$#>❯»]\s|\d{1,3}[.)]\s)');

/// Columns an app may leave free at the right edge when it wraps its text.
const _wrapMargin = 6;
