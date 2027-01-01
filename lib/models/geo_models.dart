import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../services/location_consensus.dart';
import '../services/provider_profiles.dart';

const String kAppPackageId = 'io.github.activebook.ipgeo';

const String kMapTileUrlTemplate =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}';

const SystemUiOverlayStyle kLightSystemUiOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Color(0x00000000),
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Color(0x00000000),
  systemNavigationBarDividerColor: Color(0x00000000),
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarContrastEnforced: false,
);

enum ClusterVerdict { unknown, verified, likely, plausible, ruledOut, anycast }

enum ConsensusConfidence { high, medium, low }

enum LatencyOutcome {
  verified,
  likely,
  inconclusive,
  anycast,
  rateLimited,
  failed,
}

enum ProbeMethod { icmp, tcp443, tcp80, traceroute, mtr }

enum EvidencePlane { activeRtt, ripeIpMap, bgpRouting, dbConsensus }

enum ProbeSource { globalping, checkHost }

class AdjudicationSignal {
  final EvidencePlane plane;
  final String source;
  final String summary;
  final double score;
  final int? targetGroupIndex;
  final bool supportsAnycast;

  const AdjudicationSignal({
    required this.plane,
    required this.source,
    required this.summary,
    this.score = 0.0,
    this.targetGroupIndex,
    this.supportsAnycast = false,
  });
}

class DiscoveredLocation {
  final String city;
  final String country;
  final LatLng latLng;
  final double minRttMs;
  final List<String> corroboratedBy;

  const DiscoveredLocation({
    required this.city,
    required this.country,
    required this.latLng,
    required this.minRttMs,
    this.corroboratedBy = const [],
  });

  String get displayLabel {
    final c = city.trim();
    final co = country.trim();
    if (c.isNotEmpty && co.isNotEmpty) return '$c, $co';
    if (c.isNotEmpty) return c;
    if (co.isNotEmpty) return co;
    return '${latLng.latitude.toStringAsFixed(2)}, ${latLng.longitude.toStringAsFixed(2)}';
  }
}

class ProbeEvidence {
  final String city;
  final String country;
  final double minRttMs;
  final double? distanceKm;
  final ProbeSource? source;
  final String? detail;

  const ProbeEvidence({
    required this.city,
    required this.country,
    required this.minRttMs,
    this.distanceKm,
    this.source,
    this.detail,
  });

  String get locationLabel {
    final c = city.trim();
    if (c.isNotEmpty) return c;
    final co = country.trim();
    if (co.isNotEmpty) return co;
    return 'Nearby';
  }
}

class LatencyVerification {
  final String ip;
  final LatencyOutcome outcome;
  final Map<int, ClusterVerdict> verdictsByGroupIndex;
  final Map<int, ProbeEvidence> evidenceByGroupIndex;
  final ProbeEvidence? bestEvidence;
  final int ruledOutCount;
  final DateTime measuredAt;
  final bool pingBlocked;
  final DateTime? rateLimitResetAt;
  final ProbeMethod? probeMethod;
  final List<AdjudicationSignal> signals;
  final String? routedPrefix;
  final String? originAsn;
  final DiscoveredLocation? discoveredLocation;
  final ConsensusConfidence? confidenceOverride;
  final Set<ProbeSource> probeSources;

  const LatencyVerification({
    required this.ip,
    required this.outcome,
    required this.verdictsByGroupIndex,
    this.evidenceByGroupIndex = const {},
    this.bestEvidence,
    required this.ruledOutCount,
    required this.measuredAt,
    this.pingBlocked = false,
    this.rateLimitResetAt,
    this.probeMethod,
    this.signals = const [],
    this.routedPrefix,
    this.originAsn,
    this.discoveredLocation,
    this.confidenceOverride,
    this.probeSources = const {},
  });
}

typedef AdjudicationReport = LatencyVerification;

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

typedef LatencyVerifyFn = Future<LatencyVerification> Function(
  String ip,
  List<LocationGroup> groups,
);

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
  final bool isCoarse;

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
    this.isCoarse = false,
  });

  ProviderEstimate copyWith({bool? isCoarse}) {
    return ProviderEstimate(
      providerName: providerName,
      color: color,
      ip: ip,
      city: city,
      region: region,
      country: country,
      asn: asn,
      isp: isp,
      timezone: timezone,
      latitude: latitude,
      longitude: longitude,
      latencyMs: latencyMs,
      error: error,
      isCoarse: isCoarse ?? this.isCoarse,
    );
  }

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
  final String city;
  final String region;
  final String country;
  final String displayLocation;
  final List<ProviderEstimate> providers;
  final ClusterVerdict verdict;
  final ProbeEvidence? evidence;
  final int originIndex;

  const LocationGroup({
    required this.city,
    required this.region,
    required this.country,
    required this.displayLocation,
    required this.providers,
    this.verdict = ClusterVerdict.unknown,
    this.evidence,
    this.originIndex = 0,
  });

  double get totalWeight => providers.fold<double>(
        0.0,
        (sum, p) => sum + ProviderProfiles.weightOf(p.providerName),
      );

  LocationGroup copyWith({
    String? city,
    String? region,
    String? country,
    String? displayLocation,
    List<ProviderEstimate>? providers,
    ClusterVerdict? verdict,
    ProbeEvidence? evidence,
    bool clearEvidence = false,
    int? originIndex,
  }) {
    return LocationGroup(
      city: city ?? this.city,
      region: region ?? this.region,
      country: country ?? this.country,
      displayLocation: displayLocation ?? this.displayLocation,
      providers: providers ?? this.providers,
      verdict: verdict ?? this.verdict,
      evidence: clearEvidence ? null : (evidence ?? this.evidence),
      originIndex: originIndex ?? this.originIndex,
    );
  }

  /// Unweighted majority pin for this cluster.
  LatLng? get anchorLatLng => LocationConsensus.majorityPin(providers).pin;

  /// Providers whose coordinates form the majority pin neighborhood, in original order.
  List<ProviderEstimate> get pinMembers {
    final vote = LocationConsensus.majorityPin(providers);
    if (vote.pinMemberIdx.isEmpty) return const [];
    return [
      for (var i = 0; i < providers.length; i++)
        if (vote.pinMemberIdx.contains(i)) providers[i],
    ];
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
  final int? _completedProviders;
  final int? _totalProviders;
  final bool isComplete;
  final LatencyVerification? verification;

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
    int? completedProviders,
    int? totalProviders,
    this.isComplete = true,
    this.verification,
  })  : _completedProviders = completedProviders,
        _totalProviders = totalProviders;

  int get completedProviders =>
      _completedProviders ?? ProviderProfiles.active.length;

  int get totalProviders => _totalProviders ?? ProviderProfiles.active.length;

  LookupResult copyWith({
    String? queriedTarget,
    List<ProviderEstimate>? estimates,
    List<LocationGroup>? locationGroups,
    List<ProviderEstimate>? failedProviders,
    String? consensusSummary,
    String? asnSummary,
    bool clearAsnSummary = false,
    String? detectedIp,
    String? detectedIpv6,
    bool clearDetectedIpv6 = false,
    String? selfIpv4,
    String? selfIpv6,
    bool? isCustomLookup,
    int? lookupSeq,
    int? completedProviders,
    int? totalProviders,
    bool? isComplete,
    LatencyVerification? verification,
    bool clearVerification = false,
  }) {
    return LookupResult(
      queriedTarget: queriedTarget ?? this.queriedTarget,
      estimates: estimates ?? this.estimates,
      locationGroups: locationGroups ?? this.locationGroups,
      failedProviders: failedProviders ?? this.failedProviders,
      consensusSummary: consensusSummary ?? this.consensusSummary,
      asnSummary: clearAsnSummary ? null : (asnSummary ?? this.asnSummary),
      detectedIp: detectedIp ?? this.detectedIp,
      detectedIpv6:
          clearDetectedIpv6 ? null : (detectedIpv6 ?? this.detectedIpv6),
      selfIpv4: selfIpv4 ?? this.selfIpv4,
      selfIpv6: selfIpv6 ?? this.selfIpv6,
      isCustomLookup: isCustomLookup ?? this.isCustomLookup,
      lookupSeq: lookupSeq ?? this.lookupSeq,
      completedProviders: completedProviders ?? _completedProviders,
      totalProviders: totalProviders ?? _totalProviders,
      isComplete: isComplete ?? this.isComplete,
      verification:
          clearVerification ? null : (verification ?? this.verification),
    );
  }
}
