import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'fluid_motion.dart';

/// Fades and slides a child up into place once. Respects the system
/// "reduce motion" setting (the child is simply shown).
class AppReveal extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final Duration duration;
  final double dy;

  const AppReveal({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 450),
    this.dy = 14,
  });

  /// Wraps each child in an [AppReveal] with a growing delay, so a list of
  /// widgets appears one after another.
  static List<Widget> stagger(
    List<Widget> children, {
    int stepMs = 70,
    int startMs = 0,
    int maxSteps = 8,
  }) {
    final out = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      final step = i < maxSteps ? i : maxSteps;
      out.add(AppReveal(
        delay: Duration(milliseconds: startMs + step * stepMs),
        child: children[i],
      ));
    }
    return out;
  }

  @override
  State<AppReveal> createState() => _AppRevealState();
}

class _AppRevealState extends State<AppReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: widget.duration);
  Timer? _timer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (FluidMotion.isReducedMotion(context)) {
      _c.value = 1;
      return;
    }
    if (widget.delay == Duration.zero) {
      _c.forward();
    } else {
      _timer = Timer(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final v = Curves.easeOutCubic.transform(_c.value);
        return Opacity(
          opacity: v,
          child: Transform.translate(
            offset: Offset(0, (1 - v) * widget.dy),
            child: child,
          ),
        );
      },
    );
  }
}

/// Gentle up-and-down float that plays a few times and then settles.
class AppFloat extends StatefulWidget {
  final Widget child;
  final double amplitude;
  final int cycles;

  const AppFloat({
    super.key,
    required this.child,
    this.amplitude = 6,
    this.cycles = 3,
  });

  @override
  State<AppFloat> createState() => _AppFloatState();
}

class _AppFloatState extends State<AppFloat>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 3000 * widget.cycles),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!FluidMotion.isReducedMotion(context)) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final dy =
            -widget.amplitude * math.sin(_c.value * 2 * math.pi * widget.cycles);
        return Transform.translate(offset: Offset(0, dy), child: child);
      },
    );
  }
}

/// Soft blue and mint blobs that drift slowly behind a screen (light theme only).
class AppBlobs extends StatefulWidget {
  const AppBlobs({super.key});

  @override
  State<AppBlobs> createState() => _AppBlobsState();
}

class _AppBlobsState extends State<AppBlobs>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 24));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!FluidMotion.isReducedMotion(context)) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _blob(double size, Color color) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.dark) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value * 2 * math.pi;
            return Stack(
              children: [
                Positioned(
                  top: -70 + 18 * math.sin(t),
                  right: -60 + 18 * math.cos(t),
                  child: _blob(240, const Color(0xFFBCD3FF)),
                ),
                Positioned(
                  bottom: 40 + 18 * math.cos(t),
                  left: -80 + 18 * math.sin(t),
                  child: _blob(260, const Color(0xFFCFF3E6)),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A short burst of confetti, played once (used when a saving goal is reached).
class AppConfetti extends StatefulWidget {
  const AppConfetti({super.key});

  @override
  State<AppConfetti> createState() => _AppConfettiState();
}

class _AppConfettiState extends State<AppConfetti>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!FluidMotion.isReducedMotion(context)) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (FluidMotion.isReducedMotion(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(painter: _ConfettiPainter(_c.value)),
        ),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  final double t;
  _ConfettiPainter(this.t);

  static const _colors = [
    Color(0xFF2F6FED),
    Color(0xFF6FD6B5),
    Color(0xFFF2A93B),
    Color(0xFFFF8FA3),
    Color(0xFFB7A8FF),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (t >= 1) return;
    final rnd = math.Random(7);
    final fade = (1 - t).clamp(0.0, 1.0);
    for (var i = 0; i < 28; i++) {
      final x0 = rnd.nextDouble();
      final speed = 0.6 + rnd.nextDouble() * 0.8;
      final sway = (rnd.nextDouble() - 0.5) * 40;
      final rot = rnd.nextDouble() * math.pi * 2;
      final color = _colors[i % _colors.length].withValues(alpha: fade);
      final dx = x0 * size.width + sway * math.sin(t * 6 + i);
      final dy = -10 + t * speed * (size.height + 30);
      canvas.save();
      canvas.translate(dx, dy);
      canvas.rotate(rot + t * 8);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-3, -2, 6, 4),
          const Radius.circular(1),
        ),
        Paint()..color = color,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter old) => old.t != t;
}
