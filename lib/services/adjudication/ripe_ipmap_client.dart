import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import '../ip_geo_service.dart';
import 'active_probe_models.dart';

class IpMapResult {
  final String? city;
  final String? country;
  final String? countryCode;
  final LatLng? latLng;
  final List<String> activeEngines;
  final double metroScore;
  final bool simpleAnycast;
  final int latencyClusters;
  final bool isAnycast;
  final String? ptr;
  final bool hasReverseDnsEngine;
  final bool httpFailed;

  const IpMapResult({
    this.city,
    this.country,
    this.countryCode,
    this.latLng,
    this.activeEngines = const [],
    this.metroScore = 0.0,
    this.simpleAnycast = false,
    this.latencyClusters = 0,
    this.isAnycast = false,
    this.ptr,
    this.hasReverseDnsEngine = false,
    this.httpFailed = false,
  });

  bool get hasLocation => latLng != null;
}

class RipeIpMapClient {
  static const String _baseUrl = 'https://ipmap-api.ripe.net/v1/locate';
  static const Duration defaultBudget = Duration(seconds: 3);

  const RipeIpMapClient();

  static Map<String, String> get _headers => {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  Future<IpMapResult> locate(
    String ip, {
    required http.Client httpClient,
    Duration timeout = defaultBudget,
  }) async {
    if (timeout <= Duration.zero) {
      return const IpMapResult(httpFailed: true);
    }

    http.Response res;
    try {
      final encodedIp = Uri.encodeComponent(ip.trim());
      res = await httpClient
          .get(
            Uri.parse('$_baseUrl/$encodedIp/best?client=ipgeo'),
            headers: _headers,
          )
          .timeout(timeout);
    } catch (_) {
      return const IpMapResult(httpFailed: true);
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      return const IpMapResult(httpFailed: true);
    }

    final jsonMap = AdjudicationUtils.decodeMap(res.body);
    if (jsonMap == null) {
      return const IpMapResult(httpFailed: true);
    }

    final locMap = AdjudicationUtils.asMap(jsonMap['location']);
    final lat = IpGeoService.parseCoord(locMap?['latitude']);
    final lng = IpGeoService.parseCoord(locMap?['longitude']);
    final latLng = isValidGeoCoordinatePair(lat, lng) ? LatLng(lat!, lng!) : null;
    final city = IpGeoService.cleanString(locMap?['cityName']);
    final country = IpGeoService.cleanString(locMap?['countryName']);
    final countryCode = IpGeoService.cleanString(locMap?['countryCodeAlpha2']);

    final metadata = AdjudicationUtils.asMap(jsonMap['metadata']);
    final service = AdjudicationUtils.asMap(metadata?['service']);
    final contributions = AdjudicationUtils.asMap(service?['contributions']);
    Map<String, dynamic>? ipContrib = AdjudicationUtils.asMap(contributions?[ip]);
    if (ipContrib == null && contributions != null && contributions.isNotEmpty) {
      ipContrib = AdjudicationUtils.asMap(contributions.values.first);
    }

    final enginesRaw = ipContrib?['engines'];
    final activeEngines = <String>[];
    var simpleAnycast = false;
    var latencyAnycast = false;
    var latencyClusters = 0;
    String? ptr;
    var hasIxp = false;
    var hasSingleClusterLatency = false;
    var hasCrowdsourced = false;
    var hasReverseDns = false;
    var hasWorlds = false;

    if (enginesRaw is List) {
      for (final item in enginesRaw) {
        final eng = AdjudicationUtils.asMap(item);
        if (eng == null) continue;
        final name = (IpGeoService.cleanString(eng['engine']) ?? '').toLowerCase();
        final isEmpty = eng['empty'] == true;
        final engMeta = AdjudicationUtils.asMap(eng['metadata']);

        if (name == 'simple-anycast') {
          if (engMeta?['anycast'] == true) {
            simpleAnycast = true;
          }
        } else if (name == 'latency' || name == 'single-radius') {
          final clusters =
              AdjudicationUtils.parseNum(engMeta?['numClusters'])?.round() ?? 0;
          if (clusters > latencyClusters) {
            latencyClusters = clusters;
          }
          if (engMeta?['anycast'] == true) {
            latencyAnycast = true;
          }
        } else if (name == 'reverse-dns') {
          ptr = IpGeoService.cleanString(engMeta?['ptr']) ?? ptr;
        }

        if (!isEmpty && name.isNotEmpty) {
          activeEngines.add(name);
          if (name == 'ixp') hasIxp = true;
          if (name == 'crowdsourced') hasCrowdsourced = true;
          if (name == 'reverse-dns') hasReverseDns = true;
          if (name == 'worlds') hasWorlds = true;
          if (name == 'latency' || name == 'single-radius') {
            final clusters =
                AdjudicationUtils.parseNum(engMeta?['numClusters'])?.round() ?? 1;
            if (clusters == 1 && engMeta?['anycast'] != true) {
              hasSingleClusterLatency = true;
            }
          }
        }
      }
    }

    // Check alternatives for intercontinental spread when numClusters >= 3.
    final altContinents = <String>{};
    if (countryCode != null) {
      final cont = AdjudicationUtils.countryToContinent(countryCode);
      if (cont != null) altContinents.add(cont);
    }
    final altsRaw = jsonMap['alternatives'];
    if (altsRaw is List) {
      for (final item in altsRaw) {
        final alt = AdjudicationUtils.asMap(item);
        final id = IpGeoService.cleanString(alt?['id']);
        if (id == null) continue;
        final match = RegExp(r'-([A-Z]{2})-').firstMatch(id);
        if (match != null) {
          final cont = AdjudicationUtils.countryToContinent(match.group(1)!);
          if (cont != null) altContinents.add(cont);
        }
      }
    }

    final isAnycast = simpleAnycast ||
        (latencyAnycast && latencyClusters >= 3 && altContinents.length >= 2);

    var metroScore = 0.0;
    if (latLng != null) {
      if (hasIxp || hasSingleClusterLatency) {
        metroScore = 3.0;
      } else if (hasCrowdsourced || hasReverseDns) {
        metroScore = 2.0;
      } else if (hasWorlds || activeEngines.isNotEmpty) {
        metroScore = 1.0;
      }
    }

    return IpMapResult(
      city: city,
      country: country,
      countryCode: countryCode,
      latLng: latLng,
      activeEngines: activeEngines,
      metroScore: metroScore,
      simpleAnycast: simpleAnycast,
      latencyClusters: latencyClusters,
      isAnycast: isAnycast,
      ptr: ptr,
      hasReverseDnsEngine: hasReverseDns,
    );
  }
}
