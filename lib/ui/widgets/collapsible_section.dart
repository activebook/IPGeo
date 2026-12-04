// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class CollapsibleSection<T> extends StatefulWidget {
  final bool initiallyExpanded;
  final IconData? leadingIcon;
  final Color? leadingColor;
  final String title;
  final List<T> items;
  final Widget Function(BuildContext context, T item) itemBuilder;

  const CollapsibleSection({
    super.key,
    required this.initiallyExpanded,
    this.leadingIcon,
    this.leadingColor,
    required this.title,
    required this.items,
    required this.itemBuilder,
  });

  @override
  State<CollapsibleSection<T>> createState() => _CollapsibleSectionState<T>();
}

class _CollapsibleSectionState<T> extends State<CollapsibleSection<T>>
    with SingleTickerProviderStateMixin {
  late bool _expanded;
  late final AnimationController _controller;
  late final Animation<double> _sizeFactor;
  late final Animation<double> _chevronTurns;
  Widget? _cachedBody;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
      value: _expanded ? 1.0 : 0.0,
    );
    _sizeFactor = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _chevronTurns = Tween<double>(begin: 0.0, end: 0.5).animate(_sizeFactor);
  }

  @override
  void didUpdateWidget(covariant CollapsibleSection<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items) ||
        !identical(oldWidget.itemBuilder, widget.itemBuilder)) {
      _cachedBody = null;
    }
    if (oldWidget.initiallyExpanded != widget.initiallyExpanded &&
        _expanded != widget.initiallyExpanded) {
      _expanded = widget.initiallyExpanded;
      if (_expanded) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
      if (_expanded) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    });
  }

  Widget _buildBody(BuildContext context) {
    return _cachedBody ??= RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in widget.items) widget.itemBuilder(context, item),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: _toggle,
          borderRadius: const BorderRadius.vertical(
            bottom: Radius.circular(16),
          ),
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  if (widget.leadingIcon != null) ...[
                    Icon(
                      widget.leadingIcon,
                      size: 16,
                      color: widget.leadingColor ?? const Color(0xFF475569),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                  RotationTransition(
                    turns: _chevronTurns,
                    child: const Icon(
                      Icons.expand_more,
                      size: 18,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SizeTransition(
          sizeFactor: _sizeFactor,
          alignment: Alignment.topCenter,
          child: _buildBody(context),
        ),
      ],
    );
  }
}

class ProviderRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final bool isHighTrust;
  final String subtitle;
  final Color subtitleColor;
  final int latencyMs;

  const ProviderRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.isHighTrust = false,
    required this.subtitle,
    required this.subtitleColor,
    required this.latencyMs,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(icon, color: iconColor, size: 15),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF0F172A),
                                height: 1.2,
                              ),
                            ),
                          ),
                          if (isHighTrust) ...[
                            const SizedBox(width: 4),
                            Semantics(
                              container: true,
                              label: 'High-trust source',
                              child: const Tooltip(
                                message: 'High-trust source',
                                excludeFromSemantics: true,
                                child: Icon(
                                  Icons.verified_outlined,
                                  size: 12,
                                  color: Color(0xFF0F766E),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$latencyMs ms',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: subtitleColor,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
