// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class SplashView extends StatelessWidget {
  final bool iconReady;

  const SplashView({super.key, this.iconReady = true});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: double.infinity,
      color: const Color(0xFFF8FAFC),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: iconReady ? 1.0 : 0.0,
              child: Container(
                width: 112,
                height: 112,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.07),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(25),
                  child: Image.asset(
                    'assets/images/app_icon.png',
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const ColoredBox(
                      color: Colors.white,
                      child: Icon(
                        Icons.radar,
                        size: 56,
                        color: Color(0xFF0D9488),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              'IPGeo',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 20),
            const SizedBox(
              width: 120,
              child: ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(4)),
                child: LinearProgressIndicator(
                  minHeight: 2.5,
                  color: Color(0xFF0D9488),
                  backgroundColor: Color(0xFFE2E8F0),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum SkeletonLayout { stacked, mediumStacked, summaryOnly, locationsOnly }

class SkeletonLoadingView extends StatefulWidget {
  final SkeletonLayout layout;
  final double? mapHeight;

  const SkeletonLoadingView({
    super.key,
    this.layout = SkeletonLayout.stacked,
    this.mapHeight,
  });

  @override
  State<SkeletonLoadingView> createState() => _SkeletonLoadingViewState();
}

class _SkeletonLoadingViewState extends State<SkeletonLoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double get _effectiveMapHeight {
    if (widget.mapHeight != null) return widget.mapHeight!;
    switch (widget.layout) {
      case SkeletonLayout.stacked:
        return 240;
      case SkeletonLayout.mediumStacked:
        return 300;
      case SkeletonLayout.summaryOnly:
        return 240;
      case SkeletonLayout.locationsOnly:
        return 380;
    }
  }

  @override
  Widget build(BuildContext context) {
    final mapHeight = _effectiveMapHeight;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        switch (widget.layout) {
          case SkeletonLayout.stacked:
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDetectedIpSkeleton(t),
                const SizedBox(height: 10),
                _buildStatTileSkeleton(t, labelWidth: 92, valueWidth: 220),
                const SizedBox(height: 10),
                _buildStatTileSkeleton(t, labelWidth: 84, valueWidth: 180),
                const SizedBox(height: 14),
                _buildLocationCardSkeleton(t, mapHeight: mapHeight),
              ],
            );
          case SkeletonLayout.mediumStacked:
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDetectedIpSkeleton(t),
                const SizedBox(height: 10),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 3,
                        child: _buildStatTileSkeleton(
                          t,
                          labelWidth: 92,
                          valueWidth: 220,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: _buildStatTileSkeleton(
                          t,
                          labelWidth: 84,
                          valueWidth: 180,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _buildLocationCardSkeleton(t, mapHeight: mapHeight),
              ],
            );
          case SkeletonLayout.summaryOnly:
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDetectedIpSkeleton(t),
                const SizedBox(height: 10),
                _buildStatTileSkeleton(t, labelWidth: 92, valueWidth: 220),
                const SizedBox(height: 10),
                _buildStatTileSkeleton(t, labelWidth: 84, valueWidth: 180),
              ],
            );
          case SkeletonLayout.locationsOnly:
            return _buildLocationCardSkeleton(t, mapHeight: mapHeight);
        }
      },
    );
  }

  Widget _buildDetectedIpSkeleton(double t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ShimmerBox(t: t, width: 24, height: 24, radius: 7),
              const SizedBox(width: 8),
              ShimmerBox(t: t, width: 72, height: 10, radius: 5),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                ShimmerBox(t: t, width: 34, height: 18, radius: 6),
                const Spacer(),
                ShimmerBox(t: t, width: 128, height: 14, radius: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatTileSkeleton(
    double t, {
    required double labelWidth,
    required double valueWidth,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          ShimmerBox(t: t, width: 30, height: 30, radius: 9),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShimmerBox(t: t, width: labelWidth, height: 10, radius: 5),
                const SizedBox(height: 6),
                ShimmerBox(t: t, width: valueWidth, height: 14, radius: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationCardSkeleton(double t, {double mapHeight = 240}) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                ShimmerBox(t: t, width: 10, height: 10, radius: 5),
                const SizedBox(width: 8),
                ShimmerBox(t: t, width: 190, height: 13, radius: 6),
              ],
            ),
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              ShimmerBox(
                t: t,
                width: double.infinity,
                height: mapHeight,
                radius: 0,
                baseColor: const Color(0xFFF1F5F9),
                highlightColor: const Color(0xFFF8FAFC),
              ),
              Icon(
                Icons.map_outlined,
                size: 44,
                color: const Color(0xFF94A3B8).withValues(alpha: 0.35),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: ShimmerBox(t: t, width: 96, height: 11, radius: 5),
          ),
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1.5),
                    child: ShimmerBox(t: t, width: 15, height: 15, radius: 8),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            ShimmerBox(
                              t: t,
                              width: 85 + (i % 3) * 20,
                              height: 12,
                              radius: 6,
                            ),
                            const Spacer(),
                            ShimmerBox(t: t, width: 40, height: 10, radius: 5),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ShimmerBox(
                          t: t,
                          width: double.infinity,
                          height: 10,
                          radius: 5,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class ShimmerBox extends StatelessWidget {
  final double t;
  final double width;
  final double height;
  final double radius;
  final Color baseColor;
  final Color highlightColor;

  const ShimmerBox({
    super.key,
    required this.t,
    required this.width,
    required this.height,
    this.radius = 6,
    this.baseColor = const Color(0xFFE2E8F0),
    this.highlightColor = const Color(0xFFF1F5F9),
  });

  @override
  Widget build(BuildContext context) {
    final slide = (t * 3.0) - 1.5;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment(slide - 1.0, -0.2),
          end: Alignment(slide + 1.0, 0.2),
          colors: [
            baseColor,
            highlightColor,
            baseColor,
          ],
          stops: const [0.1, 0.5, 0.9],
        ),
      ),
    );
  }
}
