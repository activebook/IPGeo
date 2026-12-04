import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/geo_models.dart';
import 'ip_geo_service.dart';
import 'location_consensus.dart';

class LatencyVerifier {
  static const String _measurementsUrl =
      'https://api.globalping.io/v1/measurements';
  static const Duration defaultTimeout = Duration(seconds: 15);
  static const Duration defaultPollInterval = Duration(milliseconds: 500);
  static const Duration icmpStageBudget = Duration(seconds: 4);
  static const Duration tcp443StageBudget = Duration(seconds: 3);
  static const Duration tcp80StageBudget = Duration(seconds: 3);
  static const Duration tracerouteStageBudget = Duration(seconds: 5);
  static const double verifiedMaxRttMs = 30.0;
  static const double verifiedMaxDistanceKm = 1000.0;
  static const double anycastDistanceKm = 2000.0;
  static const double rttRadiusSlackKm = 50.0;
  static const double inheritMaxDistanceKm = 500.0;
  static const double likelyMaxRttMs = 100.0;
  static const double likelyMinRatio = 2.0;
  static const double likelyMinMarginMs = 20.0;
  static const double probeCandidateMaxKm = 1000.0;
  static const int maxCandidates = 3;

  static const List<_ProbeStage> _stages = [
    _ProbeStage(
      method: ProbeMethod.icmp,
      type: 'ping',
      budget: icmpStageBudget,
      measurementOptions: {'packets': 3},
      useFallbackLocations: false,
    ),
    _ProbeStage(
      method: ProbeMethod.tcp443,
      type: 'ping',
      budget: tcp443StageBudget,
      measurementOptions: {'packets': 2, 'protocol': 'TCP', 'port': 443},
      useFallbackLocations: true,
    ),
    _ProbeStage(
      method: ProbeMethod.tcp80,
      type: 'ping',
      budget: tcp80StageBudget,
      measurementOptions: {'packets': 2, 'protocol': 'TCP', 'port': 80},
      useFallbackLocations: true,
    ),
    _ProbeStage(
      method: ProbeMethod.traceroute,
      type: 'traceroute',
      budget: tracerouteStageBudget,
      measurementOptions: {'protocol': 'ICMP'},
      useFallbackLocations: true,
    ),
  ];

  final http.Client? _client;
  final Duration timeout;
  final Duration pollInterval;
  final DateTime Function() _now;

  const LatencyVerifier({
    http.Client? client,
    this.timeout = defaultTimeout,
    this.pollInterval = defaultPollInterval,
    DateTime Function()? now,
  })  : _client = client,
        _now = now ?? DateTime.now;

  static Map<String, String> get _postHeaders => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  static Map<String, String> get _getHeaders => {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  Future<LatencyVerification> verify(
    String ip,
    List<LocationGroup> groups, {
    http.Client? client,
  }) async {
    final nowTime = _now();
    if (ip.trim().isEmpty || groups.isEmpty) {
      return LatencyVerification(
        ip: ip,
        outcome: LatencyOutcome.inconclusive,
        verdictsByGroupIndex: const {},
        ruledOutCount: 0,
        measuredAt: nowTime,
      );
    }

    final candidateIndices = <int>[];
    for (var i = 0;
        i < groups.length && candidateIndices.length < maxCandidates;
        i++) {
      final anchor = groups[i].anchorLatLng;
      if (anchor == null) continue;
      final farFromExisting = candidateIndices.every((existingIdx) {
        final existingAnchor = groups[existingIdx].anchorLatLng!;
        return LocationConsensus.distanceKm(anchor, existingAnchor) >
            LocationConsensus.kConflictDistanceKm;
      });
      if (farFromExisting) {
        candidateIndices.add(i);
      }
    }

    if (candidateIndices.isEmpty) {
      return LatencyVerification(
        ip: ip,
        outcome: LatencyOutcome.inconclusive,
        verdictsByGroupIndex: const {},
        ruledOutCount: 0,
        measuredAt: nowTime,
      );
    }

    final initialLocations = <Map<String, dynamic>>[];
    final countryOnlyLocations = <Map<String, dynamic>>[];
    final fallbackLocations = <Map<String, dynamic>>[];
    final fallbackCountryOnlyLocations = <Map<String, dynamic>>[];
    final seenInitial = <String>{};
    final seenCountryOnly = <String>{};
    final seenFallback = <String>{};
    final seenFallbackCountryOnly = <String>{};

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
        addLoc(initialLocations, seenInitial, '$city, $country');
        addLoc(initialLocations, seenInitial, country);
        addLoc(countryOnlyLocations, seenCountryOnly, country);
        addLoc(fallbackLocations, seenFallback, '$city, $country');
        addLoc(
          fallbackCountryOnlyLocations,
          seenFallbackCountryOnly,
          country,
        );
      } else if (city.isNotEmpty) {
        addLoc(initialLocations, seenInitial, city);
        addLoc(fallbackLocations, seenFallback, city);
      } else if (country.isNotEmpty) {
        addLoc(initialLocations, seenInitial, country);
        addLoc(countryOnlyLocations, seenCountryOnly, country);
        addLoc(fallbackLocations, seenFallback, country);
        addLoc(
          fallbackCountryOnlyLocations,
          seenFallbackCountryOnly,
          country,
        );
      }
    }

    if (initialLocations.isEmpty) {
      return LatencyVerification(
        ip: ip,
        outcome: LatencyOutcome.inconclusive,
        verdictsByGroupIndex: const {},
        ruledOutCount: 0,
        measuredAt: nowTime,
      );
    }

    final activeClient = client ?? _client;
    final ownsClient = activeClient == null;
    final httpClient = activeClient ?? http.Client();

    try {
      final overallDeadline = _now().add(timeout);

      var validProbes = const <_ProbeMeasurement>[];
      var hadPingLoss = false;
      var anyAttemptFailed = false;
      var anyNoProbes = false;
      ProbeMethod? winningMethod;

      for (var stageIdx = 0; stageIdx < _stages.length; stageIdx++) {
        final stage = _stages[stageIdx];
        final stageNow = _now();
        if (stageIdx > 0 && !stageNow.isBefore(overallDeadline)) {
          break;
        }
        final budgetEnd = stageNow.add(stage.budget);
        final stageDeadline =
            overallDeadline.isBefore(budgetEnd) ? overallDeadline : budgetEnd;
        if (!stageNow.isBefore(stageDeadline)) {
          break;
        }

        final stageLocations =
            stage.useFallbackLocations ? fallbackLocations : initialLocations;
        final stageCountryOnly = stage.useFallbackLocations
            ? fallbackCountryOnlyLocations
            : countryOnlyLocations;

        final attempt = await _executeMeasurement(
          ip: ip,
          httpClient: httpClient,
          deadline: stageDeadline,
          locations: stageLocations,
          countryOnlyLocations: stageCountryOnly,
          type: stage.type,
          measurementOptions: stage.measurementOptions,
        );

        if (attempt.rateLimited) {
          return LatencyVerification(
            ip: ip,
            outcome: LatencyOutcome.rateLimited,
            verdictsByGroupIndex: const {},
            ruledOutCount: 0,
            measuredAt: _now(),
            rateLimitResetAt: attempt.rateLimitResetAt,
          );
        }

        hadPingLoss = hadPingLoss || attempt.finishedLoss100Count > 0;
        anyAttemptFailed = anyAttemptFailed || attempt.httpFailed;
        anyNoProbes = anyNoProbes || attempt.noProbesFound;

        if (attempt.validProbes.isNotEmpty) {
          validProbes = attempt.validProbes;
          winningMethod = stage.method;
          break;
        }

        if (attempt.finishedLoss100Count == 0) {
          break;
        }
      }

      if (validProbes.isEmpty || winningMethod == null) {
        if (hadPingLoss) {
          return LatencyVerification(
            ip: ip,
            outcome: LatencyOutcome.inconclusive,
            verdictsByGroupIndex: const {},
            ruledOutCount: 0,
            measuredAt: _now(),
            pingBlocked: true,
          );
        }
        if (anyNoProbes) {
          return LatencyVerification(
            ip: ip,
            outcome: LatencyOutcome.inconclusive,
            verdictsByGroupIndex: const {},
            ruledOutCount: 0,
            measuredAt: _now(),
          );
        }
        return LatencyVerification(
          ip: ip,
          outcome:
              anyAttemptFailed ? LatencyOutcome.failed : LatencyOutcome.failed,
          verdictsByGroupIndex: const {},
          ruledOutCount: 0,
          measuredAt: _now(),
        );
      }

      return _evaluateVerdicts(
        ip: ip,
        groups: groups,
        candidateIndices: candidateIndices,
        validProbes: validProbes,
        winningMethod: winningMethod,
        measuredAt: _now(),
      );
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  LatencyVerification _evaluateVerdicts({
    required String ip,
    required List<LocationGroup> groups,
    required List<int> candidateIndices,
    required List<_ProbeMeasurement> validProbes,
    required ProbeMethod winningMethod,
    required DateTime measuredAt,
  }) {
    final directProbes = validProbes.where((p) => p.reachedTarget).toList();
    final traceOnlyProbes =
        validProbes.where((p) => !p.reachedTarget).toList();

    // Tier 1: Hard physics proof (only when direct target measurements exist).
    if (directProbes.isNotEmpty) {
      final sortedDirect = [...directProbes]
        ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));
      final lowestDirect = sortedDirect.first;

      final candidateEvals = <int, _PointEvaluation>{};
      for (final cIdx in candidateIndices) {
        candidateEvals[cIdx] =
            _evaluateAnchor(groups[cIdx].anchorLatLng!, sortedDirect);
      }

      // Anycast check before ruling anything out:
      // >= 2 candidate groups > 2,000 km apart each have a probe with minRtt <= 30 ms.
      final fastCandidates = candidateIndices
          .where((idx) => candidateEvals[idx]!.hasLocalFast)
          .toList();
      var isAnycast = false;
      for (var i = 0; i < fastCandidates.length && !isAnycast; i++) {
        final a = groups[fastCandidates[i]].anchorLatLng!;
        for (var j = i + 1; j < fastCandidates.length; j++) {
          final b = groups[fastCandidates[j]].anchorLatLng!;
          if (LocationConsensus.distanceKm(a, b) > anycastDistanceKm) {
            isAnycast = true;
            break;
          }
        }
      }

      if (isAnycast) {
        return LatencyVerification(
          ip: ip,
          outcome: LatencyOutcome.anycast,
          verdictsByGroupIndex: {
            for (var i = 0; i < groups.length; i++) i: ClusterVerdict.anycast,
          },
          bestEvidence: ProbeEvidence(
            city: lowestDirect.city,
            country: lowestDirect.country,
            minRttMs: lowestDirect.minRttMs,
          ),
          ruledOutCount: 0,
          measuredAt: measuredAt,
          probeMethod: winningMethod,
        );
      }

      final verdicts = <int, ClusterVerdict>{};
      final evidenceByGroup = <int, ProbeEvidence>{};

      for (final cIdx in candidateIndices) {
        final eval = candidateEvals[cIdx]!;
        verdicts[cIdx] = eval.verdict;
        if (eval.evidence != null) {
          evidenceByGroup[cIdx] = eval.evidence!;
        }
      }

      final candidateSet = candidateIndices.toSet();
      for (var i = 0; i < groups.length; i++) {
        if (candidateSet.contains(i)) continue;
        final anchor = groups[i].anchorLatLng;
        if (anchor == null) {
          verdicts[i] = ClusterVerdict.plausible;
          continue;
        }

        var nearestCandidate = -1;
        var nearestDist = double.infinity;
        for (final cIdx in candidateIndices) {
          final d =
              LocationConsensus.distanceKm(anchor, groups[cIdx].anchorLatLng!);
          if (d < nearestDist) {
            nearestDist = d;
            nearestCandidate = cIdx;
          }
        }

        if (nearestCandidate != -1 && nearestDist <= inheritMaxDistanceKm) {
          verdicts[i] = verdicts[nearestCandidate]!;
          final candEval = candidateEvals[nearestCandidate]!;
          if (candEval.probe != null) {
            evidenceByGroup[i] = ProbeEvidence(
              city: candEval.probe!.city,
              country: candEval.probe!.country,
              minRttMs: candEval.probe!.minRttMs,
              distanceKm: LocationConsensus.distanceKm(
                candEval.probe!.latLng,
                anchor,
              ),
            );
          }
        } else {
          final eval = _evaluateAnchor(anchor, sortedDirect);
          verdicts[i] = eval.verdict;
          if (eval.evidence != null) {
            evidenceByGroup[i] = eval.evidence!;
          }
        }
      }

      var ruledOutCount = 0;
      ProbeEvidence? bestVerifiedEvidence;
      for (var i = 0; i < groups.length; i++) {
        final verdict = verdicts[i];
        if (verdict == ClusterVerdict.ruledOut) {
          ruledOutCount++;
        } else if (verdict == ClusterVerdict.verified) {
          final ev = evidenceByGroup[i];
          if (ev != null &&
              (bestVerifiedEvidence == null ||
                  ev.minRttMs < bestVerifiedEvidence.minRttMs)) {
            bestVerifiedEvidence = ev;
          }
        }
      }

      final hasVerified = bestVerifiedEvidence != null ||
          verdicts.values.any((v) => v == ClusterVerdict.verified);
      if (hasVerified || ruledOutCount > 0) {
        return LatencyVerification(
          ip: ip,
          outcome: LatencyOutcome.verified,
          verdictsByGroupIndex: verdicts,
          evidenceByGroupIndex: evidenceByGroup,
          bestEvidence: bestVerifiedEvidence ??
              ProbeEvidence(
                city: lowestDirect.city,
                country: lowestDirect.country,
                minRttMs: lowestDirect.minRttMs,
              ),
          ruledOutCount: ruledOutCount,
          measuredAt: measuredAt,
          probeMethod: winningMethod,
        );
      }
    }

    // Tier 2: Relative regional winner when Tier 1 did not verify or rule out.
    final tier2Probes =
        directProbes.isNotEmpty ? directProbes : traceOnlyProbes;
    return _evaluateRelativeLikely(
      ip: ip,
      groups: groups,
      candidateIndices: candidateIndices,
      probes: tier2Probes,
      isTraceOnly: directProbes.isEmpty,
      winningMethod: winningMethod,
      measuredAt: measuredAt,
    );
  }

  LatencyVerification _evaluateRelativeLikely({
    required String ip,
    required List<LocationGroup> groups,
    required List<int> candidateIndices,
    required List<_ProbeMeasurement> probes,
    required bool isTraceOnly,
    required ProbeMethod winningMethod,
    required DateTime measuredAt,
  }) {
    final sortedProbes = [...probes]
      ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));
    final lowestProbe = sortedProbes.first;

    LatencyVerification inconclusive() => LatencyVerification(
          ip: ip,
          outcome: LatencyOutcome.inconclusive,
          verdictsByGroupIndex: {
            for (var i = 0; i < groups.length; i++) i: ClusterVerdict.plausible,
          },
          bestEvidence: ProbeEvidence(
            city: lowestProbe.city,
            country: lowestProbe.country,
            minRttMs: lowestProbe.minRttMs,
          ),
          ruledOutCount: 0,
          measuredAt: measuredAt,
          pingBlocked: false,
          probeMethod: winningMethod,
        );

    final bestProbeByCandidate =
        <int, ({_ProbeMeasurement probe, double distanceKm})>{};
    for (final cIdx in candidateIndices) {
      final anchor = groups[cIdx].anchorLatLng;
      if (anchor == null) continue;
      _ProbeMeasurement? bestProbe;
      double? bestDist;
      for (final probe in sortedProbes) {
        final d = LocationConsensus.distanceKm(probe.latLng, anchor);
        if (d <= probeCandidateMaxKm) {
          if (bestProbe == null || probe.minRttMs < bestProbe.minRttMs) {
            bestProbe = probe;
            bestDist = d;
          }
        }
      }
      if (bestProbe != null) {
        bestProbeByCandidate[cIdx] = (probe: bestProbe, distanceKm: bestDist!);
      }
    }

    if (bestProbeByCandidate.length < 2) {
      return inconclusive();
    }

    final rankedMeasured = bestProbeByCandidate.entries.toList()
      ..sort((a, b) {
        final rttCmp = a.value.probe.minRttMs.compareTo(b.value.probe.minRttMs);
        if (rttCmp != 0) return rttCmp;
        return a.key.compareTo(b.key);
      });

    final bestEntry = rankedMeasured[0];
    final secondEntry = rankedMeasured[1];
    final bestRtt = bestEntry.value.probe.minRttMs;
    final secondRtt = secondEntry.value.probe.minRttMs;

    if (bestRtt >= likelyMaxRttMs ||
        secondRtt < bestRtt * likelyMinRatio ||
        (secondRtt - bestRtt) < likelyMinMarginMs) {
      return inconclusive();
    }

    if (isTraceOnly) {
      var hasSharedBorderSubnet = false;
      for (var i = 0; i < rankedMeasured.length && !hasSharedBorderSubnet; i++) {
        final ipA = rankedMeasured[i].value.probe.borderIp;
        if (ipA == null) continue;
        for (var j = i + 1; j < rankedMeasured.length; j++) {
          final ipB = rankedMeasured[j].value.probe.borderIp;
          if (ipB == null) continue;
          if (_sameBorderSubnet(ipA, ipB)) {
            hasSharedBorderSubnet = true;
            break;
          }
        }
      }
      final bestHopCountOk = bestEntry.value.probe.hopNumber >= 4;
      if (!hasSharedBorderSubnet && !bestHopCountOk) {
        return inconclusive();
      }
    }

    final bestIdx = bestEntry.key;
    final bestProbe = bestEntry.value.probe;
    final bestAnchor = groups[bestIdx].anchorLatLng!;
    final bestEvidence = ProbeEvidence(
      city: bestProbe.city,
      country: bestProbe.country,
      minRttMs: bestProbe.minRttMs,
      distanceKm: bestEntry.value.distanceKm,
    );

    final verdicts = <int, ClusterVerdict>{};
    final evidenceByGroup = <int, ProbeEvidence>{};

    for (final cIdx in candidateIndices) {
      if (cIdx == bestIdx) {
        verdicts[cIdx] = ClusterVerdict.likely;
        evidenceByGroup[cIdx] = bestEvidence;
      } else {
        verdicts[cIdx] = ClusterVerdict.plausible;
      }
    }

    final candidateSet = candidateIndices.toSet();
    for (var i = 0; i < groups.length; i++) {
      if (candidateSet.contains(i)) continue;
      final anchor = groups[i].anchorLatLng;
      if (anchor != null &&
          LocationConsensus.distanceKm(anchor, bestAnchor) <=
              inheritMaxDistanceKm) {
        verdicts[i] = ClusterVerdict.likely;
        evidenceByGroup[i] = ProbeEvidence(
          city: bestProbe.city,
          country: bestProbe.country,
          minRttMs: bestProbe.minRttMs,
          distanceKm: LocationConsensus.distanceKm(bestProbe.latLng, anchor),
        );
      } else {
        verdicts[i] = ClusterVerdict.plausible;
      }
    }

    return LatencyVerification(
      ip: ip,
      outcome: LatencyOutcome.likely,
      verdictsByGroupIndex: verdicts,
      evidenceByGroupIndex: evidenceByGroup,
      bestEvidence: bestEvidence,
      ruledOutCount: 0,
      measuredAt: measuredAt,
      probeMethod: winningMethod,
    );
  }

  _PointEvaluation _evaluateAnchor(
    LatLng anchor,
    List<_ProbeMeasurement> sortedProbes,
  ) {
    _ProbeMeasurement? ruleOutProbe;
    double? ruleOutDistKm;
    _ProbeMeasurement? fastProbe;
    double? fastDistKm;

    for (final probe in sortedProbes) {
      final d = LocationConsensus.distanceKm(probe.latLng, anchor);
      final maxDistanceKm = probe.minRttMs * 100.0 + rttRadiusSlackKm;
      if (ruleOutProbe == null &&
          maxDistanceKm < d - LocationConsensus.maxGroupSpreadKm) {
        ruleOutProbe = probe;
        ruleOutDistKm = d;
      }
      if (fastProbe == null &&
          probe.minRttMs <= verifiedMaxRttMs &&
          d <= verifiedMaxDistanceKm) {
        fastProbe = probe;
        fastDistKm = d;
      }
    }

    if (ruleOutProbe != null) {
      return _PointEvaluation(
        verdict: ClusterVerdict.ruledOut,
        hasLocalFast: fastProbe != null,
        probe: ruleOutProbe,
        evidence: ProbeEvidence(
          city: ruleOutProbe.city,
          country: ruleOutProbe.country,
          minRttMs: ruleOutProbe.minRttMs,
          distanceKm: ruleOutDistKm,
        ),
      );
    }
    if (fastProbe != null) {
      return _PointEvaluation(
        verdict: ClusterVerdict.verified,
        hasLocalFast: true,
        probe: fastProbe,
        evidence: ProbeEvidence(
          city: fastProbe.city,
          country: fastProbe.country,
          minRttMs: fastProbe.minRttMs,
          distanceKm: fastDistKm,
        ),
      );
    }
    return const _PointEvaluation(
      verdict: ClusterVerdict.plausible,
      hasLocalFast: false,
    );
  }

  Future<_MeasurementAttempt> _executeMeasurement({
    required String ip,
    required http.Client httpClient,
    required DateTime deadline,
    required List<Map<String, dynamic>> locations,
    required List<Map<String, dynamic>> countryOnlyLocations,
    required String type,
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
        return const _MeasurementAttempt(httpFailed: true);
      }

      if (postRes.statusCode == 422 &&
          countryOnlyLocations.isNotEmpty &&
          _locationsListDiffer(locations, countryOnlyLocations)) {
        postRes = await postLocations(countryOnlyLocations);
        if (postRes == null) {
          return const _MeasurementAttempt(httpFailed: true);
        }
      }
    } catch (_) {
      return const _MeasurementAttempt(httpFailed: true);
    }

    if (postRes.statusCode == 429) {
      return _MeasurementAttempt(
        rateLimited: true,
        rateLimitResetAt: _parseResetAt(postRes.headers),
      );
    }

    if (postRes.statusCode == 422) {
      return const _MeasurementAttempt(noProbesFound: true);
    }

    if (postRes.statusCode < 200 || postRes.statusCode >= 300) {
      return const _MeasurementAttempt(httpFailed: true);
    }

    final postJson = _decodeMap(postRes.body);
    final id = IpGeoService.cleanString(postJson?['id']);
    if (id == null) {
      return const _MeasurementAttempt(httpFailed: true);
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
        return _MeasurementAttempt(
          rateLimited: true,
          rateLimitResetAt: _parseResetAt(getRes.headers),
        );
      }

      if (getRes.statusCode == 200) {
        final data = _decodeMap(getRes.body);
        if (data != null) {
          final resultsRaw = data['results'];
          if (resultsRaw is List) {
            lastResults = resultsRaw;
          }
          final status = IpGeoService.cleanString(data['status'])?.toLowerCase();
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
        : _parsePingResults(lastResults, hadHttpError: hadHttpError);
  }

  _MeasurementAttempt _parsePingResults(
    List<dynamic> lastResults, {
    required bool hadHttpError,
  }) {
    final validProbes = <_ProbeMeasurement>[];
    var finishedLoss100Count = 0;

    for (final item in lastResults) {
      final itemMap = _asMap(item);
      if (itemMap == null) continue;
      final probeMap = _asMap(itemMap['probe']);
      final resultMap = _asMap(itemMap['result']);
      if (probeMap == null || resultMap == null) continue;

      final resultStatus =
          IpGeoService.cleanString(resultMap['status'])?.toLowerCase();
      if (resultStatus == 'in-progress') continue;

      final statsMap = _asMap(resultMap['stats']);
      if (statsMap == null) continue;

      final lat = IpGeoService.parseCoord(probeMap['latitude']);
      final lng = IpGeoService.parseCoord(probeMap['longitude']);
      if (!isValidGeoCoordinatePair(lat, lng)) continue;

      final loss = _parseNum(statsMap['loss']);
      final minRtt = _parseNum(statsMap['min']);
      if ((loss != null && loss >= 100.0) || minRtt == null || minRtt < 0) {
        finishedLoss100Count++;
        continue;
      }

      validProbes.add(
        _ProbeMeasurement(
          city: IpGeoService.cleanString(probeMap['city']) ?? '',
          country: IpGeoService.cleanString(probeMap['country']) ?? '',
          latLng: LatLng(lat!, lng!),
          minRttMs: minRtt,
        ),
      );
    }

    return _MeasurementAttempt(
      validProbes: validProbes,
      finishedLoss100Count: finishedLoss100Count,
      httpFailed: hadHttpError,
    );
  }

  _MeasurementAttempt _parseTracerouteResults(
    String targetIp,
    List<dynamic> lastResults, {
    required bool hadHttpError,
  }) {
    final validProbes = <_ProbeMeasurement>[];
    var finishedLoss100Count = 0;

    for (final item in lastResults) {
      final itemMap = _asMap(item);
      if (itemMap == null) continue;
      final probeMap = _asMap(itemMap['probe']);
      final resultMap = _asMap(itemMap['result']);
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

      String? lastPublicHopAddr;
      double? lastPublicMinRtt;
      var lastPublicHopNumber = 0;

      for (var idx = 0; idx < hopsRaw.length; idx++) {
        final hopNumber = idx + 1;
        final hopMap = _asMap(hopsRaw[idx]);
        if (hopMap == null) continue;

        final timingsRaw = hopMap['timings'];
        double? hopMinRtt;
        if (timingsRaw is List) {
          for (final timing in timingsRaw) {
            final tMap = _asMap(timing);
            final rtt = _parseNum(tMap?['rtt']);
            if (rtt != null && rtt > 0) {
              if (hopMinRtt == null || rtt < hopMinRtt) {
                hopMinRtt = rtt;
              }
            }
          }
        }
        if (hopMinRtt == null) continue;

        final addr = IpGeoService.cleanString(hopMap['resolvedAddress']);
        if (addr != null && _sameIp(addr, targetIp)) {
          reached = true;
          reachedRtt = hopMinRtt;
          reachedHopNumber = hopNumber;
          reachedAddr = addr;
          break;
        }
        if (addr != null &&
            IpGeoService.isValidIp(addr) &&
            !IpGeoService.isPrivateOrReservedIp(addr)) {
          lastPublicHopAddr = addr;
          lastPublicMinRtt = hopMinRtt;
          lastPublicHopNumber = hopNumber;
        }
      }

      if (reached) {
        validProbes.add(
          _ProbeMeasurement(
            city: city,
            country: country,
            latLng: LatLng(lat!, lng!),
            minRttMs: reachedRtt!,
            reachedTarget: true,
            hopNumber: reachedHopNumber,
            borderIp: reachedAddr,
          ),
        );
      } else if (lastPublicHopAddr != null &&
          lastPublicMinRtt != null &&
          lastPublicHopNumber >= 3) {
        validProbes.add(
          _ProbeMeasurement(
            city: city,
            country: country,
            latLng: LatLng(lat!, lng!),
            minRttMs: lastPublicMinRtt,
            reachedTarget: false,
            hopNumber: lastPublicHopNumber,
            borderIp: lastPublicHopAddr,
          ),
        );
      } else {
        finishedLoss100Count++;
      }
    }

    return _MeasurementAttempt(
      validProbes: validProbes,
      finishedLoss100Count: finishedLoss100Count,
      httpFailed: hadHttpError,
    );
  }

  static List<int>? _parseIpBytes(String raw) {
    final ip = raw.trim();
    if (ip.isEmpty) return null;
    if (ip.contains(':')) {
      try {
        return Uri.parseIPv6Address(ip);
      } on FormatException {
        return null;
      }
    }
    try {
      return Uri.parseIPv4Address(ip);
    } on FormatException {
      return null;
    }
  }

  static bool _sameIp(String a, String b) {
    final aBytes = _parseIpBytes(a);
    final bBytes = _parseIpBytes(b);
    if (aBytes == null || bBytes == null || aBytes.length != bBytes.length) {
      return false;
    }
    for (var i = 0; i < aBytes.length; i++) {
      if (aBytes[i] != bBytes[i]) return false;
    }
    return true;
  }

  static bool _sameBorderSubnet(String a, String b) {
    final aBytes = _parseIpBytes(a);
    final bBytes = _parseIpBytes(b);
    if (aBytes == null || bBytes == null || aBytes.length != bBytes.length) {
      return false;
    }
    if (aBytes.length == 4) {
      return aBytes[0] == bBytes[0] &&
          aBytes[1] == bBytes[1] &&
          aBytes[2] == bBytes[2];
    }
    if (aBytes.length == 16) {
      for (var i = 0; i < 6; i++) {
        if (aBytes[i] != bBytes[i]) return false;
      }
      return true;
    }
    return false;
  }

  DateTime? _parseResetAt(Map<String, String> headers) {
    final raw = headers.entries
        .where((e) => e.key.toLowerCase() == 'x-ratelimit-reset')
        .map((e) => e.value)
        .firstOrNull;
    if (raw == null) return null;
    final val = int.tryParse(raw.trim());
    if (val == null || val <= 0) return null;
    // Globalping returns seconds-remaining (e.g. 2706); support epoch seconds too.
    if (val > 1000000000) {
      return DateTime.fromMillisecondsSinceEpoch(val * 1000);
    }
    return _now().add(Duration(seconds: math.max(1, val)));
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

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  static Map<String, dynamic>? _decodeMap(String body) {
    try {
      return _asMap(jsonDecode(body));
    } on FormatException {
      return null;
    }
  }

  static double? _parseNum(dynamic value) {
    if (value == null) return null;
    if (value is num) {
      final d = value.toDouble();
      return d.isFinite ? d : null;
    }
    final d = double.tryParse(value.toString().trim());
    return (d != null && d.isFinite) ? d : null;
  }
}

class _ProbeStage {
  final ProbeMethod method;
  final String type;
  final Duration budget;
  final Map<String, dynamic> measurementOptions;
  final bool useFallbackLocations;

  const _ProbeStage({
    required this.method,
    required this.type,
    required this.budget,
    required this.measurementOptions,
    required this.useFallbackLocations,
  });
}

class _ProbeMeasurement {
  final String city;
  final String country;
  final LatLng latLng;
  final double minRttMs;
  final bool reachedTarget;
  final int hopNumber;
  final String? borderIp;

  const _ProbeMeasurement({
    required this.city,
    required this.country,
    required this.latLng,
    required this.minRttMs,
    this.reachedTarget = true,
    this.hopNumber = 0,
    this.borderIp,
  });
}

class _PointEvaluation {
  final ClusterVerdict verdict;
  final bool hasLocalFast;
  final _ProbeMeasurement? probe;
  final ProbeEvidence? evidence;

  const _PointEvaluation({
    required this.verdict,
    required this.hasLocalFast,
    this.probe,
    this.evidence,
  });
}

class _MeasurementAttempt {
  final List<_ProbeMeasurement> validProbes;
  final int finishedLoss100Count;
  final bool rateLimited;
  final DateTime? rateLimitResetAt;
  final bool noProbesFound;
  final bool httpFailed;

  const _MeasurementAttempt({
    this.validProbes = const [],
    this.finishedLoss100Count = 0,
    this.rateLimited = false,
    this.rateLimitResetAt,
    this.noProbesFound = false,
    this.httpFailed = false,
  });
}
