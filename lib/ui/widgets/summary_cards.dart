// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../models/geo_models.dart';

class DetectedIpCard extends StatelessWidget {
  final String primaryIp;
  final String? selfIpv4;
  final String? selfIpv6;
  final bool isCustomLookup;
  final ValueChanged<String>? onSelectIp;
  final ValueChanged<String>? onCopy;
  final VoidCallback? onResetToSelf;

  const DetectedIpCard({
    super.key,
    required this.primaryIp,
    required this.selfIpv4,
    required this.selfIpv6,
    required this.isCustomLookup,
    required this.onSelectIp,
    this.onCopy,
    this.onResetToSelf,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <({String tag, String value, bool active, VoidCallback? onTap})>[];

    if (isCustomLookup) {
      rows.add((
        tag: primaryIp.contains(':') ? 'IPv6' : 'IPv4',
        value: primaryIp,
        active: true,
        onTap: null,
      ));
    } else {
      final hasDualStack = selfIpv4 != null &&
          selfIpv4!.isNotEmpty &&
          selfIpv6 != null &&
          selfIpv6!.isNotEmpty &&
          selfIpv4 != selfIpv6;

      if (selfIpv4 != null && selfIpv4!.isNotEmpty) {
        rows.add((
          tag: 'IPv4',
          value: selfIpv4!,
          active: primaryIp == selfIpv4,
          onTap: (hasDualStack && primaryIp != selfIpv4 && onSelectIp != null)
              ? () => onSelectIp!(selfIpv4!)
              : null,
        ));
      }

      if (selfIpv6 != null && selfIpv6!.isNotEmpty && selfIpv6 != selfIpv4) {
        rows.add((
          tag: 'IPv6',
          value: selfIpv6!,
          active: primaryIp == selfIpv6,
          onTap: (hasDualStack && primaryIp != selfIpv6 && onSelectIp != null)
              ? () => onSelectIp!(selfIpv6!)
              : null,
        ));
      }

      if (rows.isEmpty) {
        rows.add((
          tag: primaryIp.contains(':') ? 'IPv6' : 'IPv4',
          value: primaryIp,
          active: true,
          onTap: null,
        ));
      }
    }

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
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDFA),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: const Color(0xFFCCFBF1)),
                ),
                child: const Icon(
                  Icons.dns_outlined,
                  size: 14,
                  color: Color(0xFF0F766E),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCustomLookup ? 'Target IP' : 'Detected IP',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
              if (isCustomLookup && onResetToSelf != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF065F46),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onResetToSelf,
                  icon: const Icon(Icons.my_location, size: 14),
                  label: const Text('Local', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _ipRow(
              rows[i].tag,
              rows[i].value,
              rows[i].active,
              rows[i].onTap,
            ),
          ],
        ],
      ),
    );
  }

  Widget _ipRow(
    String tag,
    String value,
    bool active,
    VoidCallback? onSelectTap,
  ) {
    final canCopy = onCopy != null && value != 'Unavailable';
    final effectiveTap =
        onSelectTap ?? (canCopy ? () => onCopy!(value) : null);

    return InkWell(
      onTap: effectiveTap,
      onLongPress: canCopy ? () => onCopy!(value) : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFF8FAFC) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: active ? Border.all(color: const Color(0xFFE2E8F0)) : null,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: active
                    ? const Color(0xFFF0FDFA)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(6),
                border: active
                    ? Border.all(color: const Color(0xFFCCFBF1))
                    : null,
              ),
              child: Text(
                tag,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? const Color(0xFF0F766E)
                      : const Color(0xFF64748B),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? const Color(0xFF0F172A)
                      : const Color(0xFF64748B),
                ),
              ),
            ),
            if (active && canCopy) ...[
              const SizedBox(width: 6),
              const Icon(
                Icons.copy_rounded,
                size: 13,
                color: Color(0xFF94A3B8),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color iconColor;
  final Color iconBgColor;
  final Color iconBorderColor;
  final ConsensusConfidence? confidence;
  final Widget? footer;
  final VoidCallback? onTap;

  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.iconBorderColor,
    this.confidence,
    this.footer,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: footer == null
                ? BorderRadius.circular(14)
                : const BorderRadius.vertical(top: Radius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: iconBgColor,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: iconBorderColor),
                    ),
                    child: Icon(icon, size: 16, color: iconColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (confidence != null) ...[
                              _ConfidenceDot(confidence: confidence!),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                value,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.copy_rounded,
                      size: 13,
                      color: Color(0xFF94A3B8),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (footer != null) ...[
            const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: footer!,
            ),
          ],
        ],
      ),
    );
  }
}

class _ConfidenceDot extends StatelessWidget {
  final ConsensusConfidence confidence;

  const _ConfidenceDot({required this.confidence});

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (confidence) {
      ConsensusConfidence.high => (const Color(0xFF16A34A), 'Confidence: high'),
      ConsensusConfidence.medium => (
          const Color(0xFFD97706),
          'Confidence: medium',
        ),
      ConsensusConfidence.low => (const Color(0xFFDC2626), 'Confidence: low'),
    };
    return Semantics(
      container: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

class LatencyStatusRow extends StatefulWidget {
  final bool isVerifying;
  final LatencyVerification? verification;
  final VoidCallback? onVerify;

  const LatencyStatusRow({
    super.key,
    required this.isVerifying,
    required this.verification,
    required this.onVerify,
  });

  @override
  State<LatencyStatusRow> createState() => _LatencyStatusRowState();
}

class _LatencyStatusRowState extends State<LatencyStatusRow> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant LatencyStatusRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.verification?.ip != widget.verification?.ip ||
        widget.isVerifying) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: _buildChild(),
      ),
    );
  }

  Widget _buildChild() {
    if (widget.isVerifying) {
      return const Align(
        key: ValueKey('verifying'),
        alignment: Alignment.centerLeft,
        child: _VerifyingLatencyPill(),
      );
    }

    final v = widget.verification;
    if (v == null) {
      return const SizedBox.shrink(key: ValueKey('idle'));
    }

    final primary = _buildPrimaryRow(v);
    final hasExtra = v.signals.isNotEmpty ||
        v.discoveredLocation != null ||
        v.routedPrefix != null;

    if (!hasExtra) {
      return primary;
    }

    return Column(
      key: ValueKey('multi-${v.ip}-${v.outcome.name}-${v.signals.length}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        primary,
        if (v.discoveredLocation != null) ...[
          const SizedBox(height: 6),
          _DiscoveredLocationBanner(location: v.discoveredLocation!),
        ],
        if (v.signals.isNotEmpty || v.routedPrefix != null) ...[
          const SizedBox(height: 6),
          _buildEvidenceStrip(v),
          if (_expanded) ...[
            const SizedBox(height: 6),
            _buildEvidenceDetails(v),
          ],
        ],
      ],
    );
  }

  Widget _buildPrimaryRow(LatencyVerification v) {
    switch (v.outcome) {
      case LatencyOutcome.verified:
        final best = v.bestEvidence;
        final parts = <String>['Verified'];
        if (best != null) {
          parts.add(
            '${best.locationLabel} probe ${best.minRttMs.toStringAsFixed(1)} ms',
          );
        }
        if (v.ruledOutCount > 0) {
          final noun = v.ruledOutCount == 1 ? 'cluster' : 'clusters';
          parts.add('${v.ruledOutCount} $noun ruled out');
        }
        return Row(
          key: ValueKey('verified-${v.ruledOutCount}-${best?.minRttMs}'),
          children: [
            const Icon(Icons.check, size: 14, color: Color(0xFF16A34A)),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                parts.join(' · '),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF166534),
                ),
              ),
            ),
          ],
        );
      case LatencyOutcome.likely:
        final best = v.bestEvidence;
        String text;
        if (best != null) {
          text =
              'Likely · ${best.locationLabel} probe ${best.minRttMs.toStringAsFixed(1)} ms';
        } else if (v.signals.isNotEmpty) {
          final sources = <String>[];
          for (final s in v.signals) {
            if (!sources.contains(s.source)) sources.add(s.source);
          }
          text = 'Likely · ${sources.take(3).join(' + ')}';
        } else {
          text = 'Likely';
        }
        return Row(
          key: ValueKey('likely-${best?.locationLabel}-${best?.minRttMs}'),
          children: [
            const Icon(Icons.speed, size: 14, color: Color(0xFFD97706)),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF92400E),
                ),
              ),
            ),
          ],
        );
      case LatencyOutcome.anycast:
        return const Row(
          key: ValueKey('anycast'),
          children: [
            Icon(Icons.hub_outlined, size: 14, color: Color(0xFF0F766E)),
            SizedBox(width: 5),
            Expanded(
              child: Text(
                'Anycast · location varies by viewer',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF0F766E),
                ),
              ),
            ),
          ],
        );
      case LatencyOutcome.inconclusive:
        final text = v.pingBlocked
            ? 'Latency check inconclusive (ping blocked)'
            : 'Latency check inconclusive';
        return Row(
          key: ValueKey('inconclusive-${v.pingBlocked}'),
          children: [
            const Icon(Icons.help_outline, size: 14, color: Color(0xFF64748B)),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64748B),
                ),
              ),
            ),
          ],
        );
      case LatencyOutcome.rateLimited:
      case LatencyOutcome.failed:
        return Row(
          key: ValueKey('unavailable-${v.outcome.name}'),
          children: [
            const Expanded(
              child: Text(
                'Latency check unavailable',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64748B),
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF166534),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: widget.onVerify,
              child: const Text('Retry'),
            ),
          ],
        );
    }
  }

  Widget _buildEvidenceStrip(LatencyVerification v) {
    final labels = <String>[];
    for (final s in v.signals) {
      if (!labels.contains(s.source)) labels.add(s.source);
    }
    if (labels.isEmpty && v.routedPrefix != null) {
      labels.add('BGP');
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              for (final label in labels.take(4)) _EvidenceChip(label: label),
            ],
          ),
        ),
        InkWell(
          key: const ValueKey('evidence-details-toggle'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _expanded ? 'Hide' : 'Details',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F766E),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 14,
                  color: const Color(0xFF0F766E),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEvidenceDetails(LatencyVerification v) {
    final bgpLineParts = <String>[
      if (v.routedPrefix != null) 'Prefix ${v.routedPrefix}',
      if (v.originAsn != null) v.originAsn!,
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (bgpLineParts.isNotEmpty) ...[
            Text(
              bgpLineParts.join(' · '),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF334155),
              ),
            ),
            if (v.signals.isNotEmpty) const SizedBox(height: 4),
          ],
          for (var i = 0; i < v.signals.length; i++) ...[
            if (i > 0) const SizedBox(height: 3),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${v.signals[i].source}: ',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F766E),
                  ),
                ),
                Expanded(
                  child: Text(
                    v.signals[i].summary,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EvidenceChip extends StatelessWidget {
  final String label;

  const _EvidenceChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: Color(0xFF475569),
        ),
      ),
    );
  }
}

class _DiscoveredLocationBanner extends StatelessWidget {
  final DiscoveredLocation location;

  const _DiscoveredLocationBanner({required this.location});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDFA),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFCCFBF1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.explore_outlined,
              size: 13,
              color: Color(0xFF0F766E),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Probes locate near ${location.displayLabel} (${location.minRttMs.toStringAsFixed(1)} ms) — DBs may be stale',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: Color(0xFF0F766E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VerifyingLatencyPill extends StatefulWidget {
  const _VerifyingLatencyPill();

  @override
  State<_VerifyingLatencyPill> createState() => _VerifyingLatencyPillState();
}

class _VerifyingLatencyPillState extends State<_VerifyingLatencyPill>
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

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final slide = (_controller.value * 3.0) - 1.5;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: LinearGradient(
              begin: Alignment(slide - 1.0, -0.2),
              end: Alignment(slide + 1.0, 0.2),
              colors: const [
                Color(0xFFE2E8F0),
                Color(0xFFF1F5F9),
                Color(0xFFE2E8F0),
              ],
              stops: const [0.1, 0.5, 0.9],
            ),
          ),
          child: child,
        );
      },
      child: const Text(
        'Verifying by latency…',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: Color(0xFF475569),
        ),
      ),
    );
  }
}
