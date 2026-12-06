import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import '../ip_geo_service.dart';
import '../location_consensus.dart';
import 'active_probe_models.dart';

class BgpLocus {
  final String label;
  final String city;
  final String country;
  final LatLng latLng;

  const BgpLocus({
    required this.label,
    required this.city,
    required this.country,
    required this.latLng,
  });
}

class GeofeedMatch {
  final String? city;
  final String? region;
  final String? country;
  final LatLng? latLng;
  final String sourceLabel;

  const GeofeedMatch({
    this.city,
    this.region,
    this.country,
    this.latLng,
    required this.sourceLabel,
  });
}

class BgpRoutingResult {
  final String? routedPrefix;
  final String? originAsn;
  final String? originHolder;
  final bool? announced;
  final GeofeedMatch? geofeedMatch;
  final BgpLocus? risDirectPeeringLocus;
  final int risDirectRrcCount;
  final BgpLocus? bgpCommunityLocus;
  final BgpLocus? peeringDbLocus;
  final List<PtrGeohint> ptrGeohints;
  final String? ptrHostname;
  final bool bgpAnycastLikely;
  final bool allFailed;

  const BgpRoutingResult({
    this.routedPrefix,
    this.originAsn,
    this.originHolder,
    this.announced,
    this.geofeedMatch,
    this.risDirectPeeringLocus,
    this.risDirectRrcCount = 0,
    this.bgpCommunityLocus,
    this.peeringDbLocus,
    this.ptrGeohints = const [],
    this.ptrHostname,
    this.bgpAnycastLikely = false,
    this.allFailed = false,
  });
}

class _PeeringDbCacheEntry {
  final String scope;
  final BgpLocus? localLocus;
  final DateTime fetchedAt;

  const _PeeringDbCacheEntry({
    required this.scope,
    required this.localLocus,
    required this.fetchedAt,
  });
}

class BgpRoutingClient {
  static const String _ripeStatBase = 'https://stat.ripe.net/data';
  static const String _peeringDbBase = 'https://www.peeringdb.com/api';
  static const Duration fastCallBudget = Duration(seconds: 3);
  static const Duration lookingGlassSoftBudget = Duration(seconds: 5);
  static const Duration peeringDbBudget = Duration(milliseconds: 2500);
  static const Duration geofeedBudget = Duration(seconds: 2);
  static const Duration peeringDbCacheTtl = Duration(hours: 24);

  static final Map<String, _PeeringDbCacheEntry> _peeringDbCache = {};

  static void clearCache() {
    _peeringDbCache.clear();
  }

  final DateTime Function() _now;

  const BgpRoutingClient({DateTime Function()? now})
      : _now = now ?? DateTime.now;

  static Map<String, String> get _headers => {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  static const Set<String> _tier1Backbones = {
    '174',
    '209',
    '701',
    '702',
    '703',
    '1239',
    '1299',
    '2914',
    '3257',
    '3320',
    '3356',
    '3491',
    '5511',
    '6453',
    '6461',
    '6762',
    '6830',
    '6939',
    '7018',
    '9002',
    '12956',
  };

  Future<BgpRoutingResult> query(
    String ip, {
    required http.Client httpClient,
    required DateTime deadline,
  }) async {
    final now = _now();
    if (!now.isBefore(deadline)) {
      return const BgpRoutingResult(allFailed: true);
    }

    final encodedIp = Uri.encodeQueryComponent(ip.trim());
    Duration capFor(Duration target) {
      final rem = deadline.difference(_now());
      if (rem <= Duration.zero) return Duration.zero;
      return target < rem ? target : rem;
    }

    Future<Map<String, dynamic>?> getJson(
      String url,
      Duration budget,
    ) async {
      final t = capFor(budget);
      if (t <= Duration.zero) return null;
      try {
        final res = await httpClient
            .get(Uri.parse(url), headers: _headers)
            .timeout(t);
        if (res.statusCode < 200 || res.statusCode >= 300) return null;
        return AdjudicationUtils.decodeMap(res.body);
      } catch (_) {
        return null;
      }
    }

    // Batch A: 5 parallel RIPEstat calls (safely below RIPEstat's 8-req/IP limit).
    final networkInfoFut = getJson(
      '$_ripeStatBase/network-info/data.json?resource=$encodedIp&sourceapp=ipgeo',
      fastCallBudget,
    );
    final prefixOverviewFut = getJson(
      '$_ripeStatBase/prefix-overview/data.json?resource=$encodedIp&sourceapp=ipgeo',
      fastCallBudget,
    );
    final whoisFut = getJson(
      '$_ripeStatBase/whois/data.json?resource=$encodedIp&sourceapp=ipgeo',
      fastCallBudget,
    );
    final rdnsFut = getJson(
      '$_ripeStatBase/reverse-dns-ip/data.json?resource=$encodedIp&sourceapp=ipgeo',
      fastCallBudget,
    );
    final lgFut = getJson(
      '$_ripeStatBase/looking-glass/data.json?resource=$encodedIp&sourceapp=ipgeo',
      lookingGlassSoftBudget,
    );

    final netAndPrefix = await Future.wait([networkInfoFut, prefixOverviewFut]);
    final netData = AdjudicationUtils.asMap(netAndPrefix[0]?['data']);
    final prefixData = AdjudicationUtils.asMap(netAndPrefix[1]?['data']);

    String? routedPrefix = IpGeoService.cleanString(netData?['prefix']) ??
        IpGeoService.cleanString(prefixData?['resource']);
    String? originAsn;
    String? originHolder;

    final netAsns = netData?['asns'];
    if (netAsns is List && netAsns.isNotEmpty) {
      originAsn = IpGeoService.normalizeAsn(netAsns.first);
    }
    final prefixAsns = prefixData?['asns'];
    if (prefixAsns is List && prefixAsns.isNotEmpty) {
      final firstAsnMap = AdjudicationUtils.asMap(prefixAsns.first);
      originAsn ??= IpGeoService.normalizeAsn(firstAsnMap?['asn']);
      originHolder = IpGeoService.cleanString(firstAsnMap?['holder']);
    }
    final announced = prefixData?['announced'] is bool
        ? prefixData!['announced'] as bool
        : null;

    // Batch B: start PeeringDB lookup in parallel with awaiting WHOIS/rDNS/LG.
    final peeringDbFut = originAsn != null
        ? _queryPeeringDb(originAsn, httpClient, deadline)
        : Future<_PeeringDbCacheEntry?>.value(null);

    final remainingBatchA = await Future.wait([whoisFut, rdnsFut, lgFut]);
    final whoisData = AdjudicationUtils.asMap(remainingBatchA[0]?['data']);
    final rdnsData = AdjudicationUtils.asMap(remainingBatchA[1]?['data']);
    final lgData = AdjudicationUtils.asMap(remainingBatchA[2]?['data']);
    final pdbEntry = await peeringDbFut;

    final allBatchFailed = netData == null &&
        prefixData == null &&
        whoisData == null &&
        rdnsData == null &&
        lgData == null;

    final geofeedMatch = await _parseWhoisGeofeed(
      ip,
      whoisData,
      httpClient,
      deadline,
    );

    String? ptrHostname;
    final ptrGeohints = <PtrGeohint>[];
    final rdnsResult = rdnsData?['result'];
    if (rdnsResult is List && rdnsResult.isNotEmpty) {
      ptrHostname = IpGeoService.cleanString(rdnsResult.first);
      if (ptrHostname != null) {
        ptrGeohints.addAll(AdjudicationUtils.extractPtrGeohints(ptrHostname));
      }
    }

    final lgParsed = _parseLookingGlass(lgData, routedPrefix: routedPrefix);

    return BgpRoutingResult(
      routedPrefix: routedPrefix,
      originAsn: originAsn,
      originHolder: originHolder,
      announced: announced,
      geofeedMatch: geofeedMatch,
      risDirectPeeringLocus: lgParsed.directLocus,
      risDirectRrcCount: lgParsed.directRrcCount,
      bgpCommunityLocus: lgParsed.communityLocus,
      peeringDbLocus: pdbEntry?.localLocus,
      ptrGeohints: ptrGeohints,
      ptrHostname: ptrHostname,
      bgpAnycastLikely: lgParsed.anycastLikely,
      allFailed: allBatchFailed && pdbEntry == null,
    );
  }

  Future<_PeeringDbCacheEntry?> _queryPeeringDb(
    String asn,
    http.Client httpClient,
    DateTime deadline,
  ) async {
    final digits = asn.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return null;

    final cached = _peeringDbCache[digits];
    if (cached != null &&
        _now().difference(cached.fetchedAt) < peeringDbCacheTtl) {
      return cached;
    }

    final rem = deadline.difference(_now());
    if (rem <= Duration.zero) return null;
    final budget = rem < peeringDbBudget ? rem : peeringDbBudget;

    try {
      final res = await httpClient
          .get(
            Uri.parse('$_peeringDbBase/net?asn=$digits&depth=2'),
            headers: _headers,
          )
          .timeout(budget);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = AdjudicationUtils.decodeMap(res.body);
      final dataList = body?['data'];
      if (dataList is! List || dataList.isEmpty) return null;
      final net = AdjudicationUtils.asMap(dataList.first);
      if (net == null) return null;

      final scope =
          (IpGeoService.cleanString(net['info_scope']) ?? '').trim();
      final normScope = scope.toLowerCase();

      BgpLocus? locus;
      // Strict 3-part scope gate: skip Global, Not Disclosed, or empty scope.
      if (normScope.isNotEmpty &&
          normScope != 'global' &&
          normScope != 'not disclosed') {
        final hubs = <GeoHub>[];
        void collectFromList(dynamic listRaw) {
          if (listRaw is! List) return;
          for (final item in listRaw) {
            final m = AdjudicationUtils.asMap(item);
            if (m == null) continue;
            final city = IpGeoService.cleanString(m['city']);
            final country = IpGeoService.cleanString(m['country']);
            final hub = AdjudicationUtils.hubForCityCountry(city, country);
            if (hub != null) hubs.add(hub);
          }
        }

        collectFromList(net['netfac_set']);
        collectFromList(net['netixlan_set']);

        if (hubs.isNotEmpty &&
            AdjudicationUtils.allPointsWithinRadiusKm(
              hubs.map((h) => h.latLng).toList(),
              maxRadiusKm: 500.0,
            )) {
          final first = hubs.first;
          locus = BgpLocus(
            label: '${first.city}, ${first.country}',
            city: first.city,
            country: first.country,
            latLng: AdjudicationUtils.centroid(
              hubs.map((h) => h.latLng).toList(),
            ),
          );
        }
      }

      final entry = _PeeringDbCacheEntry(
        scope: scope,
        localLocus: locus,
        fetchedAt: _now(),
      );
      _peeringDbCache[digits] = entry;
      return entry;
    } catch (_) {
      return null;
    }
  }

  Future<GeofeedMatch?> _parseWhoisGeofeed(
    String targetIp,
    Map<String, dynamic>? whoisData,
    http.Client httpClient,
    DateTime deadline,
  ) async {
    if (whoisData == null) return null;
    final recordsRaw = whoisData['records'];
    if (recordsRaw is! List) return null;

    LatLng? inlineGeoloc;
    String? geofeedUrl;

    for (final rec in recordsRaw) {
      if (rec is! List) continue;
      for (final item in rec) {
        final kv = AdjudicationUtils.asMap(item);
        if (kv == null) continue;
        final key = (IpGeoService.cleanString(kv['key']) ?? '').toLowerCase();
        final value = IpGeoService.cleanString(kv['value']) ?? '';
        if (value.isEmpty) continue;

        if (key == 'geoloc') {
          final parts = value.split(RegExp(r'[\s,]+'));
          if (parts.length >= 2) {
            final lat = double.tryParse(parts[0]);
            final lng = double.tryParse(parts[1]);
            if (isValidGeoCoordinatePair(lat, lng)) {
              inlineGeoloc = LatLng(lat!, lng!);
            }
          }
        } else if (key == 'geofeed' ||
            (key == 'remarks' && value.toLowerCase().contains('geofeed'))) {
          final match = RegExp(r'https://\S+', caseSensitive: false)
              .firstMatch(value);
          if (match != null) {
            geofeedUrl ??= match.group(0);
          }
        }
      }
    }

    if (inlineGeoloc != null) {
      return GeofeedMatch(
        latLng: inlineGeoloc,
        sourceLabel: 'RIPE geoloc:',
      );
    }

    if (geofeedUrl == null) return null;
    final rem = deadline.difference(_now());
    if (rem <= const Duration(milliseconds: 300)) return null;
    final cap = rem < geofeedBudget ? rem : geofeedBudget;

    try {
      final res = await httpClient
          .get(Uri.parse(geofeedUrl), headers: const {'Accept': 'text/csv,text/plain'})
          .timeout(cap);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;

      var bestPrefixLen = -1;
      GeofeedMatch? bestMatch;
      final lines = res.body.split(RegExp(r'\r?\n'));
      for (final rawLine in lines) {
        final line = rawLine.split('#').first.trim();
        if (line.isEmpty) continue;
        final cols = line.split(',');
        if (cols.length < 2) continue;
        final prefix = cols[0].trim();
        final prefixLen = AdjudicationUtils.ipMatchesCidr(targetIp, prefix);
        if (prefixLen == null || prefixLen <= bestPrefixLen) continue;

        final cc = cols.length > 1 ? IpGeoService.cleanString(cols[1]) : null;
        final region = cols.length > 2 ? IpGeoService.cleanString(cols[2]) : null;
        final city = cols.length > 3 ? IpGeoService.cleanString(cols[3]) : null;
        if (cc == null && city == null) continue;

        final coord = AdjudicationUtils.lookupCheckHostCityCoord(cc, city);
        bestPrefixLen = prefixLen;
        bestMatch = GeofeedMatch(
          city: city,
          region: region,
          country: cc,
          latLng: coord,
          sourceLabel: 'RFC 8805 geofeed ($prefix)',
        );
      }
      return bestMatch;
    } catch (_) {
      return null;
    }
  }

  ({
    BgpLocus? directLocus,
    int directRrcCount,
    BgpLocus? communityLocus,
    bool anycastLikely,
  }) _parseLookingGlass(
    Map<String, dynamic>? lgData, {
    String? routedPrefix,
  }) {
    if (lgData == null) {
      return (
        directLocus: null,
        directRrcCount: 0,
        communityLocus: null,
        anycastLikely: false,
      );
    }
    final rrcsRaw = lgData['rrcs'];
    if (rrcsRaw is! List) {
      return (
        directLocus: null,
        directRrcCount: 0,
        communityLocus: null,
        anycastLikely: false,
      );
    }

    final directHubs = <GeoHub>[];
    final directRrcIds = <String>{};
    final communityHubs = <GeoHub>[];
    final nonTier1UpstreamByContinent = <String, Set<String>>{};

    for (final item in rrcsRaw) {
      final rrcMap = AdjudicationUtils.asMap(item);
      if (rrcMap == null) continue;
      final rrcId =
          (IpGeoService.cleanString(rrcMap['rrc']) ?? '').toUpperCase();
      final locStr = IpGeoService.cleanString(rrcMap['location']);
      final hub = kRisCollectorLocations[rrcId] ?? _hubFromRrcLocation(locStr);
      final peersRaw = rrcMap['peers'];
      if (peersRaw is! List) continue;

      for (final peerItem in peersRaw) {
        final peer = AdjudicationUtils.asMap(peerItem);
        if (peer == null) continue;

        final pathStr = IpGeoService.cleanString(peer['as_path']) ?? '';
        final dedupPath = <String>[];
        for (final tok in pathStr.split(RegExp(r'\s+'))) {
          if (tok.isEmpty) continue;
          if (dedupPath.isEmpty || dedupPath.last != tok) {
            dedupPath.add(tok);
          }
        }

        if (dedupPath.length == 1 && hub != null) {
          if (directRrcIds.add(rrcId)) {
            directHubs.add(hub);
          }
        } else if (dedupPath.length >= 2 && hub != null && hub.continent.isNotEmpty) {
          final immediateUpstream = dedupPath[dedupPath.length - 2];
          if (!_tier1Backbones.contains(immediateUpstream)) {
            nonTier1UpstreamByContinent
                .putIfAbsent(hub.continent, () => <String>{})
                .add(immediateUpstream);
          }
        }

        final commInfo = peer['community_info'];
        if (commInfo is List) {
          for (final ciItem in commInfo) {
            final ci = AdjudicationUtils.asMap(ciItem);
            final desc = IpGeoService.cleanString(ci?['description']);
            if (desc == null) continue;
            final hints = AdjudicationUtils.extractPtrGeohints(
              desc.replaceAll(RegExp(r'[\s,/()]+'), '.'),
            );
            for (final h in hints) {
              communityHubs.add(h.hub);
            }
          }
        }
      }
    }

    var anycastLikely = false;
    BgpLocus? directLocus;

    if (directHubs.isNotEmpty) {
      final directPts = directHubs.map((h) => h.latLng).toList();
      final continents = directHubs
          .map((h) => h.continent)
          .where((c) => c.isNotEmpty)
          .toSet();
      if (AdjudicationUtils.allPointsWithinRadiusKm(directPts, maxRadiusKm: 500.0)) {
        final first = directHubs.first;
        directLocus = BgpLocus(
          label: '${first.city}, ${first.country}',
          city: first.city,
          country: first.country,
          latLng: AdjudicationUtils.centroid(directPts),
        );
      } else if (continents.length >= 2 && _maxSpreadKm(directPts) > 2000.0) {
        anycastLikely = true;
      }
    }

    // Specific /24 (IPv4) or /48 (IPv6) with distinct regional non-Tier-1 upstreams on >= 3 continents.
    if (!anycastLikely &&
        _isSmallEdgePrefix(routedPrefix) &&
        nonTier1UpstreamByContinent.length >= 3) {
      final allUpstreams = nonTier1UpstreamByContinent.values.expand((s) => s).toSet();
      if (allUpstreams.length >= 3) {
        anycastLikely = true;
      }
    }

    BgpLocus? communityLocus;
    if (communityHubs.length >= 2) {
      // Find majority 500km bucket and verify >= 80% convergence.
      List<GeoHub>? bestBucket;
      for (final seed in communityHubs) {
        final bucket = communityHubs
            .where(
              (other) =>
                  LocationConsensus.distanceKm(seed.latLng, other.latLng) <= 500.0,
            )
            .toList();
        if (bestBucket == null || bucket.length > bestBucket.length) {
          bestBucket = bucket;
        }
      }
      if (bestBucket != null &&
          bestBucket.length / communityHubs.length >= 0.8) {
        final first = bestBucket.first;
        communityLocus = BgpLocus(
          label: '${first.city}, ${first.country}',
          city: first.city,
          country: first.country,
          latLng: AdjudicationUtils.centroid(
            bestBucket.map((h) => h.latLng).toList(),
          ),
        );
      } else {
        final commContinents = communityHubs
            .map((h) => h.continent)
            .where((c) => c.isNotEmpty)
            .toSet();
        if (commContinents.length >= 2) {
          anycastLikely = true;
        }
      }
    }

    return (
      directLocus: directLocus,
      directRrcCount: directRrcIds.length,
      communityLocus: communityLocus,
      anycastLikely: anycastLikely,
    );
  }

  static GeoHub? _hubFromRrcLocation(String? locStr) {
    if (locStr == null || locStr.isEmpty) return null;
    final parts = locStr.split(',').map((s) => s.trim()).toList();
    if (parts.length < 2) return null;
    return AdjudicationUtils.hubForCityCountry(parts[0], parts.last);
  }

  static double _maxSpreadKm(List<LatLng> pts) {
    var best = 0.0;
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final d = LocationConsensus.distanceKm(pts[i], pts[j]);
        if (d > best) best = d;
      }
    }
    return best;
  }

  static bool _isSmallEdgePrefix(String? prefix) {
    if (prefix == null) return false;
    final parts = prefix.split('/');
    if (parts.length != 2) return false;
    final len = int.tryParse(parts[1]);
    if (len == null) return false;
    return prefix.contains(':') ? len >= 48 : len >= 24;
  }
}
