import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import 'collapsible_section.dart';

MapOptions buildClusterMapOptions(
  LocationGroup group, {
  bool interactive = true,
}) {
  final points = group.providers
      .map((p) => p.latLng)
      .whereType<LatLng>()
      .toList();
  final flags = interactive
      ? (InteractiveFlag.all & ~InteractiveFlag.rotate)
      : (InteractiveFlag.pinchZoom | InteractiveFlag.doubleTapZoom);
  final interactionOptions = InteractionOptions(flags: flags);

  if (points.isEmpty) {
    return MapOptions(
      initialCenter: const LatLng(0, 0),
      initialZoom: 2,
      interactionOptions: interactionOptions,
    );
  }

  if (points.length == 1) {
    return MapOptions(
      initialCenter: points.first,
      initialZoom: 11,
      interactionOptions: interactionOptions,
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
    );
  }

  return MapOptions(
    initialCameraFit: CameraFit.bounds(
      bounds: bounds,
      padding: const EdgeInsets.all(36),
      maxZoom: 12,
    ),
    interactionOptions: interactionOptions,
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

class ClusterMapCard extends StatelessWidget {
  final int lookupSeq;
  final String detectedIp;
  final LocationGroup group;
  final double mapHeight;
  final TileProvider? tileProvider;
  final VoidCallback onOpenFullScreen;

  const ClusterMapCard({
    super.key,
    required this.lookupSeq,
    required this.detectedIp,
    required this.group,
    required this.mapHeight,
    required this.onOpenFullScreen,
    this.tileProvider,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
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
              ],
            ),
          ),
          SizedBox(
            height: mapHeight,
            child: RepaintBoundary(
              child: ClipRect(
                child: Stack(
                  children: [
                    FlutterMap(
                      key: ValueKey(
                        '$lookupSeq:$detectedIp:${group.displayLocation}:${group.providers.map((p) => '${p.latitude!.toStringAsFixed(4)},${p.longitude!.toStringAsFixed(4)}').join('|')}',
                      ),
                      options: buildClusterMapOptions(
                        group,
                        interactive: false,
                      ),
                      children: [
                        buildEsriTileLayer(tileProvider: tileProvider),
                        MarkerLayer(
                          markers: [
                            for (final p in group.providers)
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
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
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
                          onPressed: onOpenFullScreen,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          CollapsibleSection<ProviderEstimate>(
            key: ValueKey('providers:$lookupSeq:${group.displayLocation}'),
            initiallyExpanded: true,
            title: 'Providers (${group.providers.length})',
            items: group.providers,
            itemBuilder: (_, est) => ProviderRow(
              icon: Icons.check_circle,
              iconColor: est.color,
              title: est.providerName,
              subtitle:
                  '${est.latitude!.toStringAsFixed(4)}, ${est.longitude!.toStringAsFixed(4)}'
                  '${est.asnOwnerDisplay != null ? ' · ${est.asnOwnerDisplay}' : ''}',
              subtitleColor: const Color(0xFF64748B),
              latencyMs: est.latencyMs,
            ),
          ),
        ],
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
                      for (final p in group.providers)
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
