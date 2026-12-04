import 'package:flutter/widgets.dart';

enum LayoutTier { compact, medium, expanded }

const double kMediumMinWidth = 720;
const double kExpandedMinWidth = 1100;
const double kExpandedMinHeight = 600;

LayoutTier layoutTierFor(Size size) {
  if (size.width < kMediumMinWidth) return LayoutTier.compact;
  if (size.width >= kExpandedMinWidth && size.height >= kExpandedMinHeight) {
    return LayoutTier.expanded;
  }
  return LayoutTier.medium;
}

class TierMetrics {
  final double maxWidth;
  final double outerPadding;
  final double singleMapHeight;
  final double multiMapHeight;

  static const double sidePaneWidth = 400;
  static const double paneGap = 24;

  const TierMetrics._({
    required this.maxWidth,
    required this.outerPadding,
    required this.singleMapHeight,
    required this.multiMapHeight,
  });

  static const TierMetrics compact = TierMetrics._(
    maxWidth: 460,
    outerPadding: 16,
    singleMapHeight: 260,
    multiMapHeight: 200,
  );

  static const TierMetrics medium = TierMetrics._(
    maxWidth: 760,
    outerPadding: 20,
    singleMapHeight: 300,
    multiMapHeight: 220,
  );

  static const TierMetrics expanded = TierMetrics._(
    maxWidth: 1280,
    outerPadding: 24,
    singleMapHeight: 380,
    multiMapHeight: 280,
  );

  static TierMetrics of(LayoutTier tier) {
    switch (tier) {
      case LayoutTier.compact:
        return compact;
      case LayoutTier.medium:
        return medium;
      case LayoutTier.expanded:
        return expanded;
    }
  }

  double mapHeightFor(int clusterCount) =>
      clusterCount == 1 ? singleMapHeight : multiMapHeight;
}
