import 'package:flutter/material.dart';

class _SkeletonPulseScope extends InheritedNotifier<Animation<double>> {
  const _SkeletonPulseScope({
    required Animation<double> animation,
    required super.child,
  }) : super(notifier: animation);

  static Animation<double>? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_SkeletonPulseScope>()
        ?.notifier;
  }
}

/// Provides a single shared pulsing [Animation] for descendant [Skeleton]s so
/// a list or grid of placeholders runs one controller instead of dozens.
class SkeletonPulseHost extends StatefulWidget {
  final Widget child;

  const SkeletonPulseHost({super.key, required this.child});

  @override
  State<SkeletonPulseHost> createState() => _SkeletonPulseHostState();
}

class _SkeletonPulseHostState extends State<SkeletonPulseHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curve;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _curve = CurvedAnimation(parent: _controller, curve: Curves.easeInOut);
    _pulse = Tween<double>(begin: 0.4, end: 1.0).animate(_curve);
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SkeletonPulseScope(animation: _pulse, child: widget.child);
  }
}

/// Pulsing skeleton placeholder for loading states.
///
/// Reuses an enclosing [SkeletonPulseHost] animation when available, and
/// animates [BoxDecoration.color] directly to avoid offscreen [Opacity] layers.
class Skeleton extends StatefulWidget {
  final double? width;
  final double? height;
  final BorderRadius borderRadius;

  const Skeleton({
    super.key,
    this.width,
    this.height,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
  });

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  AnimationController? _localController;
  CurvedAnimation? _localCurve;
  Animation<double>? _localPulse;

  Animation<double> _ensureLocalPulse() {
    if (_localPulse != null) return _localPulse!;
    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    final curve = CurvedAnimation(parent: ctrl, curve: Curves.easeInOut);
    _localController = ctrl;
    _localCurve = curve;
    _localPulse = Tween<double>(begin: 0.4, end: 1.0).animate(curve);
    return _localPulse!;
  }

  @override
  void dispose() {
    _localCurve?.dispose();
    _localController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shared = _SkeletonPulseScope.maybeOf(context);
    final pulse = shared ?? _ensureLocalPulse();
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    return AnimatedBuilder(
      animation: pulse,
      builder: (_, _) => Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: base.withValues(alpha: pulse.value),
          borderRadius: widget.borderRadius,
        ),
      ),
    );
  }
}

/// Skeleton mimicking a My List row.
class SkeletonListRow extends StatelessWidget {
  const SkeletonListRow({super.key});

  @override
  Widget build(BuildContext context) {
    final card = Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
              const Skeleton(
                width: 64,
                height: 92,
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Skeleton(width: 180, height: 14),
                    const SizedBox(height: 6),
                    const Skeleton(width: 220, height: 18),
                    const SizedBox(height: 6),
                    const Skeleton(width: 140, height: 12),
                    const SizedBox(height: 10),
                    Row(
                      children: const [
                        Skeleton(width: 60, height: 16),
                        Spacer(),
                        Skeleton(
                          width: 32,
                          height: 32,
                          borderRadius: BorderRadius.all(Radius.circular(16)),
                        ),
                        SizedBox(width: 8),
                        Skeleton(
                          width: 32,
                          height: 32,
                          borderRadius: BorderRadius.all(Radius.circular(16)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
        ),
      ),
    );
    if (_SkeletonPulseScope.maybeOf(context) != null) return card;
    return SkeletonPulseHost(child: card);
  }
}

/// Skeleton mimicking a poster grid.
class SkeletonPosterGrid extends StatelessWidget {
  final int count;
  final bool shrinkWrap;

  const SkeletonPosterGrid({
    super.key,
    this.count = 6,
    this.shrinkWrap = false,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonPulseHost(
      child: GridView.builder(
        padding: const EdgeInsets.all(16),
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          childAspectRatio: 0.62,
          crossAxisSpacing: 12,
          mainAxisSpacing: 16,
        ),
        itemCount: count,
        itemBuilder: (_, _) => const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Skeleton(
                width: double.infinity,
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
            ),
            SizedBox(height: 6),
            Skeleton(width: double.infinity, height: 12),
          ],
        ),
      ),
    );
  }
}
