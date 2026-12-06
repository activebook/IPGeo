import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import '../ip_geo_service.dart';
import 'active_probe_models.dart';

class GlobalpingProbeClient {
  static const String _measurementsUrl =
      'https://api.globalping.io/v1/measurements';
  static const Duration icmpStageBudget = Duration(seconds: 4);
  static const Duration tcp443StageBudget = Duration(seconds: 3);
  static const Duration tcp80StageBudget = Duration(seconds: 3);
  static const Duration tracerouteStageBudget = Duration(seconds: 5);

  final Duration pollInterval;
  final DateTime Function() _now;

  const GlobalpingProbeClient({
    this.pollInterval = const Duration(milliseconds: 500),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static Map<String, String> get _postHeaders => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  static Map<String, String> get _getHeaders => {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  Future<ActiveEngineWaveResult> runWave1Icmp({
    required String ip,
    required List<LocationGroup> groups,
    required List<int> candidateIndices,
    required http.Client httpClient,
    required DateTime deadline,
  }) async {
    final locs = _buildLocations(groups, candidateIndices, includeFallback: true);
    if (locs.primary.isEmpty) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        noProbesFound: true,
      );
    }

    final stageNow = _now();
    final budgetEnd = stageNow.add(icmpStageBudget);
    final stageDeadline = deadline.isBefore(budgetEnd) ? deadline : budgetEnd;
    if (!stageNow.isBefore(stageDeadline)) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        httpFailed: true,
      );
    }

    final attempt = await _executeMeasurement(
      ip: ip,
      httpClient: httpClient,
      deadline: stageDeadline,
      locations: locs.primary,
      countryOnlyLocations: locs.countryOnly,
      type: 'ping',
      method: ProbeMethod.icmp,
      measurementOptions: const {'packets': 3},
    );

    return ActiveEngineWaveResult(
      source: ProbeSource.globalping,
      probes: attempt.probes,
      winningMethod: attempt.probes.isNotEmpty ? ProbeMethod.icmp : null,
      finishedLoss100Count: attempt.finishedLoss100Count,
      rateLimited: attempt.rateLimited,
      rateLimitResetAt: attempt.rateLimitResetAt,
      noProbesFound: attempt.noProbesFound,
      httpFailed: attempt.httpFailed,
    );
  }

  Future<ActiveEngineWaveResult> runWave2Cascade({
    required String ip,
    required List<LocationGroup> groups,
    required List<int> candidateIndices,
    required http.Client httpClient,
    required DateTime deadline,
  }) async {
    final locs =
        _buildLocations(groups, candidateIndices, includeFallback: false);
    if (locs.primary.isEmpty) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        noProbesFound: true,
      );
    }

    const stages = [
      (
        method: ProbeMethod.tcp443,
        type: 'ping',
        budget: tcp443StageBudget,
        options: <String, dynamic>{'packets': 2, 'protocol': 'TCP', 'port': 443},
      ),
      (
        method: ProbeMethod.tcp80,
        type: 'ping',
        budget: tcp80StageBudget,
        options: <String, dynamic>{'packets': 2, 'protocol': 'TCP', 'port': 80},
      ),
      (
        method: ProbeMethod.traceroute,
        type: 'traceroute',
        budget: tracerouteStageBudget,
        options: <String, dynamic>{'protocol': 'ICMP'},
      ),
    ];

    var totalLoss = 0;
    var anyHttpFailed = false;
    var anyNoProbes = false;

    for (final stage in stages) {
      final now = _now();
      if (!now.isBefore(deadline)) break;
      final budgetEnd = now.add(stage.budget);
      final stageDeadline = deadline.isBefore(budgetEnd) ? deadline : budgetEnd;
      if (!now.isBefore(stageDeadline)) break;

      final attempt = await _executeMeasurement(
        ip: ip,
        httpClient: httpClient,
        deadline: stageDeadline,
        locations: locs.primary,
        countryOnlyLocations: locs.countryOnly,
        type: stage.type,
        method: stage.method,
        measurementOptions: stage.options,
      );

      if (attempt.rateLimited) {
        return ActiveEngineWaveResult(
          source: ProbeSource.globalping,
          rateLimited: true,
          rateLimitResetAt: attempt.rateLimitResetAt,
        );
      }

      totalLoss += attempt.finishedLoss100Count;
      anyHttpFailed = anyHttpFailed || attempt.httpFailed;
      anyNoProbes = anyNoProbes || attempt.noProbesFound;

      if (attempt.probes.isNotEmpty) {
        return ActiveEngineWaveResult(
          source: ProbeSource.globalping,
          probes: attempt.probes,
          winningMethod: stage.method,
          finishedLoss100Count: totalLoss,
          httpFailed: anyHttpFailed,
        );
      }

      if (attempt.finishedLoss100Count == 0) {
        break;
      }
    }

    return ActiveEngineWaveResult(
      source: ProbeSource.globalping,
      finishedLoss100Count: totalLoss,
      noProbesFound: anyNoProbes,
      httpFailed: anyHttpFailed,
    );
  }

  ({
    List<Map<String, dynamic>> primary,
    List<Map<String, dynamic>> countryOnly,
  }) _buildLocations(
    List<LocationGroup> groups,
    List<int> candidateIndices, {
    required bool includeFallback,
  }) {
    final primary = <Map<String, dynamic>>[];
    final countryOnly = <Map<String, dynamic>>[];
    final seenPrimary = <String>{};
    final seenCountry = <String>{};

    void addLoc(
      List<Map<String, dynamic>> list,
      Set<String> seen,
      String magic,
    ) {
      final trimmed = magic.trim();
      if (trimmed.isEmpty) return;
      if (seen.add(trimmed.toLowerCase())) {
        list.add({'magic': trimmed, 'limit': 1});
      }
    }

    for (final idx in candidateIndices) {
      final g = groups[idx];
      final city = g.city.trim();
      final country = g.country.trim();
      if (city.isNotEmpty && country.isNotEmpty) {
        addLoc(primary, seenPrimary, '$city, $country');
        if (includeFallback) {
          addLoc(primary, seenPrimary, country);
        }
        addLoc(countryOnly, seenCountry, country);
      } else if (city.isNotEmpty) {
        addLoc(primary, seenPrimary, city);
      } else if (country.isNotEmpty) {
        addLoc(primary, seenPrimary, country);
        addLoc(countryOnly, seenCountry, country);
      }
    }

    return (primary: primary, countryOnly: countryOnly);
  }

  Future<ActiveEngineWaveResult> _executeMeasurement({
    required String ip,
    required http.Client httpClient,
    required DateTime deadline,
    required List<Map<String, dynamic>> locations,
    required List<Map<String, dynamic>> countryOnlyLocations,
    required String type,
    required ProbeMethod method,
    required Map<String, dynamic> measurementOptions,
  }) async {
    Future<http.Response?> postLocations(List<Map<String, dynamic>> locs) async {
      final rem = deadline.difference(_now());
      if (rem <= Duration.zero) return null;
      return httpClient
          .post(
            Uri.parse(_measurementsUrl),
            headers: _postHeaders,
            body: jsonEncode({
              'type': type,
              'target': ip,
              'locations': locs,
              'measurementOptions': measurementOptions,
            }),
          )
          .timeout(rem);
    }

    http.Response? postRes;
    try {
      postRes = await postLocations(locations);
      if (postRes == null) {
        return const ActiveEngineWaveResult(
          source: ProbeSource.globalping,
          httpFailed: true,
        );
      }

      if (postRes.statusCode == 422 &&
          countryOnlyLocations.isNotEmpty &&
          _locationsListDiffer(locations, countryOnlyLocations)) {
        postRes = await postLocations(countryOnlyLocations);
        if (postRes == null) {
          return const ActiveEngineWaveResult(
            source: ProbeSource.globalping,
            httpFailed: true,
          );
        }
      }
    } catch (_) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        httpFailed: true,
      );
    }

    if (postRes.statusCode == 429) {
      return ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        rateLimited: true,
        rateLimitResetAt:
            AdjudicationUtils.parseRateLimitReset(postRes.headers, _now()),
      );
    }

    if (postRes.statusCode == 422) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        noProbesFound: true,
      );
    }

    if (postRes.statusCode < 200 || postRes.statusCode >= 300) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        httpFailed: true,
      );
    }

    final postJson = AdjudicationUtils.decodeMap(postRes.body);
    final id = IpGeoService.cleanString(postJson?['id']);
    if (id == null) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.globalping,
        httpFailed: true,
      );
    }

    List<dynamic> lastResults = const [];
    var hadHttpError = false;

    while (true) {
      final rem = deadline.difference(_now());
      if (rem <= Duration.zero) break;

      http.Response getRes;
      try {
        getRes = await httpClient
            .get(Uri.parse('$_measurementsUrl/$id'), headers: _getHeaders)
            .timeout(rem);
      } catch (_) {
        hadHttpError = lastResults.isEmpty;
        break;
      }

      if (getRes.statusCode == 429) {
        return ActiveEngineWaveResult(
          source: ProbeSource.globalping,
          rateLimited: true,
          rateLimitResetAt:
              AdjudicationUtils.parseRateLimitReset(getRes.headers, _now()),
        );
      }

      if (getRes.statusCode == 200) {
        final data = AdjudicationUtils.decodeMap(getRes.body);
        if (data != null) {
          final resultsRaw = data['results'];
          if (resultsRaw is List) {
            lastResults = resultsRaw;
          }
          final status =
              IpGeoService.cleanString(data['status'])?.toLowerCase();
          if (status == 'finished') {
            break;
          }
        }
      } else {
        hadHttpError = lastResults.isEmpty;
        break;
      }

      final afterRem = deadline.difference(_now());
      if (afterRem <= Duration.zero) break;
      final sleepFor = pollInterval < afterRem ? pollInterval : afterRem;
      if (sleepFor > Duration.zero) {
        await Future<void>.delayed(sleepFor);
      }
    }

    return type == 'traceroute'
        ? _parseTracerouteResults(ip, lastResults, hadHttpError: hadHttpError)
        : _parsePingResults(
            lastResults,
            method: method,
            hadHttpError: hadHttpError,
          );
  }

  ActiveEngineWaveResult _parsePingResults(
    List<dynamic> lastResults, {
    required ProbeMethod method,
    required bool hadHttpError,
  }) {
    final validProbes = <ActiveProbe>[];
    var finishedLoss100Count = 0;

    for (final item in lastResults) {
      final itemMap = AdjudicationUtils.asMap(item);
      if (itemMap == null) continue;
      final probeMap = AdjudicationUtils.asMap(itemMap['probe']);
      final resultMap = AdjudicationUtils.asMap(itemMap['result']);
      if (probeMap == null || resultMap == null) continue;

      final resultStatus =
          IpGeoService.cleanString(resultMap['status'])?.toLowerCase();
      if (resultStatus == 'in-progress') continue;

      final statsMap = AdjudicationUtils.asMap(resultMap['stats']);
      if (statsMap == null) continue;

      final lat = IpGeoService.parseCoord(probeMap['latitude']);
      final lng = IpGeoService.parseCoord(probeMap['longitude']);
      if (!isValidGeoCoordinatePair(lat, lng)) continue;

      final loss = AdjudicationUtils.parseNum(statsMap['loss']);
      final minRtt = AdjudicationUtils.parseNum(statsMap['min']);
      if ((loss != null && loss >= 100.0) || minRtt == null || minRtt < 0) {
        finishedLoss100Count++;
        continue;
      }

      validProbes.add(
        ActiveProbe(
          source: ProbeSource.globalping,
          method: method,
          city: IpGeoService.cleanString(probeMap['city']) ?? '',
          country: IpGeoService.cleanString(probeMap['country']) ?? '',
          latLng: LatLng(lat!, lng!),
          minRttMs: minRtt,
          quantizationSlackKm: 50.0,
          reachedTarget: true,
        ),
      );
    }

    return ActiveEngineWaveResult(
      source: ProbeSource.globalping,
      probes: validProbes,
      winningMethod: validProbes.isNotEmpty ? method : null,
      finishedLoss100Count: finishedLoss100Count,
      httpFailed: hadHttpError,
    );
  }

  ActiveEngineWaveResult _parseTracerouteResults(
    String targetIp,
    List<dynamic> lastResults, {
    required bool hadHttpError,
  }) {
    final validProbes = <ActiveProbe>[];
    var finishedLoss100Count = 0;

    for (final item in lastResults) {
      final itemMap = AdjudicationUtils.asMap(item);
      if (itemMap == null) continue;
      final probeMap = AdjudicationUtils.asMap(itemMap['probe']);
      final resultMap = AdjudicationUtils.asMap(itemMap['result']);
      if (probeMap == null || resultMap == null) continue;

      final resultStatus =
          IpGeoService.cleanString(resultMap['status'])?.toLowerCase();
      if (resultStatus == 'in-progress') continue;

      final lat = IpGeoService.parseCoord(probeMap['latitude']);
      final lng = IpGeoService.parseCoord(probeMap['longitude']);
      if (!isValidGeoCoordinatePair(lat, lng)) continue;

      final city = IpGeoService.cleanString(probeMap['city']) ?? '';
      final country = IpGeoService.cleanString(probeMap['country']) ?? '';

      final hopsRaw = resultMap['hops'];
      if (hopsRaw is! List || hopsRaw.isEmpty) {
        finishedLoss100Count++;
        continue;
      }

      var reached = false;
      double? reachedRtt;
      var reachedHopNumber = 0;
      String? reachedAddr;
      String? reachedPtr;

      String? lastPublicHopAddr;
      String? lastPublicHopPtr;
      double? lastPublicMinRtt;
      var lastPublicHopNumber = 0;

      for (var idx = 0; idx < hopsRaw.length; idx++) {
        final hopNumber = idx + 1;
        final hopMap = AdjudicationUtils.asMap(hopsRaw[idx]);
        if (hopMap == null) continue;

        final timingsRaw = hopMap['timings'];
        double? hopMinRtt;
        if (timingsRaw is List) {
          for (final timing in timingsRaw) {
            final tMap = AdjudicationUtils.asMap(timing);
            final rtt = AdjudicationUtils.parseNum(tMap?['rtt']);
            if (rtt != null && rtt > 0) {
              if (hopMinRtt == null || rtt < hopMinRtt) {
                hopMinRtt = rtt;
              }
            }
          }
        }
        if (hopMinRtt == null) continue;

        final addr = IpGeoService.cleanString(hopMap['resolvedAddress']);
        final ptr = IpGeoService.cleanString(hopMap['resolvedHostname']);
        if (addr != null && AdjudicationUtils.sameIp(addr, targetIp)) {
          reached = true;
          reachedRtt = hopMinRtt;
          reachedHopNumber = hopNumber;
          reachedAddr = addr;
          reachedPtr = ptr;
          break;
        }
        if (addr != null &&
            IpGeoService.isValidIp(addr) &&
            !IpGeoService.isPrivateOrReservedIp(addr)) {
          lastPublicHopAddr = addr;
          lastPublicHopPtr = ptr;
          lastPublicMinRtt = hopMinRtt;
          lastPublicHopNumber = hopNumber;
        }
      }

      if (reached) {
        validProbes.add(
          ActiveProbe(
            source: ProbeSource.globalping,
            method: ProbeMethod.traceroute,
            city: city,
            country: country,
            latLng: LatLng(lat!, lng!),
            minRttMs: reachedRtt!,
            quantizationSlackKm: 50.0,
            reachedTarget: true,
            hopNumber: reachedHopNumber,
            borderIp: reachedAddr,
            borderPtr: reachedPtr,
          ),
        );
      } else if (lastPublicHopAddr != null &&
          lastPublicMinRtt != null &&
          lastPublicHopNumber >= 3) {
        validProbes.add(
          ActiveProbe(
            source: ProbeSource.globalping,
            method: ProbeMethod.traceroute,
            city: city,
            country: country,
            latLng: LatLng(lat!, lng!),
            minRttMs: lastPublicMinRtt,
            quantizationSlackKm: 50.0,
            reachedTarget: false,
            hopNumber: lastPublicHopNumber,
            borderIp: lastPublicHopAddr,
            borderPtr: lastPublicHopPtr,
          ),
        );
      } else {
        finishedLoss100Count++;
      }
    }

    return ActiveEngineWaveResult(
      source: ProbeSource.globalping,
      probes: validProbes,
      winningMethod: validProbes.isNotEmpty ? ProbeMethod.traceroute : null,
      finishedLoss100Count: finishedLoss100Count,
      httpFailed: hadHttpError,
    );
  }

  static bool _locationsListDiffer(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if ((a[i]['magic'] ?? '').toString().toLowerCase() !=
          (b[i]['magic'] ?? '').toString().toLowerCase()) {
        return true;
      }
    }
    return false;
  }
}
