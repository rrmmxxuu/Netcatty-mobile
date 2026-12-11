import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcatty_mobile/presentation/widgets/terminal_arrow_joystick.dart';
// ignore: implementation_imports
import 'package:xterm2/src/ui/custom_text_edit.dart';
import 'package:xterm2/xterm.dart';

void main() {
  group('arrow joystick mapping', () {
    test('dead zone has no direction or interval', () {
      expect(
        ArrowJoystickMapping.resolve(const Offset(11, 0), ArrowDirection.right),
        (direction: null, interval: null),
      );
      expect(
        ArrowJoystickMapping.resolve(const Offset(13, 0), null).direction,
        ArrowDirection.right,
      );
    });

    test('the dominant axis selects one of the four arrows', () {
      const cases = [
        (Offset(5, -50), ArrowDirection.up),
        (Offset(-5, 50), ArrowDirection.down),
        (Offset(-50, -5), ArrowDirection.left),
        (Offset(50, 5), ArrowDirection.right),
      ];
      for (final (offset, direction) in cases) {
        expect(
          ArrowJoystickMapping.resolve(offset, null).direction,
          direction,
        );
      }
    });

    test('switching axes requires a lead greater than 1.25', () {
      expect(
        ArrowJoystickMapping.resolve(
          const Offset(50, 55),
          ArrowDirection.right,
        ).direction,
        ArrowDirection.right,
      );
      expect(
        ArrowJoystickMapping.resolve(
          const Offset(50, 62.5),
          ArrowDirection.right,
        ).direction,
        ArrowDirection.right,
      );
      expect(
        ArrowJoystickMapping.resolve(
          const Offset(50, 70),
          ArrowDirection.right,
        ).direction,
        ArrowDirection.down,
      );
      expect(
        ArrowJoystickMapping.resolve(
          const Offset(55, 50),
          ArrowDirection.down,
        ).direction,
        ArrowDirection.down,
      );
    });

    test('repeat interval falls geometrically from 1 s and caps at 30 ms', () {
      int interval(double distance) =>
          ArrowJoystickMapping.resolve(Offset(distance, 0), null)
              .interval!
              .inMilliseconds;

      final samples = [12.0, 30.0, 56.0, 75.0, 100.0].map(interval).toList();
      expect(samples.first, 1000);
      expect(interval(30), 488);
      expect(interval(56), 173);
      expect(samples.last, 30);
      expect(interval(200), 30);
      for (var i = 1; i < samples.length; i++) {
        expect(samples[i], lessThan(samples[i - 1]));
      }
    });
  });

  testWidgets('entering a direction sends immediately and repeats on time',
      (tester) async {
    final sent = <ArrowDirection>[];
    final controller = ArrowJoystickController(onArrow: sent.add);
    addTearDown(controller.dispose);

    controller.start();
    expect(controller.active, isTrue);
    expect(sent, isEmpty);

    controller.update(const Offset(0, -100));
    expect(sent, [ArrowDirection.up]);
    await tester.pump(const Duration(milliseconds: 95));
    expect(sent, List.filled(4, ArrowDirection.up));

    controller.end();
    expect(controller.active, isFalse);
    expect(controller.direction, isNull);
    expect(controller.offset, Offset.zero);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(4));
  });

  testWidgets('pulling further shortens a pending delay at once',
      (tester) async {
    final sent = <ArrowDirection>[];
    final controller = ArrowJoystickController(onArrow: sent.add);
    addTearDown(controller.dispose);

    // Slowest speed: one key now, the next one a second later.
    controller.start();
    controller.update(const Offset(12, 0));
    expect(sent, [ArrowDirection.right]);
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent, hasLength(1));

    // Full speed: the pending 1 s delay restarts at 30 ms.
    controller.update(const Offset(100, 0));
    await tester.pump(const Duration(milliseconds: 29));
    expect(sent, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, hasLength(2));
    await tester.pump(const Duration(milliseconds: 30));
    expect(sent, hasLength(3));

    // Pulling back never postpones the tick already scheduled at 30 ms;
    // the slower interval applies from the next key on.
    controller.update(const Offset(12, 0));
    await tester.pump(const Duration(milliseconds: 30));
    expect(sent, hasLength(4));
    await tester.pump(const Duration(milliseconds: 999));
    expect(sent, hasLength(4));
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, List.filled(5, ArrowDirection.right));

    // A small change in distance keeps the pending delay.
    controller.update(const Offset(14, 0));
    await tester.pump(const Duration(milliseconds: 500));
    expect(sent, hasLength(5));
    controller.end();
  });

  testWidgets('switching, the dead zone and cancel clear previous repeats',
      (tester) async {
    final sent = <ArrowDirection>[];
    final controller = ArrowJoystickController(onArrow: sent.add);
    addTearDown(controller.dispose);

    controller.start();
    controller.update(const Offset(100, 0));
    await tester.pump(const Duration(milliseconds: 29));
    controller.update(const Offset(0, 100));
    expect(sent, [ArrowDirection.right, ArrowDirection.down]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, hasLength(2));

    controller.update(const Offset(0, 11));
    expect(controller.direction, isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(2));

    controller.update(const Offset(-100, 0));
    expect(sent.last, ArrowDirection.left);
    expect(sent, hasLength(3));
    controller.cancel();
    controller.update(const Offset(-200, 0));
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(3));
    expect(controller.active, isFalse);
  });

  for (final keepImeContext in [false, true]) {
    testWidgets(
      'floating cursor sends arrows and suppresses IME edits '
      '(keepImeContext=$keepImeContext)',
      (tester) async {
        final output = <String>[];
        final terminal = Terminal()..onOutput = output.add;
        addTearDown(terminal.dispose);
        final controller = ArrowJoystickController(onArrow: (direction) {
          expectSync(direction, ArrowDirection.up);
          terminal.keyInput(TerminalKey.arrowUp);
        });
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TerminalView(
                terminal,
                autofocus: true,
                deleteDetection: true,
                keepImeContext: keepImeContext,
                onFloatingCursor: (point) {
                  switch (point.state) {
                    case FloatingCursorDragState.Start:
                      controller.start();
                    case FloatingCursorDragState.Update:
                      controller.update(point.offset!);
                    case FloatingCursorDragState.End:
                      controller.end();
                  }
                },
              ),
            ),
          ),
        );
        await tester.pump();
        final field = tester.state<CustomTextEditState>(
          find.byType(CustomTextEdit),
        );
        expect(field.hasInputConnection, isTrue);

        TextEditingValue edit(String text) => TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            );
        field.updateEditingValue(edit('  word'));
        field.performAction(TextInputAction.newline);
        expect(output, ['word', '\r']);
        output.clear();

        final baseline = keepImeContext ? '  word' : '  ';
        field.updateFloatingCursor(
          RawFloatingCursorPoint(state: FloatingCursorDragState.Start),
        );
        field.updateFloatingCursor(RawFloatingCursorPoint(
          state: FloatingCursorDragState.Update,
          offset: const Offset(0, -100),
        ));
        field.updateEditingValue(edit('$baseline\n')); // Pending return echo.
        field.updateFloatingCursor(RawFloatingCursorPoint(
          state: FloatingCursorDragState.Update,
          offset: const Offset(0, -120),
        ));
        field.updateEditingValue(edit(' ')); // Would delete the sentinel.
        field.updateEditingValue(edit('  ignored'));
        field.performAction(TextInputAction.newline);
        field.updateFloatingCursor(RawFloatingCursorPoint(
          state: FloatingCursorDragState.Update,
          offset: const Offset(0, -130),
        ));
        final altered = edit('  ignored').copyWith(
          composing: const TextRange(start: 2, end: 9),
        );
        field.updateEditingValue(altered);
        expect(field.currentTextEditingValue, altered);
        expect(output, ['\x1b[A']);

        terminal.write('\x1b[?1h');
        await tester.pump(const Duration(milliseconds: 30));
        expect(output, ['\x1b[A', '\x1bOA']);

        field.updateFloatingCursor(
          RawFloatingCursorPoint(state: FloatingCursorDragState.End),
        );
        expect(field.currentTextEditingValue, edit(baseline));
        await tester.pump(const Duration(seconds: 1));
        expect(output, ['\x1b[A', '\x1bOA']);

        // A real newline entered as text after End has no pending action.
        field.updateEditingValue(edit('$baseline\n'));
        field.updateEditingValue(edit('  x'));
        expect(output, ['\x1b[A', '\x1bOA', '\n', 'x']);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
