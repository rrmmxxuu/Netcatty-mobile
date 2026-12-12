import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

void main() {
  late Terminal terminal;
  late TerminalController controller;
  late List<String> output;
  late List<(Offset, (CellOffset, CellOffset)?)> ends;
  late int stored;

  Future<void> pump(WidgetTester tester, {bool dragsAsMouse = true}) async {
    output = <String>[];
    ends = [];
    stored = 0;
    terminal = Terminal()..onOutput = output.add;
    // As in the app: finger input reports only scrolling.
    controller = TerminalController(
      pointerInputs: const PointerInputs({PointerInput.scroll}),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(
            terminal,
            controller: controller,
            touchLongPressDragsAsMouse: dragsAsMouse,
            onTouchLongPressEnd: (position, dragged) =>
                ends.add((position, dragged)),
            onClipboardStored: () => stored++,
            hardwareKeyboardOnly: true,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Holds a finger still past the long-press delay, then drags by [drag].
  Future<void> holdAndDrag(WidgetTester tester, Offset drag) async {
    final start = tester.getCenter(find.byType(TerminalView));
    final gesture =
        await tester.startGesture(start, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 600));
    if (drag != Offset.zero) {
      // Several steps, as a finger moves.
      for (var i = 1; i <= 4; i++) {
        await gesture.moveTo(start + drag * (i / 4));
        await tester.pump(const Duration(milliseconds: 16));
      }
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Iterable<String> mouse() => output.where((e) => e.startsWith('\x1b[<'));

  // zellij: button-event tracking with SGR encoding.
  const enableDragMouse = '\x1b[?1002h\x1b[?1006h';

  testWidgets('a long press and drag is sent as a left-button mouse drag',
      (tester) async {
    await pump(tester);
    terminal.write(enableDragMouse);
    await holdAndDrag(tester, const Offset(120, 60));

    final events = mouse().toList();
    expect(events.first, matches(RegExp(r'^\x1b\[<0;\d+;\d+M$'))); // press
    expect(events.last, matches(RegExp(r'^\x1b\[<0;\d+;\d+m$'))); // release
    final motions = events.sublist(1, events.length - 1);
    expect(motions, isNotEmpty);
    expect(motions, everyElement(matches(RegExp(r'^\x1b\[<32;\d+;\d+M$'))));
    // Release where the drag ended, away from the press.
    expect(events.last.replaceAll('m', ''),
        isNot(events.first.replaceAll('M', '')));
    expect(ends.single.$2, isNotNull);
    final (from, to) = ends.single.$2!;
    expect(to.x, greaterThan(from.x));
    expect(to.y, greaterThan(from.y));
    // The program does the selecting: no local selection.
    expect(controller.selection, isNull);
  });

  testWidgets('a hold without a drag sends nothing and reports no drag',
      (tester) async {
    await pump(tester);
    terminal.write(enableDragMouse);
    await holdAndDrag(tester, Offset.zero);
    expect(mouse(), isEmpty);
    expect(ends.single.$2, isNull);
    expect(controller.selection, isNull);
  });

  testWidgets('without drag reporting the long press selects locally',
      (tester) async {
    await pump(tester);
    terminal.write('\x1b[?1000h\x1b[?1006hhello world');
    await holdAndDrag(tester, Offset.zero);
    expect(mouse(), isEmpty);
    expect(ends, isEmpty);
  });

  testWidgets('off by default', (tester) async {
    await pump(tester, dragsAsMouse: false);
    terminal.write(enableDragMouse);
    await holdAndDrag(tester, const Offset(120, 60));
    expect(mouse(), isEmpty);
    expect(ends, isEmpty);
  });

  testWidgets('the copy that follows a drag reaches the clipboard',
      (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await pump(tester);
    terminal.write(enableDragMouse);

    String osc52(String text) =>
        '\x1b]52;c;${base64.encode(utf8.encode(text))}\x07';
    // Unfocused (keyboard away) and no drag: ignored, as before.
    terminal.write(osc52('stray'));
    await tester.pump();
    expect(clipboard, isNull);

    await holdAndDrag(tester, const Offset(120, 60));
    const command = 'cd ~/bin && sudo install -m 755 mihomo.new mihomo';
    terminal.write(osc52(command));
    await tester.pump();
    expect(clipboard, command);
    expect(stored, 1);
  });
}
