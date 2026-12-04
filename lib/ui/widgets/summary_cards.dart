// ignore: deprecated_member_use
import 'package:flutter/material.dart';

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
  final VoidCallback? onTap;

  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.iconBorderColor,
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
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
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
                    Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0F172A),
                      ),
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
    );
  }
}
