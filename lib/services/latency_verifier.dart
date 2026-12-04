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
  static const Duration defaultTimeout = Duration(seconds: 8);
  static const Duration defaultPollInterval = Duration(milliseconds: 500);
  static const double rttRadiusSlackKm = 50.0;
  static const double anycastDistanceKm = 2000.0;
  static const double verifiedMaxRttMs = 10.0;
  static const double verifiedMaxDistanceKm = 1000.0;
  static const double inheritMaxDistanceKm = 500.0;
  static const int maxCandidates = 3;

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
    final seenInitial = <String>{};
    final seenCountryOnly = <String>{};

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
      } else if (city.isNotEmpty) {
        addLoc(initialLocations, seenInitial, city);
      } else if (country.isNotEmpty) {
        addLoc(initialLocations, seenInitial, country);
        addLoc(countryOnlyLocations, seenCountryOnly, country);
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
      final deadline = _now().add(timeout);

      final attempt1 = await _executeMeasurement(
        ip: ip,
        httpClient: httpClient,
        deadline: deadline,
        locations: initialLocations,
        countryOnlyLocations: countryOnlyLocations,
        useTcp: false,
      );

      if (attempt1.rateLimited) {
        return LatencyVerification(
          ip: ip,
          outcome: LatencyOutcome.rateLimited,
          verdictsByGroupIndex: const {},
          ruledOutCount: 0,
          measuredAt: _now(),
          rateLimitResetAt: attempt1.rateLimitResetAt,
        );
      }

      var validProbes = attempt1.validProbes;
      var hadPingLoss = attempt1.finishedLoss100Count > 0;
      var anyAttemptFailed = attempt1.httpFailed;
      var anyNoProbes = attempt1.noProbesFound;

      if (validProbes.isEmpty &&
          hadPingLoss &&
          !attempt1.rateLimited &&
          _now().isBefore(deadline)) {
        final attempt2 = await _executeMeasurement(
          ip: ip,
          httpClient: httpClient,
          deadline: deadline,
          locations: initialLocations,
          countryOnlyLocations: countryOnlyLocations,
          useTcp: true,
        );
        if (attempt2.rateLimited) {
          return LatencyVerification(
            ip: ip,
            outcome: LatencyOutcome.rateLimited,
            verdictsByGroupIndex: const {},
            ruledOutCount: 0,
            measuredAt: _now(),
            rateLimitResetAt: attempt2.rateLimitResetAt,
          );
        }
        validProbes = attempt2.validProbes;
        hadPingLoss = hadPingLoss || attempt2.finishedLoss100Count > 0;
        anyAttemptFailed = attempt2.httpFailed;
        anyNoProbes = anyNoProbes || attempt2.noProbesFound;
      }

      if (validProbes.isEmpty) {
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
    required DateTime measuredAt,
  }) {
    final sortedProbes = [...validProbes]
      ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));
    final lowestProbe = sortedProbes.first;

    final candidateEvals = <int, _PointEvaluation>{};
    for (final cIdx in candidateIndices) {
      candidateEvals[cIdx] =
          _evaluateAnchor(groups[cIdx].anchorLatLng!, sortedProbes);
    }

    // Anycast check before ruling anything out:
    // >= 2 candidate groups > 2,000 km apart each have a probe with minRtt <= 10 ms.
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
          city: lowestProbe.city,
          country: lowestProbe.country,
          minRttMs: lowestProbe.minRttMs,
        ),
        ruledOutCount: 0,
        measuredAt: measuredAt,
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
        final eval = _evaluateAnchor(anchor, sortedProbes);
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
    final outcome = (hasVerified || ruledOutCount > 0)
        ? LatencyOutcome.verified
        : LatencyOutcome.inconclusive;

    return LatencyVerification(
      ip: ip,
      outcome: outcome,
      verdictsByGroupIndex: verdicts,
      evidenceByGroupIndex: evidenceByGroup,
      bestEvidence: bestVerifiedEvidence ??
          ProbeEvidence(
            city: lowestProbe.city,
            country: lowestProbe.country,
            minRttMs: lowestProbe.minRttMs,
          ),
      ruledOutCount: ruledOutCount,
      measuredAt: measuredAt,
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
    required bool useTcp,
  }) async {
    Future<http.Response?> postLocations(List<Map<String, dynamic>> locs) async {
      final rem = deadline.difference(_now());
      if (rem <= Duration.zero) return null;
      final options = <String, dynamic>{
        'packets': 3,
        if (useTcp) 'protocol': 'TCP',
        if (useTcp) 'port': 443,
      };
      return httpClient
          .post(
            Uri.parse(_measurementsUrl),
            headers: _postHeaders,
            body: jsonEncode({
              'type': 'ping',
              'target': ip,
              'locations': locs,
              'measurementOptions': options,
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
      final sleepFor =
          pollInterval < afterRem ? pollInterval : afterRem;
      if (sleepFor > Duration.zero) {
        await Future<void>.delayed(sleepFor);
      }
    }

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

class _ProbeMeasurement {
  final String city;
  final String country;
  final LatLng latLng;
  final double minRttMs;

  const _ProbeMeasurement({
    required this.city,
    required this.country,
    required this.latLng,
    required this.minRttMs,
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
