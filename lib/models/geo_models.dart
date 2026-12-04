import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

const String kAppPackageId = 'io.github.activebook.ipgeo';

const String kMapTileUrlTemplate =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}';

const int kProviderCount = 10;

const SystemUiOverlayStyle kLightSystemUiOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Color(0x00000000),
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarColor: Color(0xFFF8FAFC),
  systemNavigationBarIconBrightness: Brightness.dark,
);

typedef LookupFn = Future<LookupResult> Function({
  String? customIp,
  int lookupSeq,
  String? knownIpv4,
  String? knownIpv6,
});

typedef LookupStreamFn = Stream<LookupResult> Function({
  String? customIp,
  int lookupSeq,
  String? knownIpv4,
  String? knownIpv6,
});

bool isValidGeoCoordinatePair(double? lat, double? lng) {
  if (lat == null || lng == null) return false;
  if (!lat.isFinite || !lng.isFinite) return false;
  if (lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0) {
    return false;
  }
  if (lat == 0.0 && lng == 0.0) return false;
  return true;
}

class ProviderEstimate {
  final String providerName;
  final Color color;
  final String? ip;
  final String? city;
  final String? region;
  final String? country;
  final String? asn;
  final String? isp;
  final String? timezone;
  final double? latitude;
  final double? longitude;
  final int latencyMs;
  final String? error;

  const ProviderEstimate({
    required this.providerName,
    required this.color,
    this.ip,
    this.city,
    this.region,
    this.country,
    this.asn,
    this.isp,
    this.timezone,
    this.latitude,
    this.longitude,
    required this.latencyMs,
    this.error,
  });

  bool get hasValidCoords => isValidGeoCoordinatePair(latitude, longitude);

  bool get isSuccess => error == null && hasValidCoords;

  LatLng? get latLng => hasValidCoords ? LatLng(latitude!, longitude!) : null;

  String? get asnOwnerDisplay {
    final hasAsn = asn != null && asn!.isNotEmpty;
    final hasOwner = isp != null && isp!.isNotEmpty;
    if (hasAsn && hasOwner) return '$asn · $isp';
    if (hasAsn) return asn;
    if (hasOwner) return isp;
    return null;
  }

  String get displayLocation {
    final parts = <String>[
      if (city != null && city!.isNotEmpty) city!,
      if (region != null && region!.isNotEmpty) region!,
      if (country != null && country!.isNotEmpty) country!,
    ];
    return parts.isEmpty ? 'Unknown' : parts.join(', ');
  }
}

class LocationGroup {
  String city;
  String region;
  String country;
  String displayLocation;
  final List<ProviderEstimate> providers;

  LocationGroup({
    required this.city,
    required this.region,
    required this.country,
    required this.displayLocation,
    required this.providers,
  });

  /// Circular longitude mean keeps antimeridian clusters (+/-180) centered correctly.
  LatLng? get anchorLatLng {
    final pts = providers.map((p) => p.latLng).whereType<LatLng>().toList();
    if (pts.isEmpty) return null;
    if (pts.length == 1) return pts.first;

    var latSum = 0.0;
    var sinLngSum = 0.0;
    var cosLngSum = 0.0;
    for (final p in pts) {
      latSum += p.latitude;
      final rad = p.longitude * math.pi / 180.0;
      sinLngSum += math.sin(rad);
      cosLngSum += math.cos(rad);
    }

    final avgLat = latSum / pts.length;
    final avgLng = (sinLngSum.abs() < 1e-12 && cosLngSum.abs() < 1e-12)
        ? pts.first.longitude
        : math.atan2(sinLngSum, cosLngSum) * 180.0 / math.pi;
    return LatLng(avgLat, avgLng);
  }
}

class LookupResult {
  final String queriedTarget;
  final List<ProviderEstimate> estimates;
  final List<LocationGroup> locationGroups;
  final List<ProviderEstimate> failedProviders;
  final String consensusSummary;
  final String? asnSummary;
  final String detectedIp;
  final String? detectedIpv6;
  final String? selfIpv4;
  final String? selfIpv6;
  final bool isCustomLookup;
  final int lookupSeq;
  final int completedProviders;
  final int totalProviders;
  final bool isComplete;

  const LookupResult({
    required this.queriedTarget,
    required this.estimates,
    required this.locationGroups,
    required this.failedProviders,
    required this.consensusSummary,
    this.asnSummary,
    required this.detectedIp,
    this.detectedIpv6,
    this.selfIpv4,
    this.selfIpv6,
    this.isCustomLookup = false,
    this.lookupSeq = 0,
    this.completedProviders = kProviderCount,
    this.totalProviders = kProviderCount,
    this.isComplete = true,
  });
}
