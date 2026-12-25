import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class SmoothScroll extends ScrollController {
  SmoothScroll({this.speed = 2.6, this.ctrlZooms = false});

  /// True while a wheel scroll is gliding (and a moment after).
  static bool wheeling = false;
  static Timer? _wheelEnd;
  static void _wheel() {
    wheeling = true;
    _wheelEnd?.cancel();
    _wheelEnd = Timer(const Duration(milliseconds: 350), () => wheeling = false);
  }

  final double speed;

  /// Ctrl+wheel is used for something else (such as cover size).
  final bool ctrlZooms;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _SmoothPosition(this, physics: physics, context: context, oldPosition: oldPosition, debugLabel: debugLabel);
}

class _SmoothPosition extends ScrollPositionWithSingleContext {
  _SmoothPosition(this.owner, {required super.physics, required super.context, super.oldPosition, super.debugLabel});
  final SmoothScroll owner;
  Ticker? _ticker;
  double _goal = 0, _x = 0, _v = 0;
  Duration _last = Duration.zero;
  bool _gliding = false;
  DateTime _lastNotch = DateTime(0);
  int _streak = 0;

  @override
  void pointerScroll(double delta) {
    if (delta == 0) return;
    if (owner.ctrlZooms && HardwareKeyboard.instance.isControlPressed) return;
    if (!hasContentDimensions) return;
    SmoothScroll._wheel();
    // Turning the wheel quickly goes further with each notch (up to 3 times).
    final now = DateTime.now();
    _streak = now.difference(_lastNotch) < const Duration(milliseconds: 140) ? _streak + 1 : 0;
    _lastNotch = now;
    final boost = 1 + math.min(_streak, 8) * 0.25;
    if (!_gliding) {
      _x = pixels;
      _v = 0;
      _goal = pixels;
    } else if ((delta > 0) != (_goal > _x)) {
      // Turning the other way: from where it is now, at rest.
      _goal = _x;
      _v = 0;
    }
    _goal = (_goal + delta * owner.speed * boost).clamp(minScrollExtent, maxScrollExtent);
    if ((_goal - _x).abs() < 0.5) return;
    _ticker ??= context.vsync.createTicker(_tick);
    if (!_ticker!.isActive) {
      _last = Duration.zero;
      _gliding = true;
      _ticker!.start();
    }
  }

  // A critically damped spring pulls the list toward where it's heading: it
  // speeds up smoothly from rest (no sudden lurch at the start of a notch),
  // keeps its speed when more notches come, and settles without overshooting.
  static const _w = 24.0; // how stiff: about 90% of the way in 0.16 s
  void _tick(Duration now) {
    // Something else took over (a drag, the scrollbar, a jump).
    if (!_gliding || activity is! IdleScrollActivity || !hasContentDimensions) return _stop();
    final dt = (_last == Duration.zero ? 16.0 : (now - _last).inMicroseconds / 1000.0).clamp(1.0, 50.0) / 1000.0;
    _last = now;
    final goal = _goal.clamp(minScrollExtent, maxScrollExtent);
    final steps = (dt / 0.004).ceil();
    final h = dt / steps;
    for (var i = 0; i < steps; i++) {
      final a = _w * _w * (goal - _x) - 2 * _w * _v;
      _v += a * h;
      _x += _v * h;
    }
    if (_x <= minScrollExtent || _x >= maxScrollExtent) {
      _x = _x.clamp(minScrollExtent, maxScrollExtent);
      _v = 0;
    }
    SmoothScroll._wheel();
    if ((goal - _x).abs() < 0.5 && _v.abs() < 8) {
      jumpTo(_snap(goal));
      return _stop();
    }
    // Each step lands on a whole screen pixel, so pictures don't shimmer.
    jumpTo(_snap(_x));
  }

  double get _dpr => WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;
  double _snap(double v) => (v * _dpr).roundToDouble() / _dpr;

  void _stop() {
    _gliding = false;
    _v = 0;
    _ticker?.stop();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }
}

/// Gives a scrollable its own [SmoothScroll] (kept across rebuilds).
class Smooth extends StatefulWidget {
  const Smooth({super.key, required this.builder, this.speed = 2.6});
  final Widget Function(ScrollController controller) builder;
  final double speed;
  @override
  State<Smooth> createState() => _SmoothState();
}

class _SmoothState extends State<Smooth> {
  late final SmoothScroll c = SmoothScroll(speed: widget.speed);
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(c);
}
