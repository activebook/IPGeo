import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import '../../services/provider_profiles.dart';
import 'collapsible_section.dart';

List<LatLng> _pinPoints(LocationGroup group) {
  final memberPts = group.pinMembers
      .map((p) => p.latLng)
      .whereType<LatLng>()
      .toList();
  if (memberPts.isNotEmpty) return memberPts;
  final anchor = group.anchorLatLng;
  return anchor != null ? [anchor] : const [];
}

MapOptions buildClusterMapOptions(
  LocationGroup group, {
  bool interactive = true,
  VoidCallback? onMapReady,
}) {
  final points = _pinPoints(group);
  final flags = interactive
      ? (InteractiveFlag.all & ~InteractiveFlag.rotate)
      : (InteractiveFlag.pinchZoom | InteractiveFlag.doubleTapZoom);
  final interactionOptions = InteractionOptions(flags: flags);

  if (points.isEmpty) {
    return MapOptions(
      initialCenter: const LatLng(0, 0),
      initialZoom: 2,
      interactionOptions: interactionOptions,
      onMapReady: onMapReady,
    );
  }

  if (points.length == 1) {
    return MapOptions(
      initialCenter: points.first,
      initialZoom: 11,
      interactionOptions: interactionOptions,
      onMapReady: onMapReady,
    );
  }

  var minLng = points.first.longitude;
  var maxLng = points.first.longitude;
  for (final pt in points.skip(1)) {
    minLng = math.min(minLng, pt.longitude);
    maxLng = math.max(maxLng, pt.longitude);
  }
  if ((maxLng - minLng) > 180.0) {
    return MapOptions(
      initialCenter: group.anchorLatLng ?? points.first,
      initialZoom: 10,
      interactionOptions: interactionOptions,
      onMapReady: onMapReady,
    );
  }

  final bounds = LatLngBounds.fromPoints(points);
  final hasSpan = (bounds.north - bounds.south).abs() > 1e-6 ||
      (bounds.east - bounds.west).abs() > 1e-6;
  if (!hasSpan) {
    return MapOptions(
      initialCenter: points.first,
      initialZoom: 11,
      interactionOptions: interactionOptions,
      onMapReady: onMapReady,
    );
  }

  return MapOptions(
    initialCameraFit: CameraFit.bounds(
      bounds: bounds,
      padding: const EdgeInsets.all(36),
      maxZoom: 12,
    ),
    interactionOptions: interactionOptions,
    onMapReady: onMapReady,
  );
}

TileLayer buildEsriTileLayer({TileProvider? tileProvider}) {
  return TileLayer(
    urlTemplate: kMapTileUrlTemplate,
    userAgentPackageName: kAppPackageId,
    tileProvider: tileProvider,
    errorTileCallback: (_, __, ___) {},
  );
}

RichAttributionWidget buildEsriAttribution() {
  return RichAttributionWidget(
    alignment: AttributionAlignment.bottomRight,
    showFlutterMapAttribution: false,
    popupBackgroundColor: const Color(0xF5FFFFFF),
    popupBorderRadius: BorderRadius.circular(8),
    attributions: const [
      TextSourceAttribution(
        'Esri, HERE, Garmin, OpenStreetMap contributors',
        prependCopyright: false,
        textStyle: TextStyle(fontSize: 11, color: Color(0xFF334155)),
      ),
    ],
  );
}

class ClusterMapCard extends StatefulWidget {
  final int lookupSeq;
  final int clusterIndex;
  final String detectedIp;
  final LocationGroup group;
  final double mapHeight;
  final TileProvider? tileProvider;
  final VoidCallback onOpenFullScreen;

  const ClusterMapCard({
    super.key,
    required this.lookupSeq,
    this.clusterIndex = 0,
    required this.detectedIp,
    required this.group,
    required this.mapHeight,
    required this.onOpenFullScreen,
    this.tileProvider,
  });

  @override
  State<ClusterMapCard> createState() => _ClusterMapCardState();
}

class _ClusterMapCardState extends State<ClusterMapCard> {
  final MapController _mapController = MapController();
  bool _mapReady = false;
  bool _pendingCameraFit = false;
  late bool _mapExpanded;
  bool _userToggledMap = false;
  late String _lastPointsSignature;

  String _computePointsSignature(LocationGroup group) {
    return _pinPoints(group)
        .map(
          (pt) =>
              '${pt.latitude.toStringAsFixed(4)},${pt.longitude.toStringAsFixed(4)}',
        )
        .join('|');
  }

  @override
  void initState() {
    super.initState();
    _mapExpanded = widget.group.verdict != ClusterVerdict.ruledOut;
    _lastPointsSignature = _computePointsSignature(widget.group);
  }

  @override
  void didUpdateWidget(covariant ClusterMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.verdict != widget.group.verdict && !_userToggledMap) {
      if (widget.group.verdict == ClusterVerdict.ruledOut) {
        _mapExpanded = false;
        _mapReady = false;
      } else if (oldWidget.group.verdict == ClusterVerdict.ruledOut) {
        _mapExpanded = true;
      }
    }
    final newSig = _computePointsSignature(widget.group);
    if (newSig != _lastPointsSignature) {
      _lastPointsSignature = newSig;
      if (_mapExpanded && _mapReady) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _applyUpdatedCamera();
        });
      } else {
        _pendingCameraFit = true;
      }
    }
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  void _applyUpdatedCamera() {
    if (!_mapExpanded || !_mapReady) return;
    final points = _pinPoints(widget.group);
    if (points.isEmpty) return;

    try {
      if (points.length == 1) {
        _mapController.move(points.first, 11);
        return;
      }

      var minLng = points.first.longitude;
      var maxLng = points.first.longitude;
      for (final pt in points.skip(1)) {
        minLng = math.min(minLng, pt.longitude);
        maxLng = math.max(maxLng, pt.longitude);
      }
      if ((maxLng - minLng) > 180.0) {
        _mapController.move(widget.group.anchorLatLng ?? points.first, 10);
        return;
      }

      final bounds = LatLngBounds.fromPoints(points);
      final hasSpan = (bounds.north - bounds.south).abs() > 1e-6 ||
          (bounds.east - bounds.west).abs() > 1e-6;
      if (!hasSpan) {
        _mapController.move(points.first, 11);
        return;
      }

      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(36),
          maxZoom: 12,
        ),
      );
    } catch (_) {}
  }

  String _formatDistanceLowerBound(double km) {
    final rounded = km >= 1000
        ? (km ~/ 1000) * 1000
        : math.max(100, (km ~/ 100) * 100);
    final str = rounded.toString();
    final buf = StringBuffer();
    for (var i = 0; i < str.length; i++) {
      final revIdx = str.length - i;
      if (i > 0 && revIdx % 3 == 0) {
        buf.write(',');
      }
      buf.write(str[i]);
    }
    return buf.toString();
  }

  String _ruledOutTooltip(ProbeEvidence? evidence) {
    if (evidence == null) {
      return 'Ruled out by latency measurement.';
    }
    final distKm = evidence.distanceKm;
    final distClause = distKm != null && distKm >= 100
        ? 'this location is > ${_formatDistanceLowerBound(distKm)} km away'
        : 'this location is out of physical range';
    return '${evidence.locationLabel} probe answered in '
        '${evidence.minRttMs.toStringAsFixed(1)} ms — $distClause, physically impossible.';
  }

  Widget? _buildVerdictBadge(LocationGroup group) {
    switch (group.verdict) {
      case ClusterVerdict.verified:
        final label = group.evidence != null
            ? 'Verified · ${group.evidence!.minRttMs.toStringAsFixed(1)} ms'
            : 'Verified';
        return Container(
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: const Color(0xFFDCFCE7),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.check_circle,
                size: 12,
                color: Color(0xFF166534),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF166534),
                ),
              ),
            ],
          ),
        );
      case ClusterVerdict.likely:
        final label = group.evidence != null
            ? 'Likely · ${group.evidence!.minRttMs.toStringAsFixed(1)} ms'
            : 'Likely';
        return Container(
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF3C7),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.speed,
                size: 12,
                color: Color(0xFF92400E),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF92400E),
                ),
              ),
            ],
          ),
        );
      case ClusterVerdict.ruledOut:
        return Tooltip(
          message: _ruledOutTooltip(group.evidence),
          child: Container(
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.block,
                  size: 12,
                  color: Color(0xFF64748B),
                ),
                SizedBox(width: 4),
                Text(
                  'Ruled out',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        );
      case ClusterVerdict.unknown:
      case ClusterVerdict.plausible:
      case ClusterVerdict.anycast:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final isRuledOut = group.verdict == ClusterVerdict.ruledOut;
    final canToggleMap = isRuledOut || !_mapExpanded;
    final badge = _buildVerdictBadge(group);
    final stableId = group.originIndex;

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: isRuledOut ? 0.55 : 1.0,
      child: Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: canToggleMap
                  ? () {
                      setState(() {
                        _userToggledMap = true;
                        _mapExpanded = !_mapExpanded;
                        if (!_mapExpanded) {
                          _mapReady = false;
                        }
                      });
                    }
                  : null,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: group.providers.first.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        group.displayLocation,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    if (badge != null) ...[
                      const SizedBox(width: 8),
                      badge,
                    ],
                    if (canToggleMap) ...[
                      const SizedBox(width: 4),
                      Icon(
                        _mapExpanded ? Icons.expand_less : Icons.expand_more,
                        size: 16,
                        color: const Color(0xFF64748B),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: _mapExpanded
                  ? SizedBox(
                      height: widget.mapHeight,
                      child: RepaintBoundary(
                        child: ClipRect(
                          child: Stack(
                            children: [
                              FlutterMap(
                                key: ValueKey(
                                  '${widget.lookupSeq}:${widget.detectedIp}:$stableId',
                                ),
                                mapController: _mapController,
                                options: buildClusterMapOptions(
                                  group,
                                  interactive: false,
                                  onMapReady: () {
                                    _mapReady = true;
                                    if (_pendingCameraFit) {
                                      _pendingCameraFit = false;
                                      _applyUpdatedCamera();
                                    }
                                  },
                                ),
                                children: [
                                  buildEsriTileLayer(
                                    tileProvider: widget.tileProvider,
                                  ),
                                  MarkerLayer(
                                    markers: [
                                      for (final p in group.pinMembers)
                                        if (p.latLng != null)
                                          Marker(
                                            point: p.latLng!,
                                            width: 30,
                                            height: 30,
                                            child: Icon(
                                              Icons.location_on,
                                              color: p.color,
                                              size: 26,
                                            ),
                                          ),
                                      if (group.pinMembers.every(
                                            (p) => p.latLng == null,
                                          ) &&
                                          group.anchorLatLng != null)
                                        Marker(
                                          point: group.anchorLatLng!,
                                          width: 30,
                                          height: 30,
                                          child: Icon(
                                            Icons.location_on,
                                            color: group.providers.isNotEmpty
                                                ? group.providers.first.color
                                                : const Color(0xFF0D9488),
                                            size: 26,
                                          ),
                                        ),
                                    ],
                                  ),
                                  buildEsriAttribution(),
                                ],
                              ),
                              Positioned(
                                top: 8,
                                right: 8,
                                child: Material(
                                  color: const Color(0xEBFFFFFF),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    side: const BorderSide(
                                      color: Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  elevation: 1,
                                  shadowColor: Colors.black26,
                                  child: IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(
                                      Icons.fullscreen,
                                      size: 20,
                                      color: Color(0xFF0F172A),
                                    ),
                                    tooltip: 'Open interactive map',
                                    onPressed: widget.onOpenFullScreen,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            CollapsibleSection<ProviderEstimate>(
              key: ValueKey(
                'providers:${widget.lookupSeq}:${widget.detectedIp}:$stableId',
              ),
              initiallyExpanded: true,
              title: 'Providers (${group.providers.length})',
              items: group.providers,
              itemBuilder: (_, est) => ProviderRow(
                icon: Icons.check_circle,
                iconColor: est.color,
                title: est.providerName,
                isHighTrust: ProviderProfiles.isHighTrust(est.providerName),
                subtitle:
                    '${est.latitude!.toStringAsFixed(4)}, ${est.longitude!.toStringAsFixed(4)}'
                    '${est.asnOwnerDisplay != null ? ' · ${est.asnOwnerDisplay}' : ''}',
                subtitleColor: const Color(0xFF64748B),
                latencyMs: est.latencyMs,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FullScreenMapPage extends StatelessWidget {
  final LocationGroup group;
  final MapOptions mapOptions;
  final TileProvider? tileProvider;

  const FullScreenMapPage({
    super.key,
    required this.group,
    required this.mapOptions,
    this.tileProvider,
  });

  @override
  Widget build(BuildContext context) {
    final pinMembers = group.pinMembers;
    final hasPinMemberPoints = pinMembers.any((p) => p.latLng != null);

    return AnnotatedRegion(
      value: kLightSystemUiOverlayStyle,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xFF0F172A),
          surfaceTintColor: Colors.transparent,
          systemOverlayStyle: kLightSystemUiOverlayStyle,
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          title: Text(
            group.displayLocation,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: Color(0xFF0F172A),
            ),
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: FlutterMap(
                options: mapOptions,
                children: [
                  buildEsriTileLayer(tileProvider: tileProvider),
                  MarkerLayer(
                    markers: [
                      for (final p in pinMembers)
                        if (p.latLng != null)
                          Marker(
                            point: p.latLng!,
                            width: 34,
                            height: 34,
                            child: Tooltip(
                              message:
                                  '${p.providerName}\n${p.latitude!.toStringAsFixed(4)}, ${p.longitude!.toStringAsFixed(4)}',
                              child: Icon(
                                Icons.location_on,
                                color: p.color,
                                size: 30,
                              ),
                            ),
                          ),
                      if (!hasPinMemberPoints && group.anchorLatLng != null)
                        Marker(
                          point: group.anchorLatLng!,
                          width: 34,
                          height: 34,
                          child: Icon(
                            Icons.location_on,
                            color: group.providers.isNotEmpty
                                ? group.providers.first.color
                                : const Color(0xFF0D9488),
                            size: 30,
                          ),
                        ),
                    ],
                  ),
                  buildEsriAttribution(),
                ],
              ),
            ),
            Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: SafeArea(
                top: false,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final p in group.providers)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: const Color(0xFFF8FAFC),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        avatar: CircleAvatar(backgroundColor: p.color, radius: 5),
                        label: Text(
                          p.providerName,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
