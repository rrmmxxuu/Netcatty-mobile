import 'package:flutter_test/flutter_test.dart';
import 'package:netcatty_mobile/infrastructure/ssh/pane_aware_selection.dart';
import 'package:xterm2/xterm.dart';

/// Writes [rows] to a terminal exactly as given, one row per screen line.
Terminal screen(List<String> rows, {int width = 40}) {
  final terminal = Terminal()..resize(width, rows.length + 2);
  for (var i = 0; i < rows.length; i++) {
    terminal.write('\x1b[${i + 1};1H${rows[i]}');
  }
  return terminal;
}

String? copy(Terminal terminal, CellOffset begin, CellOffset end) =>
    paneAwareSelectionText(terminal.buffer, BufferRangeLine(begin, end));

void main() {
  // Two zellij panes side by side, rounded frames with titles.
  final zellij = [
    '╭ Pane #1 ─────────╮╭ claude ──────────╮',
    '│\$ ls             ││> hello world     │',
    '│a.txt  b.txt     ││  second line     │',
    '│\$ echo 你好      ││                  │',
    '╰──────────────────╯╰──────────────────╯',
  ];

  test('copies the right pane without its frame or the left pane', () {
    final terminal = screen(zellij);
    // From "hello" on row 1 to the end of "second line" on row 2.
    expect(
      copy(terminal, const CellOffset(22, 1), const CellOffset(33, 2)),
      'hello world\n  second line',
    );
  });

  test('drops frame rows when the selection covers the whole pane', () {
    final terminal = screen(zellij);
    expect(
      copy(terminal, const CellOffset(2, 0), const CellOffset(10, 4)),
      '\$ ls\na.txt  b.txt\n\$ echo 你好',
    );
  });

  test('a single-row selection is cut at the pane border', () {
    final terminal = screen(zellij);
    expect(
      // Ends on the border cell, as a drag to the pane's right edge does.
      copy(terminal, const CellOffset(1, 2), const CellOffset(19, 2)),
      'a.txt  b.txt',
    );
  });

  test('a selection starting on the border itself excludes it', () {
    final terminal = screen(zellij);
    expect(
      copy(terminal, const CellOffset(0, 1), const CellOffset(9, 2)),
      '\$ ls\na.txt  b',
    );
  });

  test('a table column inside the selection is kept', () {
    final terminal = screen([
      '│ name │ size │',
      '│ a    │ 1    │',
    ]);
    // The selection spans both table cells, so only the outer frame is cut.
    expect(
      copy(terminal, const CellOffset(2, 0), const CellOffset(12, 1)),
      'name │ size\n a    │ 1',
    );
  });

  test('returns null without any border so the caller falls back', () {
    final terminal = screen(['plain output', 'more output']);
    expect(
      copy(terminal, const CellOffset(0, 0), const CellOffset(5, 1)),
      isNull,
    );
  });

  test('a lone box character on one row is not a border', () {
    final terminal = screen(['a │ b', 'c   d']);
    expect(
      copy(terminal, const CellOffset(0, 0), const CellOffset(5, 1)),
      isNull,
    );
  });

  group('paneTextAt', () {
    final claude = [
      '╭ Pane #1 ─────────╮╭ claude ──────────╮',
      '│\$ ls             ││> hello world     │',
      '│a.txt  b.txt     ││ ┌────┬───┐       │',
      '│                 ││ │ ab │ 1 │       │',
      '│\$ echo 你好      ││ └────┴───┘       │',
      '│                 ││                  │',
      '╰──────────────────╯╰──────────────────╯',
    ];

    test('returns the pressed pane without frame or neighbour', () {
      final terminal = screen(claude);
      expect(
        paneTextAt(terminal.buffer, const CellOffset(5, 2)),
        '\$ ls\na.txt  b.txt\n\n\$ echo 你好',
      );
    });

    test('a press inside a table still yields the whole pane', () {
      final terminal = screen(claude);
      expect(
        paneTextAt(terminal.buffer, const CellOffset(23, 3)),
        '> hello world\n ┌────┬───┐\n │ ab │ 1 │\n └────┴───┘',
      );
    });

    test('returns null on an unframed screen', () {
      final terminal = screen(['plain', 'output', 'here', 'more']);
      expect(paneTextAt(terminal.buffer, const CellOffset(1, 1)), isNull);
    });
  });

  group('unwrapSoftWraps', () {
    test('rejoins a command an app word-wrapped across rows', () {
      // As Claude Code in a zellij pane on a phone showed it (2026-12-12).
      const wrapped = '  cd ~/Projects/clash-for-linux/runtime/bin && sudo\n'
          '  install -m 755\n'
          '  mihomo-smartlite-v1.19.34.08-dev-61532950 mihomo.new\n'
          '  && sudo mv mihomo.new mihomo && sudo systemctl';
      expect(
        unwrapSoftWraps(wrapped, width: 56),
        '  cd ~/Projects/clash-for-linux/runtime/bin && sudo install -m 755 '
        'mihomo-smartlite-v1.19.34.08-dev-61532950 mihomo.new && sudo mv '
        'mihomo.new mihomo && sudo systemctl',
      );
    });

    test('a row filling the pane joins mid-word', () {
      expect(
        unwrapSoftWraps('https://example.com/ab\ncdef', width: 22),
        'https://example.com/abcdef',
      );
    });

    test('keeps breaks whose next word would have fitted', () {
      const text = 'total 8\n'
          'drwxr-xr-x  2 user staff  64 Dec 12 a-long-directory\n'
          'file.txt';
      expect(unwrapSoftWraps(text, width: 80), text);
    });

    test('keeps blank rows, rules and list items', () {
      const text = 'a fairly long line of text that wraps here\n'
          '\n'
          '- a list item that is long enough to be wide\n'
          '- next item\n'
          '──────────────────────────────────────────';
      expect(unwrapSoftWraps(text, width: 60), text);
    });
  });
}
