# Vendored xterm2

Source: xterm2 5.2.0 (https://github.com/SoFluffyOS/xterm2, tag `5.2.0`), MIT licensed (see LICENSE).

Local change: Private Use Area glyphs wider than their cell (Nerd Font icons,
about one em against a cell of about 0.6 em) are no longer clipped in half by
the painter. Following WezTerm, such an icon spills into the next cell when
that cell is blank and is scaled down to fit otherwise; see
`lib/src/ui/glyph_fit.dart` and its use in `lib/src/ui/painter.dart`.

Local change: an opt-in `keepImeContext` flag on `TerminalView` / `CustomTextEdit`
(off by default, which keeps the upstream behaviour unchanged).

With the flag on, the hidden platform text field keeps the word being typed
instead of being reset after every key, so keyboards show stable suggestions.
Each committed update is diffed against the previous committed text and sent
as deletes plus inserted text. The field is reset only when deleting runs past
the start or after a line is submitted; resetting it elsewhere desynchronises
keyboards that keep their own copy of the text.

Local change: iOS return-key pairing in `CustomTextEdit` (iOS only). One tap
on the iOS return key is reported as `performAction(newline)` and then as an
editing update inserting `\n`. The update that follows the action has that
`\n` dropped, matched by order rather than by time, and with `keepImeContext`
the field is no longer reset in `performAction`, so the late `word\n` update
does not resend the word.

Local change: an opt-in `touchTapsAsClicks` flag on `TerminalView` (off by
default). When the running program has enabled mouse reporting, a completed
finger tap is sent as a left-button press and release at the tapped cell, so
zellij tabs and panes can be tapped. The press is not sent on touch-down, which
would leave the button held when the touch turns into a scroll or long press.

Local change: an optional `onFloatingCursor` callback on `TerminalView` and
`CustomTextEdit` forwards the software keyboard's floating-cursor gestures.
A gesture starting with the callback installed records editing updates without
forwarding text, deletes or actions, then restores the hidden field's committed
text and caret at the end. With no callback installed at start, the field uses
its usual input behavior.

Local change: an opt-in `touchLongPressDragsAsMouse` flag on `TerminalView`
(off by default). When the running program reports mouse drags (zellij, tmux
with `mouse on`), a finger long press followed by a drag is sent as a
left-button drag (press on the first move to another cell, motion per cell,
release on lift) instead of starting a local selection, so the program selects
and copies itself and its OSC 52 copy keeps wrapped rows joined. A hold without
a drag sends nothing and is reported through `onTouchLongPressEnd` with no
cells; after a drag it reports the press and release cells, so the app can
draw handles and re-send the drag to adjust the selection. OSC 52
stores within 3 s after such a drag are accepted without focus, and every
store calls `onClipboardStored`. Touches `lib/src/terminal_view.dart`,
`lib/src/ui/gesture/gesture_handler.dart` and
`lib/src/ui/gesture/gesture_detector.dart` (long-press end callback).

To upgrade: copy the new release's `lib/`, `LICENSE` and `pubspec.yaml` here and
re-apply the changes in `lib/src/terminal_view.dart` (including the
floating-cursor callback), `lib/src/ui/custom_text_edit.dart`,
`lib/src/ui/glyph_fit.dart`, `lib/src/ui/painter.dart`, and the gesture files
under `lib/src/ui/gesture/`.
