import 'dart:async';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import '../location_consensus.dart';
import 'active_probe_models.dart';
import 'bgp_routing_client.dart';
import 'check_host_client.dart';
import 'globalping_probe_client.dart';
import 'ripe_ipmap_client.dart';

class MultiPlaneAdjudicator {
  static const Duration defaultTimeout = Duration(seconds: 15);
  static const double verifiedMaxRttMs = 30.0;
  static const double verifiedMaxDistanceKm = 1000.0;
  static const double anycastDistanceKm = 2000.0;
  static const double inheritMaxDistanceKm = 500.0;
  static const double likelyMaxRttMs = 100.0;
  static const double likelyMinRatio = 2.0;
  static const double likelyMinMarginMs = 20.0;
  static const double moderateMaxRttMs = 120.0;
  static const double moderateMinRatio = 1.5;
  static const double moderateMinMarginMs = 30.0;
  static const double probeCandidateMaxKm = 1000.0;
  static const double ipMapMetroRadiusKm = 150.0;
  static const double outlierNeighborRadiusKm = 150.0;
  static const double maxPlane3Score = 3.5;
  static const int maxCandidates = 3;

  final http.Client? _client;
  final Duration timeout;
  final Duration globalpingPollInterval;
  final Duration checkHostPollInterval;
  final DateTime Function() _now;
  final GlobalpingProbeClient? _globalpingClient;
  final CheckHostClient? _checkHostClient;
  final RipeIpMapClient? _ipMapClient;
  final BgpRoutingClient? _bgpClient;

  const MultiPlaneAdjudicator({
    http.Client? client,
    this.timeout = defaultTimeout,
    this.globalpingPollInterval = const Duration(milliseconds: 500),
    this.checkHostPollInterval = const Duration(milliseconds: 400),
    DateTime Function()? now,
    GlobalpingProbeClient? globalpingClient,
    CheckHostClient? checkHostClient,
    RipeIpMapClient? ipMapClient,
    BgpRoutingClient? bgpClient,
  })  : _client = client,
        _now = now ?? DateTime.now,
        _globalpingClient = globalpingClient,
        _checkHostClient = checkHostClient,
        _ipMapClient = ipMapClient,
        _bgpClient = bgpClient;

  Future<AdjudicationReport> adjudicate(
    String ip,
    List<LocationGroup> groups, {
    http.Client? client,
  }) async {
    final nowTime = _now();
    if (ip.trim().isEmpty || groups.isEmpty) {
      return AdjudicationReport(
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
      return AdjudicationReport(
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

    final gpClient = _globalpingClient ??
        GlobalpingProbeClient(pollInterval: globalpingPollInterval, now: _now);
    final chClient = _checkHostClient ??
        CheckHostClient(pollInterval: checkHostPollInterval, now: _now);
    final ipMapClient = _ipMapClient ?? const RipeIpMapClient();
    final bgpClient = _bgpClient ?? BgpRoutingClient(now: _now);

    try {
      final overallDeadline = _now().add(timeout);

      // Wave 1: Parallel fan-out across all 4 independent adjudication planes.
      final wave1Start = _now();
      final gpWave1Fut = gpClient.runWave1Icmp(
        ip: ip,
        groups: groups,
        candidateIndices: candidateIndices,
        httpClient: httpClient,
        deadline: overallDeadline,
      );
      final chWave1Fut = chClient.runWave1WorldwidePing(
        ip: ip,
        httpClient: httpClient,
        deadline: overallDeadline,
      );
      final ipMapTimeout = _cappedDuration(
        RipeIpMapClient.defaultBudget,
        overallDeadline,
        wave1Start,
      );
      final ipMapFut = ipMapClient.locate(
        ip,
        httpClient: httpClient,
        timeout: ipMapTimeout,
      );
      final bgpFut = bgpClient.query(
        ip,
        httpClient: httpClient,
        deadline: overallDeadline,
      );

      final wave1Active = await Future.wait([gpWave1Fut, chWave1Fut]);
      final gpWave1 = wave1Active[0];
      final chWave1 = wave1Active[1];

      var gpFinal = gpWave1;
      var chFinal = chWave1;

      final wave1Probes = [...gpWave1.probes, ...chWave1.probes];
      final wave1DirectCount =
          wave1Probes.where((p) => p.reachedTarget && !p.isSatellite).length;
      final wave1HadLoss =
          gpWave1.finishedLoss100Count > 0 || chWave1.finishedLoss100Count > 0;

      // Wave 2: Conditional parallel escalation if Wave 1 got 0 direct replies & ping was blocked.
      if (wave1DirectCount == 0 &&
          wave1HadLoss &&
          _now().isBefore(overallDeadline)) {
        final canRunGpWave2 =
            !gpWave1.rateLimited && gpWave1.finishedLoss100Count > 0;
        final canRunChWave2 =
            !chWave1.rateLimited && chWave1.finishedLoss100Count > 0;

        final gpWave2Fut = canRunGpWave2
            ? gpClient.runWave2Cascade(
                ip: ip,
                groups: groups,
                candidateIndices: candidateIndices,
                httpClient: httpClient,
                deadline: overallDeadline,
              )
            : Future<ActiveEngineWaveResult>.value(gpWave1);

        final chWave2Fut = canRunChWave2
            ? chClient.runWave2Cascade(
                ip: ip,
                groups: groups,
                candidateIndices: candidateIndices,
                httpClient: httpClient,
                deadline: overallDeadline,
              )
            : Future<ActiveEngineWaveResult>.value(chWave1);

        final wave2Active = await Future.wait([gpWave2Fut, chWave2Fut]);
        if (canRunGpWave2) gpFinal = wave2Active[0];
        if (canRunChWave2) chFinal = wave2Active[1];
      }

      final passiveResults = await Future.wait([ipMapFut, bgpFut]);
      final ipMapResult = passiveResults[0] as IpMapResult;
      final bgpResult = passiveResults[1] as BgpRoutingResult;

      return _evaluateMultiPlane(
        ip: ip,
        groups: groups,
        candidateIndices: candidateIndices,
        gpResult: gpFinal,
        chResult: chFinal,
        ipMapResult: ipMapResult,
        bgpResult: bgpResult,
        measuredAt: _now(),
      );
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  Duration _cappedDuration(
    Duration desired,
    DateTime overallDeadline,
    DateTime now,
  ) {
    final rem = overallDeadline.difference(now);
    if (rem <= Duration.zero) return Duration.zero;
    return desired < rem ? desired : rem;
  }

  AdjudicationReport _evaluateMultiPlane({
    required String ip,
    required List<LocationGroup> groups,
    required List<int> candidateIndices,
    required ActiveEngineWaveResult gpResult,
    required ActiveEngineWaveResult chResult,
    required IpMapResult ipMapResult,
    required BgpRoutingResult bgpResult,
    required DateTime measuredAt,
  }) {
    final allProbes = [...gpResult.probes, ...chResult.probes];
    final probeSources = <ProbeSource>{
      for (final p in allProbes) p.source,
    };
    final winningMethod = _pickWinningMethod(allProbes, gpResult, chResult);
    final hadPingLoss = gpResult.finishedLoss100Count > 0 ||
        chResult.finishedLoss100Count > 0;

    final rawDirect = allProbes
        .where((p) => p.reachedTarget && !p.isSatellite)
        .toList();
    final traceOnlyProbes = allProbes
        .where((p) => !p.reachedTarget && !p.isSatellite)
        .toList();

    final outlierSet = _detectSingleProbeOutliers(rawDirect);
    final sanitizedDirect = [
      for (var i = 0; i < rawDirect.length; i++)
        if (!outlierSet.contains(i)) rawDirect[i],
    ];

    // Collect border PTR geohints from Wave-2 MTR / Traceroute hops.
    final borderPtrHints = <PtrGeohint>[];
    for (final p in allProbes) {
      final ptr = p.borderPtr;
      if (ptr != null && ptr.isNotEmpty) {
        borderPtrHints.addAll(AdjudicationUtils.extractPtrGeohints(ptr));
      }
    }

    // ── STEP 1: ANYCAST CONSENSUS GATE ──────────────────────────────────────────
    if (sanitizedDirect.isNotEmpty) {
      final fastDirect = sanitizedDirect
          .where((p) => p.minRttMs <= verifiedMaxRttMs)
          .toList()
        ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));
      var activeAnycast = false;
      for (var i = 0; i < fastDirect.length && !activeAnycast; i++) {
        for (var j = i + 1; j < fastDirect.length; j++) {
          if (LocationConsensus.distanceKm(
                fastDirect[i].latLng,
                fastDirect[j].latLng,
              ) >
              anycastDistanceKm) {
            activeAnycast = true;
            break;
          }
        }
      }
      if (activeAnycast) {
        final fastest = fastDirect.first;
        final signals = _buildAnycastSignals(
          fastDirect: fastDirect,
          ipMap: ipMapResult,
          bgp: bgpResult,
        );
        return AdjudicationReport(
          ip: ip,
          outcome: LatencyOutcome.anycast,
          verdictsByGroupIndex: {
            for (var i = 0; i < groups.length; i++) i: ClusterVerdict.anycast,
          },
          bestEvidence: ProbeEvidence(
            city: fastest.city,
            country: fastest.country,
            minRttMs: fastest.minRttMs,
            source: fastest.source,
          ),
          ruledOutCount: 0,
          measuredAt: measuredAt,
          probeMethod: winningMethod,
          signals: signals,
          routedPrefix: bgpResult.routedPrefix,
          originAsn: bgpResult.originAsn,
          confidenceOverride: ConsensusConfidence.high,
          probeSources: probeSources,
        );
      }
    } else if (ipMapResult.simpleAnycast ||
        (ipMapResult.isAnycast && bgpResult.bgpAnycastLikely)) {
      final signals = _buildAnycastSignals(
        fastDirect: const [],
        ipMap: ipMapResult,
        bgp: bgpResult,
      );
      return AdjudicationReport(
        ip: ip,
        outcome: LatencyOutcome.anycast,
        verdictsByGroupIndex: {
          for (var i = 0; i < groups.length; i++) i: ClusterVerdict.anycast,
        },
        ruledOutCount: 0,
        measuredAt: measuredAt,
        probeMethod: winningMethod,
        signals: signals,
        routedPrefix: bgpResult.routedPrefix,
        originAsn: bgpResult.originAsn,
        confidenceOverride: ConsensusConfidence.medium,
        probeSources: probeSources,
      );
    }

    // ── STEP 2: TIER 1 HARD PHYSICS PROOF ──────────────────────────────────────
    if (sanitizedDirect.isNotEmpty) {
      final sortedDirect = [...sanitizedDirect]
        ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));
      final lowestDirect = sortedDirect.first;

      final candidateEvals = <int, _PointEval>{};
      for (final cIdx in candidateIndices) {
        candidateEvals[cIdx] =
            _evaluateAnchor(groups[cIdx].anchorLatLng!, sortedDirect);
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
              source: candEval.probe!.source,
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
        if (verdicts[i] == ClusterVerdict.ruledOut) {
          ruledOutCount++;
        } else if (verdicts[i] == ClusterVerdict.verified) {
          final ev = evidenceByGroup[i];
          if (ev != null &&
              (bestVerifiedEvidence == null ||
                  ev.minRttMs < bestVerifiedEvidence.minRttMs)) {
            bestVerifiedEvidence = ev;
          }
        }
      }

      final allRuledOut = ruledOutCount == groups.length;
      final discovered = allRuledOut
          ? _findUnlistedRealLocation(
              sortedDirect: sortedDirect,
              ipMap: ipMapResult,
              bgp: bgpResult,
            )
          : null;

      final hasVerified = bestVerifiedEvidence != null ||
          verdicts.values.any((v) => v == ClusterVerdict.verified);

      if (hasVerified || ruledOutCount > 0) {
        final signals = _collectClusterSignals(
          groups: groups,
          verdicts: verdicts,
          bestVerifiedEvidence: bestVerifiedEvidence,
          ipMap: ipMapResult,
          bgp: bgpResult,
          borderPtrHints: borderPtrHints,
          discovered: discovered,
        );
        return AdjudicationReport(
          ip: ip,
          outcome: LatencyOutcome.verified,
          verdictsByGroupIndex: verdicts,
          evidenceByGroupIndex: evidenceByGroup,
          bestEvidence: bestVerifiedEvidence ??
              ProbeEvidence(
                city: lowestDirect.city,
                country: lowestDirect.country,
                minRttMs: lowestDirect.minRttMs,
                source: lowestDirect.source,
              ),
          ruledOutCount: ruledOutCount,
          measuredAt: measuredAt,
          probeMethod: winningMethod,
          signals: signals,
          routedPrefix: bgpResult.routedPrefix,
          originAsn: bgpResult.originAsn,
          discoveredLocation: discovered,
          confidenceOverride:
              allRuledOut && discovered == null
                  ? ConsensusConfidence.low
                  : ConsensusConfidence.high,
          probeSources: probeSources,
        );
      }
    }

    // ── STEP 3: TIER 2 MULTI-PLANE EVIDENCE FUSION ─────────────────────────────
    final tier2Probes = [
      ...sanitizedDirect,
      if (sanitizedDirect.isEmpty) ...traceOnlyProbes,
    ];
    final p1ScoreResult = _scorePlane1Relative(
      groups: groups,
      candidateIndices: candidateIndices,
      probes: tier2Probes,
      isTraceOnly: sanitizedDirect.isEmpty && traceOnlyProbes.isNotEmpty,
    );

    final totalNonRuledOutWeight = groups.fold<double>(
      0.0,
      (sum, g) => sum + g.totalWeight,
    );

    final candidateScores = <int, _CandidateFusionScore>{};
    for (final cIdx in candidateIndices) {
      final group = groups[cIdx];
      final anchor = group.anchorLatLng!;
      final p1 = p1ScoreResult.winnerIdx == cIdx ? p1ScoreResult.score : 0.0;
      final p2Eval = _scorePlane2IpMap(group, anchor, ipMapResult);
      final p3Eval = _scorePlane3Bgp(
        group,
        anchor,
        bgpResult,
        borderPtrHints: borderPtrHints,
        ipMapUsedReverseDnsForGroup: p2Eval.usedReverseDns,
      );
      final p4 =
          totalNonRuledOutWeight > 0 ? group.totalWeight / totalNonRuledOutWeight : 0.0;

      final independent = p1 + p2Eval.score + p3Eval.score;
      final total = independent + p4;
      final activePlanes = <EvidencePlane>{
        if (p1 > 0) EvidencePlane.activeRtt,
        if (p2Eval.score > 0) EvidencePlane.ripeIpMap,
        if (p3Eval.score > 0) EvidencePlane.bgpRouting,
      };
      final signals = <AdjudicationSignal>[
        if (p1 > 0 && p1ScoreResult.probe != null)
          AdjudicationSignal(
            plane: EvidencePlane.activeRtt,
            source: p1ScoreResult.probe!.source == ProbeSource.checkHost
                ? 'Check-Host'
                : 'Globalping',
            summary:
                '${p1ScoreResult.probe!.city.isNotEmpty ? p1ScoreResult.probe!.city : p1ScoreResult.probe!.country} ${_probeLabel(p1ScoreResult.probe!)} ${p1ScoreResult.probe!.minRttMs.toStringAsFixed(1)} ms',
            score: p1,
            targetGroupIndex: cIdx,
          ),
        ...p2Eval.signals.map((s) => AdjudicationSignal(
              plane: s.plane,
              source: s.source,
              summary: s.summary,
              score: s.score,
              targetGroupIndex: cIdx,
            )),
        ...p3Eval.signals.map((s) => AdjudicationSignal(
              plane: s.plane,
              source: s.source,
              summary: s.summary,
              score: s.score,
              targetGroupIndex: cIdx,
            )),
      ];

      candidateScores[cIdx] = _CandidateFusionScore(
        groupIdx: cIdx,
        p1: p1,
        p2: p2Eval.score,
        p3: p3Eval.score,
        p4: p4,
        independentScore: independent,
        totalScore: total,
        activePlanes: activePlanes,
        signals: signals,
      );
    }

    final rankedScores = candidateScores.values.toList()
      ..sort((a, b) {
        final indCmp = b.independentScore.compareTo(a.independentScore);
        if (indCmp != 0) return indCmp;
        final totCmp = b.totalScore.compareTo(a.totalScore);
        if (totCmp != 0) return totCmp;
        return a.groupIdx.compareTo(b.groupIdx);
      });

    if (rankedScores.isNotEmpty) {
      final top = rankedScores.first;
      final runnerUpInd =
          rankedScores.length >= 2 ? rankedScores[1].independentScore : 0.0;
      final topAnchor = groups[top.groupIdx].anchorLatLng!;
      final contradicted = sanitizedDirect.isNotEmpty &&
          _evaluateAnchor(topAnchor, sanitizedDirect).verdict ==
              ClusterVerdict.ruledOut;

      if (top.independentScore >= 3.0 &&
          (top.independentScore - runnerUpInd) >= 2.0 &&
          !contradicted) {
        final conf = (top.activePlanes.length >= 2 &&
                top.independentScore >= 4.5 &&
                runnerUpInd == 0.0)
            ? ConsensusConfidence.high
            : ConsensusConfidence.medium;

        final verdicts = <int, ClusterVerdict>{};
        final evidenceByGroup = <int, ProbeEvidence>{};

        ProbeEvidence? bestEvidence;
        if (p1ScoreResult.winnerIdx == top.groupIdx &&
            p1ScoreResult.probe != null) {
          final pr = p1ScoreResult.probe!;
          bestEvidence = ProbeEvidence(
            city: pr.city,
            country: pr.country,
            minRttMs: pr.minRttMs,
            distanceKm: p1ScoreResult.distanceKm,
            source: pr.source,
          );
        }

        for (final cIdx in candidateIndices) {
          if (cIdx == top.groupIdx) {
            verdicts[cIdx] = ClusterVerdict.likely;
            if (bestEvidence != null) {
              evidenceByGroup[cIdx] = bestEvidence;
            }
          } else {
            verdicts[cIdx] = ClusterVerdict.plausible;
          }
        }

        final candidateSet = candidateIndices.toSet();
        for (var i = 0; i < groups.length; i++) {
          if (candidateSet.contains(i)) continue;
          final anchor = groups[i].anchorLatLng;
          if (anchor != null &&
              LocationConsensus.distanceKm(anchor, topAnchor) <=
                  inheritMaxDistanceKm) {
            verdicts[i] = ClusterVerdict.likely;
            if (bestEvidence != null && p1ScoreResult.probe != null) {
              evidenceByGroup[i] = ProbeEvidence(
                city: bestEvidence.city,
                country: bestEvidence.country,
                minRttMs: bestEvidence.minRttMs,
                distanceKm: LocationConsensus.distanceKm(
                  p1ScoreResult.probe!.latLng,
                  anchor,
                ),
                source: bestEvidence.source,
              );
            }
          } else {
            verdicts[i] = ClusterVerdict.plausible;
          }
        }

        return AdjudicationReport(
          ip: ip,
          outcome: LatencyOutcome.likely,
          verdictsByGroupIndex: verdicts,
          evidenceByGroupIndex: evidenceByGroup,
          bestEvidence: bestEvidence,
          ruledOutCount: 0,
          measuredAt: measuredAt,
          probeMethod: winningMethod,
          signals: top.signals,
          routedPrefix: bgpResult.routedPrefix,
          originAsn: bgpResult.originAsn,
          confidenceOverride: conf,
          probeSources: probeSources,
        );
      }
    }

    // ── STEP 4: GRACEFUL FALLBACK ──────────────────────────────────────────────
    final gpDown = gpResult.rateLimited ||
        (gpResult.probes.isEmpty && gpResult.finishedLoss100Count == 0 && (gpResult.httpFailed || gpResult.noProbesFound));
    final chDown = chResult.rateLimited ||
        (chResult.probes.isEmpty && chResult.finishedLoss100Count == 0 && (chResult.httpFailed || chResult.noProbesFound));
    final ipMapDown = ipMapResult.httpFailed;
    final bgpDown = bgpResult.allFailed;

    if (allProbes.isEmpty && !hadPingLoss && gpDown && chDown && ipMapDown && bgpDown) {
      final anyRateLimited = gpResult.rateLimited || chResult.rateLimited;
      return AdjudicationReport(
        ip: ip,
        outcome:
            anyRateLimited ? LatencyOutcome.rateLimited : LatencyOutcome.failed,
        verdictsByGroupIndex: const {},
        ruledOutCount: 0,
        measuredAt: measuredAt,
        rateLimitResetAt: gpResult.rateLimitResetAt ?? chResult.rateLimitResetAt,
        probeSources: probeSources,
      );
    }

    final passiveSignals = [
      for (final cs in rankedScores) ...cs.signals,
    ];
    ProbeEvidence? fallbackEvidence;
    if (tier2Probes.isNotEmpty) {
      final sorted = [...tier2Probes]
        ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));
      final p = sorted.first;
      fallbackEvidence = ProbeEvidence(
        city: p.city,
        country: p.country,
        minRttMs: p.minRttMs,
        source: p.source,
      );
    }

    return AdjudicationReport(
      ip: ip,
      outcome: LatencyOutcome.inconclusive,
      verdictsByGroupIndex: {
        for (var i = 0; i < groups.length; i++) i: ClusterVerdict.plausible,
      },
      bestEvidence: fallbackEvidence,
      ruledOutCount: 0,
      measuredAt: measuredAt,
      pingBlocked: sanitizedDirect.isEmpty && hadPingLoss,
      probeMethod: winningMethod,
      signals: passiveSignals,
      routedPrefix: bgpResult.routedPrefix,
      originAsn: bgpResult.originAsn,
      probeSources: probeSources,
    );
  }

  /// Single-probe outlier guard: strips a direct probe if >= 2 nearby probes
  /// (<= 150 km) both report RTTs > 3 * rtt + 30 ms.
  Set<int> _detectSingleProbeOutliers(List<ActiveProbe> direct) {
    final outliers = <int>{};
    if (direct.length < 3) return outliers;
    for (var i = 0; i < direct.length; i++) {
      final p = direct[i];
      final neighbors = <ActiveProbe>[];
      for (var j = 0; j < direct.length; j++) {
        if (i == j) continue;
        if (LocationConsensus.distanceKm(p.latLng, direct[j].latLng) <=
            outlierNeighborRadiusKm) {
          neighbors.add(direct[j]);
        }
      }
      if (neighbors.length >= 2 &&
          neighbors.every((q) => q.minRttMs > 3.0 * p.minRttMs + 30.0)) {
        outliers.add(i);
      }
    }
    return outliers;
  }

  _PointEval _evaluateAnchor(
    LatLng anchor,
    List<ActiveProbe> sortedDirect,
  ) {
    ActiveProbe? ruleOutProbe;
    double? ruleOutDistKm;
    ActiveProbe? fastProbe;
    double? fastDistKm;

    for (final probe in sortedDirect) {
      final d = LocationConsensus.distanceKm(probe.latLng, anchor);
      final maxDist = probe.minRttMs * 100.0 + probe.quantizationSlackKm;
      if (ruleOutProbe == null &&
          maxDist < d - LocationConsensus.maxGroupSpreadKm) {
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
      return _PointEval(
        verdict: ClusterVerdict.ruledOut,
        probe: ruleOutProbe,
        evidence: ProbeEvidence(
          city: ruleOutProbe.city,
          country: ruleOutProbe.country,
          minRttMs: ruleOutProbe.minRttMs,
          distanceKm: ruleOutDistKm,
          source: ruleOutProbe.source,
        ),
      );
    }
    if (fastProbe != null) {
      return _PointEval(
        verdict: ClusterVerdict.verified,
        probe: fastProbe,
        evidence: ProbeEvidence(
          city: fastProbe.city,
          country: fastProbe.country,
          minRttMs: fastProbe.minRttMs,
          distanceKm: fastDistKm,
          source: fastProbe.source,
        ),
      );
    }
    return const _PointEval(verdict: ClusterVerdict.plausible);
  }

  DiscoveredLocation? _findUnlistedRealLocation({
    required List<ActiveProbe> sortedDirect,
    required IpMapResult ipMap,
    required BgpRoutingResult bgp,
  }) {
    final fast = sortedDirect
        .where((p) => p.minRttMs <= verifiedMaxRttMs)
        .toList();
    if (fast.isEmpty) return null;

    for (final anchor in fast) {
      final peers = fast
          .where(
            (other) =>
                LocationConsensus.distanceKm(anchor.latLng, other.latLng) <=
                inheritMaxDistanceKm,
          )
          .toList();
      final corroboratedBy = <String>{
        if (peers.any((p) => p.source == ProbeSource.checkHost)) 'Check-Host',
        if (peers.any((p) => p.source == ProbeSource.globalping)) 'Globalping',
      };
      if (ipMap.latLng != null &&
          LocationConsensus.distanceKm(anchor.latLng, ipMap.latLng!) <=
              inheritMaxDistanceKm) {
        corroboratedBy.add('RIPE IPmap');
      }
      if (bgp.risDirectPeeringLocus != null &&
          LocationConsensus.distanceKm(
                anchor.latLng,
                bgp.risDirectPeeringLocus!.latLng,
              ) <=
              inheritMaxDistanceKm) {
        corroboratedBy.add('RIS BGP');
      }

      if (peers.length >= 2 || corroboratedBy.length >= 2) {
        final city = anchor.city.trim().isNotEmpty
            ? anchor.city.trim()
            : (ipMap.city ?? '');
        final country = anchor.country.trim().isNotEmpty
            ? anchor.country.trim()
            : (ipMap.country ?? '');
        return DiscoveredLocation(
          city: city,
          country: country,
          latLng: anchor.latLng,
          minRttMs: anchor.minRttMs,
          corroboratedBy: corroboratedBy.toList(),
        );
      }
    }
    return null;
  }

  ({
    int? winnerIdx,
    double score,
    ActiveProbe? probe,
    double? distanceKm,
  }) _scorePlane1Relative({
    required List<LocationGroup> groups,
    required List<int> candidateIndices,
    required List<ActiveProbe> probes,
    required bool isTraceOnly,
  }) {
    if (probes.isEmpty) {
      return (winnerIdx: null, score: 0.0, probe: null, distanceKm: null);
    }

    final sortedProbes = [...probes]
      ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));

    final bestByCandidate = <int, ({ActiveProbe probe, double distanceKm})>{};
    for (final cIdx in candidateIndices) {
      final anchor = groups[cIdx].anchorLatLng;
      if (anchor == null) continue;
      ActiveProbe? best;
      double? bestDist;
      for (final probe in sortedProbes) {
        final d = LocationConsensus.distanceKm(probe.latLng, anchor);
        if (d <= probeCandidateMaxKm) {
          if (best == null || probe.minRttMs < best.minRttMs) {
            best = probe;
            bestDist = d;
          }
        }
      }
      if (best != null) {
        bestByCandidate[cIdx] = (probe: best, distanceKm: bestDist!);
      }
    }

    if (bestByCandidate.length < 2) {
      return (winnerIdx: null, score: 0.0, probe: null, distanceKm: null);
    }

    final ranked = bestByCandidate.entries.toList()
      ..sort((a, b) {
        final cmp = a.value.probe.minRttMs.compareTo(b.value.probe.minRttMs);
        if (cmp != 0) return cmp;
        return a.key.compareTo(b.key);
      });

    final best = ranked[0];
    final second = ranked[1];
    final bestRtt = best.value.probe.minRttMs;
    final secondRtt = second.value.probe.minRttMs;

    final strongClearance = bestRtt < likelyMaxRttMs &&
        secondRtt >= bestRtt * likelyMinRatio &&
        (secondRtt - bestRtt) >= likelyMinMarginMs;

    if (strongClearance) {
      if (isTraceOnly) {
        var hasSharedSubnet = false;
        for (var i = 0; i < ranked.length && !hasSharedSubnet; i++) {
          final ipA = ranked[i].value.probe.borderIp;
          if (ipA == null) continue;
          for (var j = i + 1; j < ranked.length; j++) {
            final ipB = ranked[j].value.probe.borderIp;
            if (ipB == null) continue;
            if (AdjudicationUtils.sameBorderSubnet(ipA, ipB)) {
              hasSharedSubnet = true;
              break;
            }
          }
        }
        final hopOk = best.value.probe.hopNumber >= 4;
        if (hasSharedSubnet || hopOk) {
          return (
            winnerIdx: best.key,
            score: 3.0,
            probe: best.value.probe,
            distanceKm: best.value.distanceKm,
          );
        }
        return (winnerIdx: null, score: 0.0, probe: null, distanceKm: null);
      }

      return (
        winnerIdx: best.key,
        score: 4.0,
        probe: best.value.probe,
        distanceKm: best.value.distanceKm,
      );
    }

    // Moderate global gradient (corroboration-only, cannot qualify on its own).
    if (!isTraceOnly &&
        probes.length >= 3 &&
        bestRtt < moderateMaxRttMs &&
        secondRtt >= bestRtt * moderateMinRatio &&
        (secondRtt - bestRtt) >= moderateMinMarginMs) {
      return (
        winnerIdx: best.key,
        score: 1.5,
        probe: best.value.probe,
        distanceKm: best.value.distanceKm,
      );
    }

    return (winnerIdx: null, score: 0.0, probe: null, distanceKm: null);
  }

  ({
    double score,
    bool usedReverseDns,
    List<AdjudicationSignal> signals,
  }) _scorePlane2IpMap(
    LocationGroup group,
    LatLng anchor,
    IpMapResult ipMap,
  ) {
    if (!ipMap.hasLocation || ipMap.latLng == null) {
      return (score: 0.0, usedReverseDns: false, signals: const []);
    }

    final gCountry = LocationConsensus.normalizeCountry(group.country);
    final iCountry = LocationConsensus.normalizeCountry(
      ipMap.country ?? ipMap.countryCode ?? '',
    );
    final sameCountry = gCountry.isNotEmpty &&
        iCountry.isNotEmpty &&
        gCountry == iCountry;
    final gCity = LocationConsensus.normalizeCity(group.city);
    final iCity = LocationConsensus.normalizeCity(ipMap.city ?? '');
    final sameCityName = sameCountry &&
        gCity.isNotEmpty &&
        iCity.isNotEmpty &&
        gCity == iCity;

    final distKm = LocationConsensus.distanceKm(ipMap.latLng!, anchor);
    final metroMatch = distKm <= ipMapMetroRadiusKm || sameCityName;

    if (metroMatch) {
      final score = ipMap.metroScore > 0 ? ipMap.metroScore : 1.0;
      final enginesText = ipMap.activeEngines.isNotEmpty
          ? ipMap.activeEngines.join(', ')
          : 'locate';
      final cityText = ipMap.city?.isNotEmpty == true
          ? ipMap.city!
          : ipMap.country ?? 'Match';
      return (
        score: score,
        usedReverseDns: ipMap.hasReverseDnsEngine,
        signals: [
          AdjudicationSignal(
            plane: EvidencePlane.ripeIpMap,
            source: 'RIPE IPmap',
            summary: '$cityText ($enginesText)',
            score: score,
          ),
        ],
      );
    }

    if (sameCountry) {
      final score = ipMap.metroScore >= 2.0 ? 0.5 : 0.25;
      return (
        score: score,
        usedReverseDns: ipMap.hasReverseDnsEngine,
        signals: [
          AdjudicationSignal(
            plane: EvidencePlane.ripeIpMap,
            source: 'RIPE IPmap',
            summary: 'Country match (${ipMap.countryCode ?? ipMap.country})',
            score: score,
          ),
        ],
      );
    }

    return (score: 0.0, usedReverseDns: false, signals: const []);
  }

  ({
    double score,
    List<AdjudicationSignal> signals,
  }) _scorePlane3Bgp(
    LocationGroup group,
    LatLng anchor,
    BgpRoutingResult bgp, {
    required List<PtrGeohint> borderPtrHints,
    required bool ipMapUsedReverseDnsForGroup,
  }) {
    var total = 0.0;
    final signals = <AdjudicationSignal>[];
    final gCountry = LocationConsensus.normalizeCountry(group.country);
    final gCity = LocationConsensus.normalizeCity(group.city);

    // 3.1 Prefix-specific Operator Geofeed / geoloc:
    final gf = bgp.geofeedMatch;
    if (gf != null) {
      var matchedMetro = false;
      var matchedCountry = false;
      if (gf.latLng != null &&
          LocationConsensus.distanceKm(gf.latLng!, anchor) <=
              ipMapMetroRadiusKm) {
        matchedMetro = true;
      } else {
        final gfCountry = LocationConsensus.normalizeCountry(gf.country ?? '');
        final gfCity = LocationConsensus.normalizeCity(gf.city ?? '');
        if (gCountry.isNotEmpty && gfCountry == gCountry) {
          if (gfCity.isNotEmpty && gCity.isNotEmpty && gfCity == gCity) {
            matchedMetro = true;
          } else {
            matchedCountry = true;
          }
        }
      }
      if (matchedMetro) {
        total += 3.0;
        signals.add(AdjudicationSignal(
          plane: EvidencePlane.bgpRouting,
          source: 'Geofeed',
          summary: '${gf.sourceLabel} -> ${gf.city ?? group.city}',
          score: 3.0,
        ));
      } else if (matchedCountry) {
        total += 1.0;
        signals.add(AdjudicationSignal(
          plane: EvidencePlane.bgpRouting,
          source: 'Geofeed',
          summary: '${gf.sourceLabel} (${gf.country})',
          score: 1.0,
        ));
      }
    }

    // 3.2 RIPE RIS Direct 1-Hop Peering Locality:
    final ris = bgp.risDirectPeeringLocus;
    if (ris != null &&
        LocationConsensus.distanceKm(ris.latLng, anchor) <=
            inheritMaxDistanceKm) {
      total += 2.0;
      signals.add(AdjudicationSignal(
        plane: EvidencePlane.bgpRouting,
        source: 'RIS BGP',
        summary:
            '1-hop direct peering (${bgp.risDirectRrcCount} RRC${bgp.risDirectRrcCount == 1 ? '' : 's'} in ${ris.city})',
        score: 2.0,
      ));
    }

    // 3.3 Geographic BGP Communities:
    final comm = bgp.bgpCommunityLocus;
    if (comm != null &&
        LocationConsensus.distanceKm(comm.latLng, anchor) <=
            inheritMaxDistanceKm) {
      total += 1.5;
      signals.add(AdjudicationSignal(
        plane: EvidencePlane.bgpRouting,
        source: 'BGP Comm',
        summary: 'Ingress community tag -> ${comm.city}',
        score: 1.5,
      ));
    }

    // 3.4 Scope-Gated PeeringDB ASN Footprint:
    final pdb = bgp.peeringDbLocus;
    if (pdb != null &&
        LocationConsensus.distanceKm(pdb.latLng, anchor) <=
            inheritMaxDistanceKm) {
      total += 1.0;
      signals.add(AdjudicationSignal(
        plane: EvidencePlane.bgpRouting,
        source: 'PeeringDB',
        summary: 'Regional ASN footprint in ${pdb.city}',
        score: 1.0,
      ));
    }

    // 3.5 Conservative PTR / Border-Hop Geohint (deduped against IPmap rDNS):
    var ptrAdded = false;
    if (!ipMapUsedReverseDnsForGroup) {
      for (final hint in bgp.ptrGeohints) {
        if (LocationConsensus.distanceKm(hint.hub.latLng, anchor) <=
            ipMapMetroRadiusKm) {
          total += 0.75;
          ptrAdded = true;
          signals.add(AdjudicationSignal(
            plane: EvidencePlane.bgpRouting,
            source: 'PTR Geohint',
            summary: 'Target PTR "${hint.token}" -> ${hint.hub.city}',
            score: 0.75,
          ));
          break;
        }
      }
    }
    if (!ptrAdded) {
      for (final hint in borderPtrHints) {
        if (LocationConsensus.distanceKm(hint.hub.latLng, anchor) <=
            ipMapMetroRadiusKm) {
          total += 0.75;
          signals.add(AdjudicationSignal(
            plane: EvidencePlane.bgpRouting,
            source: 'Border PTR',
            summary: 'Border hop "${hint.token}" -> ${hint.hub.city}',
            score: 0.75,
          ));
          break;
        }
      }
    }

    return (score: math.min(maxPlane3Score, total), signals: signals);
  }

  List<AdjudicationSignal> _buildAnycastSignals({
    required List<ActiveProbe> fastDirect,
    required IpMapResult ipMap,
    required BgpRoutingResult bgp,
  }) {
    final signals = <AdjudicationSignal>[];
    if (fastDirect.isNotEmpty) {
      final continents = fastDirect
          .map((p) => AdjudicationUtils.countryToContinent(p.country) ?? p.country)
          .where((s) => s.isNotEmpty)
          .toSet();
      final bySource = <String>{
        if (fastDirect.any((p) => p.source == ProbeSource.checkHost)) 'Check-Host',
        if (fastDirect.any((p) => p.source == ProbeSource.globalping)) 'Globalping',
      };
      signals.add(AdjudicationSignal(
        plane: EvidencePlane.activeRtt,
        source: bySource.join(' + '),
        summary:
            '<= 30 ms across ${continents.length} region${continents.length == 1 ? '' : 's'} (min ${fastDirect.first.minRttMs.toStringAsFixed(1)} ms)',
        supportsAnycast: true,
      ));
    }
    if (ipMap.simpleAnycast || ipMap.isAnycast) {
      signals.add(AdjudicationSignal(
        plane: EvidencePlane.ripeIpMap,
        source: 'RIPE IPmap',
        summary: ipMap.latencyClusters > 0
            ? 'Anycast across ${ipMap.latencyClusters} Atlas clusters'
            : 'simple-anycast confirmed',
        supportsAnycast: true,
      ));
    }
    if (bgp.bgpAnycastLikely) {
      signals.add(const AdjudicationSignal(
        plane: EvidencePlane.bgpRouting,
        source: 'RIS BGP',
        summary: 'Multi-continent direct peering',
        supportsAnycast: true,
      ));
    }
    return signals;
  }

  List<AdjudicationSignal> _collectClusterSignals({
    required List<LocationGroup> groups,
    required Map<int, ClusterVerdict> verdicts,
    required ProbeEvidence? bestVerifiedEvidence,
    required IpMapResult ipMap,
    required BgpRoutingResult bgp,
    required List<PtrGeohint> borderPtrHints,
    required DiscoveredLocation? discovered,
  }) {
    final signals = <AdjudicationSignal>[];
    if (bestVerifiedEvidence != null) {
      final srcName = bestVerifiedEvidence.source == ProbeSource.checkHost
          ? 'Check-Host'
          : 'Globalping';
      signals.add(AdjudicationSignal(
        plane: EvidencePlane.activeRtt,
        source: srcName,
        summary:
            '${bestVerifiedEvidence.locationLabel} ${bestVerifiedEvidence.minRttMs.toStringAsFixed(1)} ms',
        score: 4.0,
      ));
    }

    var targetIdx = -1;
    for (var i = 0; i < groups.length; i++) {
      if (verdicts[i] == ClusterVerdict.verified) {
        targetIdx = i;
        break;
      }
    }
    if (targetIdx != -1 && groups[targetIdx].anchorLatLng != null) {
      final anchor = groups[targetIdx].anchorLatLng!;
      final p2 = _scorePlane2IpMap(groups[targetIdx], anchor, ipMap);
      signals.addAll(p2.signals);
      final p3 = _scorePlane3Bgp(
        groups[targetIdx],
        anchor,
        bgp,
        borderPtrHints: borderPtrHints,
        ipMapUsedReverseDnsForGroup: p2.usedReverseDns,
      );
      signals.addAll(p3.signals);
    } else if (discovered != null && ipMap.hasLocation && ipMap.latLng != null) {
      if (LocationConsensus.distanceKm(discovered.latLng, ipMap.latLng!) <=
          inheritMaxDistanceKm) {
        signals.add(AdjudicationSignal(
          plane: EvidencePlane.ripeIpMap,
          source: 'RIPE IPmap',
          summary: '${ipMap.city ?? ipMap.country} corroborates probe locus',
          score: ipMap.metroScore,
        ));
      }
    }
    return signals;
  }

  static String _probeLabel(ActiveProbe p) {
    return switch (p.method) {
      ProbeMethod.icmp => 'ping',
      ProbeMethod.tcp443 => 'TCP 443',
      ProbeMethod.tcp80 => 'TCP 80',
      ProbeMethod.traceroute => 'traceroute',
      ProbeMethod.mtr => 'MTR',
    };
  }

  static ProbeMethod? _pickWinningMethod(
    List<ActiveProbe> allProbes,
    ActiveEngineWaveResult gp,
    ActiveEngineWaveResult ch,
  ) {
    if (allProbes.any((p) => p.reachedTarget)) {
      final direct = allProbes.where((p) => p.reachedTarget).toList()
        ..sort((a, b) => a.minRttMs.compareTo(b.minRttMs));
      return direct.first.method;
    }
    return ch.winningMethod ?? gp.winningMethod;
  }
}

class _PointEval {
  final ClusterVerdict verdict;
  final ActiveProbe? probe;
  final ProbeEvidence? evidence;

  const _PointEval({
    required this.verdict,
    this.probe,
    this.evidence,
  });
}

class _CandidateFusionScore {
  final int groupIdx;
  final double p1;
  final double p2;
  final double p3;
  final double p4;
  final double independentScore;
  final double totalScore;
  final Set<EvidencePlane> activePlanes;
  final List<AdjudicationSignal> signals;

  const _CandidateFusionScore({
    required this.groupIdx,
    required this.p1,
    required this.p2,
    required this.p3,
    required this.p4,
    required this.independentScore,
    required this.totalScore,
    required this.activePlanes,
    required this.signals,
  });
}
