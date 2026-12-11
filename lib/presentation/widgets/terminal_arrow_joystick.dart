import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass.dart';

enum ArrowDirection { up, down, left, right }

abstract final class ArrowJoystickMapping {
  // Ignore the small offsets that occur while the finger is nearly still.
  static const deadZone = 12.0;

  // Require a clear lead before switching axes near a diagonal.
  static const axisSwitchRatio = 1.25;

  // A comfortable thumb drag reaches full speed without using the whole pad.
  static const fullSpeedDistance = 100.0;

  // One step per second at the dead-zone edge, like Termius, so a short drag
  // moves exactly one cell.
  static const slowIntervalMs = 1000;

  // Cap the repeat rate even when the finger keeps moving away.
  static const fastIntervalMs = 30;

  /// How far past the dead zone [offset] is, from 0 (edge) to 1 (full speed).
  static double speedOf(Offset offset) =>
      ((offset.distance - deadZone) / (fullSpeedDistance - deadZone))
          .clamp(0.0, 1.0);

  static ({ArrowDirection? direction, Duration? interval}) resolve(
    Offset offset,
    ArrowDirection? current,
  ) {
    final distance = offset.distance;
    if (distance < deadZone) return (direction: null, interval: null);

    final x = offset.dx.abs();
    final y = offset.dy.abs();
    final horizontal = switch (current) {
      ArrowDirection.left || ArrowDirection.right => y <= x * axisSwitchRatio,
      ArrowDirection.up || ArrowDirection.down => x > y * axisSwitchRatio,
      null => x >= y,
    };
    final direction = horizontal
        ? (offset.dx < 0 ? ArrowDirection.left : ArrowDirection.right)
        : (offset.dy < 0 ? ArrowDirection.up : ArrowDirection.down);
    final t = speedOf(offset);
    // Geometric interpolation: each equal step of distance multiplies the
    // rate by the same factor, which feels even across the whole range
    // (a linear or quadratic ramp from 1 s stays sluggish for most of it).
    final intervalMs =
        slowIntervalMs * math.pow(fastIntervalMs / slowIntervalMs, t);
    return (
      direction: direction,
      interval: Duration(milliseconds: intervalMs.round()),
    );
  }
}

class ArrowJoystickController extends ChangeNotifier {
  ArrowJoystickController({required this.onArrow});

  final void Function(ArrowDirection) onArrow;
  Timer? _repeatTimer;
  Duration? _interval;

  /// Delay of the pending repeat timer.
  Duration? _scheduled;

  // A pending delay is restarted when the new interval is under 2/3 of it.
  static const _rescheduleRatio = 1.5;

  bool _active = false;
  bool get active => _active;

  Offset _offset = Offset.zero;
  Offset get offset => _offset;

  ArrowDirection? _direction;
  ArrowDirection? get direction => _direction;

  /// Normalised repeat speed of the active direction (0 slowest, 1 fastest).
  double get speed =>
      _direction == null ? 0 : ArrowJoystickMapping.speedOf(_offset);

  /// The current repeat interval, or null while no direction is active.
  Duration? get interval => _direction == null ? null : _interval;

  /// Counts sent arrows so the overlay can pulse once per key.
  int _sends = 0;
  int get sends => _sends;

  void start() {
    if (_active) return;
    _active = true;
    unawaited(HapticFeedback.lightImpact());
    notifyListeners();
  }

  void update(Offset offset) {
    if (!_active || offset == _offset) return;
    _offset = offset;
    final next = ArrowJoystickMapping.resolve(offset, _direction);
    _interval = next.interval;
    if (next.direction != _direction) {
      _stopRepeat();
      _direction = next.direction;
      if (_direction != null) _sendAndRepeat();
    } else if (_direction != null &&
        _scheduled != null &&
        _interval! * _rescheduleRatio < _scheduled!) {
      // Pulled much further while a long delay is pending (up to 1 s at the
      // slowest speed): restart it at the new speed instead of waiting.
      _stopRepeat();
      _schedule(_direction!);
    }
    notifyListeners();
  }

  void _sendAndRepeat() {
    final direction = _direction;
    if (direction == null) return;
    onArrow(direction);
    _sends++;
    // Every key gets a tap, so the rate can be felt as well as seen.
    unawaited(HapticFeedback.mediumImpact());
    // Drag updates notify on their own; a timer tick has to notify here.
    if (_repeatTimer == null && _active) notifyListeners();
    if (_direction == direction && _repeatTimer == null) _schedule(direction);
  }

  /// Schedules the next key with the current interval. Later drag updates
  /// only shorten a pending delay (see [update]); they never postpone it.
  void _schedule(ArrowDirection direction) {
    _scheduled = _interval!;
    _repeatTimer = Timer(_scheduled!, () {
      _repeatTimer = null;
      _scheduled = null;
      _sendAndRepeat();
    });
  }

  void _stopRepeat() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
    _scheduled = null;
  }

  void end() => cancel();

  void cancel() {
    if (!_active) return;
    _reset();
    notifyListeners();
  }

  void _reset() {
    _stopRepeat();
    _active = false;
    _offset = Offset.zero;
    _direction = null;
    _interval = null;
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }
}

/// The joystick's visual state: a small glass panel with four arrows, shown
/// while the space-bar trackpad gesture is active.
///
/// The active arrow takes the theme's primary colour; its glyph shows the
/// repeat speed (one arrow, two chevrons, three chevrons), grows with speed,
/// and pulses once per sent key, so the pulse rate is the repeat rate.
class ArrowJoystickOverlay extends StatelessWidget {
  const ArrowJoystickOverlay({
    super.key,
    required this.controller,
    this.top = 10,
    this.right = 10,
  });

  final ArrowJoystickController controller;

  /// Distance from the pane's top-right corner, so the panel can sit below
  /// other top-right controls.
  final double top;
  final double right;

  static const panelSize = 72.0;
  static const _slot = 22.0;
  static const _appear = Duration(milliseconds: 120);

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: EdgeInsets.only(top: top, right: right),
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final active = controller.active;
                return AnimatedOpacity(
                  opacity: active ? 1 : 0,
                  duration: _appear,
                  curve: Curves.easeOut,
                  child: AnimatedScale(
                    scale: active ? 1 : 0.9,
                    duration: _appear,
                    curve: Curves.easeOutBack,
                    child: GlassSurface(
                      blur: true,
                      borderRadius: const BorderRadius.all(Radius.circular(16)),
                      child: SizedBox.square(
                        dimension: panelSize,
                        child: Stack(
                          children: [
                            for (final direction in ArrowDirection.values)
                              Align(
                                alignment: _alignment(direction),
                                child: Padding(
                                  padding: const EdgeInsets.all(7),
                                  child: SizedBox.square(
                                    dimension: _slot,
                                    child: _ArrowSlot(
                                      direction: direction,
                                      activeDirection: controller.direction,
                                      speed: controller.speed,
                                      interval: controller.interval,
                                      sends: controller.sends,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static Alignment _alignment(ArrowDirection direction) => switch (direction) {
        ArrowDirection.up => Alignment.topCenter,
        ArrowDirection.down => Alignment.bottomCenter,
        ArrowDirection.left => Alignment.centerLeft,
        ArrowDirection.right => Alignment.centerRight,
      };
}

/// One arrow of the panel: colour, speed glyph, speed scale and send pulse.
class _ArrowSlot extends StatefulWidget {
  const _ArrowSlot({
    required this.direction,
    required this.activeDirection,
    required this.speed,
    required this.interval,
    required this.sends,
  });

  final ArrowDirection direction;
  final ArrowDirection? activeDirection;
  final double speed;
  final Duration? interval;
  final int sends;

  bool get isActive => activeDirection == direction;

  @override
  State<_ArrowSlot> createState() => _ArrowSlotState();
}

class _ArrowSlotState extends State<_ArrowSlot>
    with SingleTickerProviderStateMixin {
  // Speed thresholds for the glyph: one arrow, two chevrons, three chevrons.
  static const _doubleAt = 0.4;
  static const _tripleAt = 0.8;

  // The fastest arrow is drawn this much larger than the slowest.
  static const _maxSpeedGrowth = 0.25;

  // Peak extra scale of the per-key pulse.
  static const _pulseGrowth = 0.22;

  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  );

  @override
  void didUpdateWidget(covariant _ArrowSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && widget.sends != oldWidget.sends) {
      // Finish each pulse before the next key, so fast repeats still read as
      // separate beats instead of a blur.
      final interval = widget.interval;
      final ms = interval == null
          ? 140
          : (interval.inMilliseconds * 0.85).clamp(24, 140).round();
      _pulse.duration = Duration(milliseconds: ms);
      _pulse.forward(from: 0);
    } else if (!widget.isActive && oldWidget.isActive) {
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  int get _level {
    if (!widget.isActive) return 0;
    if (widget.speed >= _tripleAt) return 2;
    if (widget.speed >= _doubleAt) return 1;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.isActive
        ? scheme.primary
        : widget.activeDirection == null
            ? scheme.onSurface.withValues(alpha: 0.9)
            : scheme.onSurface.withValues(alpha: 0.32);
    final level = _level;
    return TweenAnimationBuilder<double>(
      tween: Tween(
        end: widget.isActive ? 1 + _maxSpeedGrowth * widget.speed : 1,
      ),
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      builder: (context, speedScale, child) => AnimatedBuilder(
        animation: _pulse,
        builder: (context, child) {
          final beat = math.sin(math.pi * _pulse.value);
          return Transform.scale(
            scale: speedScale * (1 + _pulseGrowth * beat),
            child: child,
          );
        },
        child: child,
      ),
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: const Duration(milliseconds: 120),
        builder: (context, color, _) => AnimatedSwitcher(
          duration: const Duration(milliseconds: 140),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween(begin: 0.6, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: RotatedBox(
            key: ValueKey(level),
            quarterTurns: switch (widget.direction) {
              ArrowDirection.up => 0,
              ArrowDirection.right => 1,
              ArrowDirection.down => 2,
              ArrowDirection.left => 3,
            },
            child: CustomPaint(
              size: Size.infinite,
              painter: _SpeedGlyphPainter(level: level, color: color!),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws an upward glyph: an arrow (level 0), two chevrons (1) or three (2).
class _SpeedGlyphPainter extends CustomPainter {
  const _SpeedGlyphPainter({required this.level, required this.color});

  final int level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final cx = size.width / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void chevron(double y, double half, double drop) {
      canvas.drawPath(
        Path()
          ..moveTo(cx - half, y + drop)
          ..lineTo(cx, y)
          ..lineTo(cx + half, y + drop),
        paint,
      );
    }

    switch (level) {
      case 0:
        canvas.drawLine(Offset(cx, s * 0.2), Offset(cx, s * 0.82), paint);
        chevron(s * 0.2, s * 0.27, s * 0.27);
      case 1:
        chevron(s * 0.26, s * 0.27, s * 0.22);
        chevron(s * 0.52, s * 0.27, s * 0.22);
      default:
        chevron(s * 0.14, s * 0.27, s * 0.2);
        chevron(s * 0.38, s * 0.27, s * 0.2);
        chevron(s * 0.62, s * 0.27, s * 0.2);
    }
  }

  @override
  bool shouldRepaint(_SpeedGlyphPainter oldDelegate) =>
      oldDelegate.level != level || oldDelegate.color != color;
}
