import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import '../ip_geo_service.dart';
import 'active_probe_models.dart';

class CheckHostClient {
  static const String _baseUrl = 'https://api.check-host.cc';
  static const Duration wave1Budget = Duration(milliseconds: 4500);
  static const Duration tcp443StageBudget = Duration(milliseconds: 3500);
  static const Duration tcp80StageBudget = Duration(seconds: 3);
  static const Duration mtrStageBudget = Duration(seconds: 5);
  static const Duration locationsCacheTtl = Duration(hours: 24);
  static const int _fallbackExpectedNodes = 56;

  static int? _cachedExpectedNodes;
  static DateTime? _cachedAt;

  static void clearCache() {
    _cachedExpectedNodes = null;
    _cachedAt = null;
  }

  final Duration pollInterval;
  final DateTime Function() _now;

  const CheckHostClient({
    this.pollInterval = const Duration(milliseconds: 400),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  // Web preflight on api.check-host.cc only permits content-type and accept.
  static Map<String, String> get _postHeaders => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  static Map<String, String> get _getHeaders => {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  static bool isTorNode(String nodeKey, Map<String, dynamic> nodeMap) {
    final code =
        (IpGeoService.cleanString(nodeMap['countryCode']) ?? '').toUpperCase();
    final cont =
        (IpGeoService.cleanString(nodeMap['continent']) ?? '').toUpperCase();
    final city =
        (IpGeoService.cleanString(nodeMap['city']) ?? '').toLowerCase();
    final key = nodeKey.toUpperCase();
    return code == 'T1' ||
        cont == 'AN' ||
        city == 'onion' ||
        key.startsWith('T1-');
  }

  static bool isSatelliteNode(String nodeKey, Map<String, dynamic> nodeMap) {
    final fields = [
      nodeKey,
      IpGeoService.cleanString(nodeMap['isp']) ?? '',
      IpGeoService.cleanString(nodeMap['datacenter']) ?? '',
      IpGeoService.cleanString(nodeMap['hostname']) ?? '',
    ];
    for (final f in fields) {
      if (f.toLowerCase().contains('starlink')) return true;
    }
    return false;
  }

  static LatLng? resolveNodeCoords(Map<String, dynamic> nodeMap) {
    final lat = IpGeoService.parseCoord(nodeMap['latitude']);
    final lng = IpGeoService.parseCoord(nodeMap['longitude']);
    if (isValidGeoCoordinatePair(lat, lng)) {
      return LatLng(lat!, lng!);
    }
    final countryCode = IpGeoService.cleanString(nodeMap['countryCode']);
    final country = IpGeoService.cleanString(nodeMap['country']);
    final city = IpGeoService.cleanString(nodeMap['city']);
    return AdjudicationUtils.lookupCheckHostCityCoord(
      countryCode ?? country,
      city,
    );
  }

  Future<void> _warmLocationsCatalog(
    http.Client httpClient,
    DateTime deadline,
  ) async {
    final now = _now();
    if (_cachedExpectedNodes != null &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < locationsCacheTtl) {
      return;
    }
    final rem = deadline.difference(now);
    if (rem <= const Duration(milliseconds: 500)) return;
    final cap = rem < const Duration(seconds: 2)
        ? rem
        : const Duration(seconds: 2);
    try {
      final res = await httpClient
          .get(Uri.parse('$_baseUrl/locations'), headers: _getHeaders)
          .timeout(cap);
      if (res.statusCode == 200) {
        final jsonMap = AdjudicationUtils.decodeMap(res.body);
        final list = jsonMap?['locationlist'];
        if (list is List && list.isNotEmpty) {
          var nonTor = 0;
          for (final item in list) {
            final node = AdjudicationUtils.asMap(item);
            if (node == null) continue;
            final key = IpGeoService.cleanString(node['locationname']) ?? '';
            if (!isTorNode(key, node)) {
              nonTor++;
            }
          }
          if (nonTor > 0) {
            _cachedExpectedNodes = nonTor;
            _cachedAt = _now();
          }
        }
      }
    } catch (_) {}
  }

  Future<ActiveEngineWaveResult> runWave1WorldwidePing({
    required String ip,
    required http.Client httpClient,
    required DateTime deadline,
  }) async {
    final now = _now();
    final budgetEnd = now.add(wave1Budget);
    final stageDeadline = deadline.isBefore(budgetEnd) ? deadline : budgetEnd;
    if (!now.isBefore(stageDeadline)) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        httpFailed: true,
      );
    }

    // Fetch /locations in background alongside POST /ping without delaying dispatch.
    unawaited(_warmLocationsCatalog(httpClient, stageDeadline));

    return _executeStage(
      endpoint: 'ping',
      method: ProbeMethod.icmp,
      targetIp: ip,
      body: {'target': ip, 'timeout': 1500},
      httpClient: httpClient,
      deadline: stageDeadline,
      expectedNodes: _cachedExpectedNodes ?? _fallbackExpectedNodes,
    );
  }

  Future<ActiveEngineWaveResult> runWave2Cascade({
    required String ip,
    required List<LocationGroup> groups,
    required List<int> candidateIndices,
    required http.Client httpClient,
    required DateTime deadline,
  }) async {
    final regions = <String>[];
    final seen = <String>{};
    for (final idx in candidateIndices) {
      if (regions.length >= 6) break;
      final code =
          AdjudicationUtils.normalizeCountryCode(groups[idx].country);
      if (code != null && seen.add(code)) {
        regions.add(code);
      }
    }

    final stages = [
      (
        endpoint: 'tcp',
        method: ProbeMethod.tcp443,
        budget: tcp443StageBudget,
        body: <String, dynamic>{
          'target': ip,
          'port': 443,
          'timeout': 1500,
          if (regions.isNotEmpty) 'region': regions,
        },
        expected: regions.isEmpty ? 56 : math.max(4, regions.length * 2),
      ),
      (
        endpoint: 'tcp',
        method: ProbeMethod.tcp80,
        budget: tcp80StageBudget,
        body: <String, dynamic>{
          'target': ip,
          'port': 80,
          'timeout': 1500,
          if (regions.isNotEmpty) 'region': regions,
        },
        expected: regions.isEmpty ? 56 : math.max(4, regions.length * 2),
      ),
      (
        endpoint: 'mtr',
        method: ProbeMethod.mtr,
        budget: mtrStageBudget,
        body: <String, dynamic>{
          'target': ip,
          'repeatchecks': 2,
          'timeout': 2000,
          if (regions.isNotEmpty) 'region': regions,
        },
        expected: regions.isEmpty ? 8 : math.max(2, regions.length * 2),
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

      final attempt = await _executeStage(
        endpoint: stage.endpoint,
        method: stage.method,
        targetIp: ip,
        body: stage.body,
        httpClient: httpClient,
        deadline: stageDeadline,
        expectedNodes: stage.expected,
      );

      if (attempt.rateLimited) {
        return ActiveEngineWaveResult(
          source: ProbeSource.checkHost,
          rateLimited: true,
          rateLimitResetAt: attempt.rateLimitResetAt,
        );
      }

      totalLoss += attempt.finishedLoss100Count;
      anyHttpFailed = anyHttpFailed || attempt.httpFailed;
      anyNoProbes = anyNoProbes || attempt.noProbesFound;

      if (attempt.probes.isNotEmpty) {
        return ActiveEngineWaveResult(
          source: ProbeSource.checkHost,
          probes: attempt.probes,
          winningMethod: stage.method,
          finishedLoss100Count: totalLoss,
          httpFailed: anyHttpFailed,
        );
      }

      if (attempt.finishedLoss100Count == 0 && !attempt.noProbesFound) {
        break;
      }
    }

    return ActiveEngineWaveResult(
      source: ProbeSource.checkHost,
      finishedLoss100Count: totalLoss,
      noProbesFound: anyNoProbes,
      httpFailed: anyHttpFailed,
    );
  }

  Future<ActiveEngineWaveResult> _executeStage({
    required String endpoint,
    required ProbeMethod method,
    required String targetIp,
    required Map<String, dynamic> body,
    required http.Client httpClient,
    required DateTime deadline,
    required int expectedNodes,
  }) async {
    final dispatchRem = deadline.difference(_now());
    if (dispatchRem <= Duration.zero) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        httpFailed: true,
      );
    }

    http.Response postRes;
    try {
      postRes = await httpClient
          .post(
            Uri.parse('$_baseUrl/$endpoint'),
            headers: _postHeaders,
            body: jsonEncode(body),
          )
          .timeout(dispatchRem);
    } catch (_) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        httpFailed: true,
      );
    }

    if (postRes.statusCode == 429) {
      return ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        rateLimited: true,
        rateLimitResetAt:
            AdjudicationUtils.parseRateLimitReset(postRes.headers, _now()),
      );
    }
    if (postRes.statusCode == 422) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        noProbesFound: true,
      );
    }
    if (postRes.statusCode < 200 || postRes.statusCode >= 300) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        httpFailed: true,
      );
    }

    final postJson = AdjudicationUtils.decodeMap(postRes.body);
    final uuid = IpGeoService.cleanString(postJson?['uuid']);
    if (uuid == null || postJson?['success'] == false) {
      return const ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        httpFailed: true,
      );
    }

    Map<String, dynamic>? lastDataMap;
    var hadHttpError = false;
    final quorumCount = math.max(1, (expectedNodes * 0.85).ceil());

    while (true) {
      final rem = deadline.difference(_now());
      if (rem <= Duration.zero) break;

      final waitBeforePoll = pollInterval < rem ? pollInterval : rem;
      if (waitBeforePoll > Duration.zero) {
        await Future<void>.delayed(waitBeforePoll);
      }

      final afterWaitRem = deadline.difference(_now());
      if (afterWaitRem <= Duration.zero && lastDataMap != null) break;
      final reqTimeout = afterWaitRem > Duration.zero
          ? afterWaitRem
          : const Duration(milliseconds: 250);

      http.Response getRes;
      try {
        getRes = await httpClient
            .get(Uri.parse('$_baseUrl/report/$uuid'), headers: _getHeaders)
            .timeout(reqTimeout);
      } catch (_) {
        hadHttpError = lastDataMap == null;
        break;
      }

      if (getRes.statusCode == 429) {
        return ActiveEngineWaveResult(
          source: ProbeSource.checkHost,
          rateLimited: true,
          rateLimitResetAt:
              AdjudicationUtils.parseRateLimitReset(getRes.headers, _now()),
        );
      }

      if (getRes.statusCode == 200) {
        final report = AdjudicationUtils.decodeMap(getRes.body);
        final dataMap = AdjudicationUtils.asMap(report?['data']);
        if (dataMap != null && dataMap.isNotEmpty) {
          lastDataMap = dataMap;
          var nonTorReported = 0;
          for (final entry in dataMap.entries) {
            final nodeMap = AdjudicationUtils.asMap(entry.value);
            if (nodeMap != null && !isTorNode(entry.key, nodeMap)) {
              nonTorReported++;
            }
          }
          final statusField =
              IpGeoService.cleanString(report?['finished'])?.toLowerCase();
          if (statusField == 'true' ||
              (expectedNodes >= 10 && nonTorReported >= quorumCount) ||
              (expectedNodes < 10 && nonTorReported >= expectedNodes)) {
            break;
          }
        }
      } else {
        hadHttpError = lastDataMap == null;
        break;
      }

      if (deadline.difference(_now()) <= Duration.zero) break;
    }

    if (lastDataMap == null || lastDataMap.isEmpty) {
      return ActiveEngineWaveResult(
        source: ProbeSource.checkHost,
        httpFailed: hadHttpError,
        noProbesFound: !hadHttpError,
      );
    }

    return method == ProbeMethod.mtr
        ? _parseMtrReport(
            targetIp,
            lastDataMap,
            hadHttpError: hadHttpError,
          )
        : _parsePingOrTcpReport(
            lastDataMap,
            method: method,
            hadHttpError: hadHttpError,
          );
  }

  ActiveEngineWaveResult _parsePingOrTcpReport(
    Map<String, dynamic> dataMap, {
    required ProbeMethod method,
    required bool hadHttpError,
  }) {
    final probes = <ActiveProbe>[];
    var failedCount = 0;

    for (final entry in dataMap.entries) {
      final nodeMap = AdjudicationUtils.asMap(entry.value);
      if (nodeMap == null) continue;
      if (isTorNode(entry.key, nodeMap)) continue;

      final coords = resolveNodeCoords(nodeMap);
      if (coords == null) continue;

      final checksRaw = nodeMap['checks'];
      if (checksRaw is! List || checksRaw.isEmpty) continue;

      double? bestRtt;
      for (final item in checksRaw) {
        final chk = AdjudicationUtils.asMap(item);
        if (chk == null) continue;
        final status = AdjudicationUtils.parseNum(chk['status']);
        final rtt = AdjudicationUtils.parseNum(chk['connectiontime']);
        if (status == 1.0 && rtt != null && rtt >= 0) {
          if (bestRtt == null || rtt < bestRtt) {
            bestRtt = rtt;
          }
        }
      }

      if (bestRtt == null) {
        failedCount++;
        continue;
      }

      final city = IpGeoService.cleanString(nodeMap['city']) ?? '';
      final country = IpGeoService.cleanString(nodeMap['country']) ??
          IpGeoService.cleanString(nodeMap['countryCode']) ??
          '';

      probes.add(
        ActiveProbe(
          source: ProbeSource.checkHost,
          method: method,
          city: city,
          country: country,
          latLng: coords,
          minRttMs: bestRtt,
          // Integer ms truncation (0 means < 1ms): 1.0ms * 100 + 50km slack.
          quantizationSlackKm: 150.0,
          reachedTarget: true,
          isSatellite: isSatelliteNode(entry.key, nodeMap),
        ),
      );
    }

    // Never report loss on partial IPv6 support when at least one node reached the target.
    final effectiveLoss = probes.isEmpty ? failedCount : 0;
    return ActiveEngineWaveResult(
      source: ProbeSource.checkHost,
      probes: probes,
      winningMethod: probes.isNotEmpty ? method : null,
      finishedLoss100Count: effectiveLoss,
      httpFailed: hadHttpError,
    );
  }

  ActiveEngineWaveResult _parseMtrReport(
    String targetIp,
    Map<String, dynamic> dataMap, {
    required bool hadHttpError,
  }) {
    final probes = <ActiveProbe>[];
    var loss100Count = 0;

    for (final entry in dataMap.entries) {
      final nodeMap = AdjudicationUtils.asMap(entry.value);
      if (nodeMap == null) continue;
      if (isTorNode(entry.key, nodeMap)) continue;

      final coords = resolveNodeCoords(nodeMap);
      if (coords == null) continue;

      final checksMap = AdjudicationUtils.asMap(nodeMap['checks']);
      final checksData = AdjudicationUtils.asMap(checksMap?['data']);
      final hubsRaw = checksData?['hubs'];
      if (hubsRaw is! List || hubsRaw.isEmpty) {
        loss100Count++;
        continue;
      }

      final city = IpGeoService.cleanString(nodeMap['city']) ?? '';
      final country = IpGeoService.cleanString(nodeMap['country']) ??
          IpGeoService.cleanString(nodeMap['countryCode']) ??
          '';
      final isSat = isSatelliteNode(entry.key, nodeMap);

      var reached = false;
      double? reachedRtt;
      var reachedHop = 0;
      String? reachedAddr;
      String? reachedPtr;

      String? lastPublicAddr;
      String? lastPublicPtr;
      double? lastPublicBest;
      var lastPublicHop = 0;

      for (var i = 0; i < hubsRaw.length; i++) {
        final hub = AdjudicationUtils.asMap(hubsRaw[i]);
        if (hub == null) continue;
        final hopNum =
            AdjudicationUtils.parseNum(hub['count'])?.round() ?? (i + 1);
        final host = IpGeoService.cleanString(hub['host']);
        final lossPct = AdjudicationUtils.parseNum(hub['Loss%']) ?? 100.0;
        final bestRtt = AdjudicationUtils.parseNum(hub['Best']);
        final ptr = IpGeoService.cleanString(hub['PTR']);

        if (host == null || lossPct >= 100.0 || bestRtt == null || bestRtt <= 0) {
          continue;
        }

        if (AdjudicationUtils.sameIp(host, targetIp)) {
          reached = true;
          reachedRtt = bestRtt;
          reachedHop = hopNum;
          reachedAddr = host;
          reachedPtr = ptr;
          break;
        }

        if (IpGeoService.isValidIp(host) &&
            !IpGeoService.isPrivateOrReservedIp(host)) {
          lastPublicAddr = host;
          lastPublicPtr = ptr;
          lastPublicBest = bestRtt;
          lastPublicHop = hopNum;
        }
      }

      if (reached) {
        probes.add(
          ActiveProbe(
            source: ProbeSource.checkHost,
            method: ProbeMethod.mtr,
            city: city,
            country: country,
            latLng: coords,
            minRttMs: reachedRtt!,
            quantizationSlackKm: 50.0,
            reachedTarget: true,
            hopNumber: reachedHop,
            borderIp: reachedAddr,
            borderPtr: reachedPtr,
            isSatellite: isSat,
          ),
        );
      } else if (lastPublicAddr != null &&
          lastPublicBest != null &&
          lastPublicHop >= 3) {
        probes.add(
          ActiveProbe(
            source: ProbeSource.checkHost,
            method: ProbeMethod.mtr,
            city: city,
            country: country,
            latLng: coords,
            minRttMs: lastPublicBest,
            quantizationSlackKm: 50.0,
            reachedTarget: false,
            hopNumber: lastPublicHop,
            borderIp: lastPublicAddr,
            borderPtr: lastPublicPtr,
            isSatellite: isSat,
          ),
        );
      } else {
        loss100Count++;
      }
    }

    return ActiveEngineWaveResult(
      source: ProbeSource.checkHost,
      probes: probes,
      winningMethod: probes.isNotEmpty ? ProbeMethod.mtr : null,
      finishedLoss100Count: probes.isEmpty ? loss100Count : 0,
      httpFailed: hadHttpError,
    );
  }
}
