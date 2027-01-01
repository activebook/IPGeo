import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;

import '../models/geo_models.dart';
import '../services/adjudication/multi_plane_adjudicator.dart';
import '../services/ip_geo_service.dart';
import '../services/location_consensus.dart';
import 'responsive.dart';
import 'widgets/cluster_map_card.dart';
import 'widgets/collapsible_section.dart';
import 'widgets/splash_and_skeleton.dart';
import 'widgets/summary_cards.dart';

class IpGeolocationHomePage extends StatefulWidget {
  final LookupFn? lookupFn;
  final LookupStreamFn? lookupStreamFn;
  final LatencyVerifyFn? latencyVerifyFn;
  final Duration splashDuration;
  final TileProvider? tileProvider;

  const IpGeolocationHomePage({
    super.key,
    this.lookupFn,
    this.lookupStreamFn,
    this.latencyVerifyFn,
    this.splashDuration = const Duration(milliseconds: 1100),
    this.tileProvider,
  });

  @override
  State<IpGeolocationHomePage> createState() => _IpGeolocationHomePageState();
}

class _IpGeolocationHomePageState extends State<IpGeolocationHomePage> {
  static const Duration _verifyCacheTtl = Duration(minutes: 30);

  final TextEditingController _ipController = TextEditingController();
  final ScrollController _insightScrollController = ScrollController();
  final ScrollController _mapScrollController = ScrollController();
  final Map<String, LatencyVerification> _verifyCache = {};

  late bool _showSplash;
  bool _splashCountdownStarted = false;
  Timer? _splashTimer;
  bool _showSearch = false;
  bool _loading = false;
  bool _verifyingLatency = false;
  String? _inputError;
  LookupResult? _result;
  String? _selfIpv4;
  String? _selfIpv6;
  String? _activeTargetIp;
  http.Client? _activeClient;
  http.Client? _activeVerifyClient;
  StreamSubscription<LookupResult>? _lookupSub;
  int _lookupSeq = 0;
  int _verifySeq = 0;
  int? _settledVerifiedSeq;

  @override
  void initState() {
    super.initState();
    _showSplash = widget.splashDuration > Duration.zero;
    _runLookup();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_showSplash && !_splashCountdownStarted) {
      _splashCountdownStarted = true;
      precacheImage(const AssetImage('assets/images/app_icon.png'), context)
          .catchError((_) {});
      _splashTimer = Timer(widget.splashDuration, () {
        if (mounted) {
          setState(() => _showSplash = false);
        }
      });
    }
  }

  void _cancelActiveVerification() {
    _verifySeq++;
    _activeVerifyClient?.close();
    _activeVerifyClient = null;
    _verifyingLatency = false;
  }

  void _cancelActiveLookup() {
    _cancelActiveVerification();
    _settledVerifiedSeq = null;
    _lookupSub?.cancel();
    _lookupSub = null;
    _activeClient?.close();
    _activeClient = null;
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _cancelActiveLookup();
    _insightScrollController.dispose();
    _mapScrollController.dispose();
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _runLookup({String? customIp}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final ip = (customIp ?? '').trim();
    if (ip.isNotEmpty) {
      if (!IpGeoService.isValidIp(ip)) {
        setState(() {
          _inputError =
              'Invalid IP format. Enter a valid IPv4 or IPv6 address.';
        });
        return;
      }
      if (IpGeoService.isPrivateOrReservedIp(ip)) {
        setState(() {
          _inputError =
              'Private or reserved IP addresses do not have a public geolocation.';
        });
        return;
      }
    }

    _cancelActiveLookup();
    _activeTargetIp = ip;
    final reqSeq = ++_lookupSeq;

    setState(() {
      _inputError = null;
      _loading = true;
      _result = null;
    });

    if (widget.lookupStreamFn == null && widget.lookupFn != null) {
      final res = await widget.lookupFn!(
        customIp: ip,
        lookupSeq: reqSeq,
        knownIpv4: _selfIpv4,
        knownIpv6: _selfIpv6,
      );
      if (!mounted || reqSeq != _lookupSeq) return;
      final normalized = _ensureDistinctOriginIndices(res);
      setState(() {
        if (ip.isEmpty) {
          _selfIpv4 = normalized.selfIpv4;
          _selfIpv6 = normalized.selfIpv6;
        }
        _result = normalized;
        _loading = false;
      });
      _onLookupSettled(normalized, reqSeq);
      return;
    }

    final requestClient = widget.lookupStreamFn == null ? http.Client() : null;
    _activeClient = requestClient;

    final stream = widget.lookupStreamFn != null
        ? widget.lookupStreamFn!(
            customIp: ip,
            lookupSeq: reqSeq,
            knownIpv4: _selfIpv4,
            knownIpv6: _selfIpv6,
          )
        : IpGeoService.lookupStream(
            customIp: ip,
            client: requestClient,
            lookupSeq: reqSeq,
            knownIpv4: _selfIpv4,
            knownIpv6: _selfIpv6,
          );

    final doneCompleter = Completer<void>();

    void finishClient() {
      requestClient?.close();
      if (identical(_activeClient, requestClient)) {
        _activeClient = null;
      }
      if (!doneCompleter.isCompleted) {
        doneCompleter.complete();
      }
    }

    _lookupSub = stream.listen(
      (res) {
        if (!mounted || reqSeq != _lookupSeq) return;
        final normalized = _ensureDistinctOriginIndices(res);
        final prev = _result;
        final next = (res.isComplete &&
                _settledVerifiedSeq == reqSeq &&
                prev?.verification != null &&
                normalized.verification == null &&
                prev!.verification!.ip == normalized.detectedIp &&
                prev.verification!.verdictsByGroupIndex.length ==
                    normalized.locationGroups.length)
            ? _applyVerificationToResult(normalized, prev.verification!)
            : normalized;

        setState(() {
          if (ip.isEmpty) {
            _selfIpv4 = next.selfIpv4;
            _selfIpv6 = next.selfIpv6;
          }
          _result = next;
          if (next.isComplete) {
            _loading = false;
          }
        });
        if (next.isComplete && _settledVerifiedSeq != reqSeq) {
          _onLookupSettled(next, reqSeq);
        }
      },
      onError: (_) {
        if (mounted && reqSeq == _lookupSeq) {
          setState(() => _loading = false);
        }
        finishClient();
      },
      onDone: () {
        if (mounted && reqSeq == _lookupSeq && _loading) {
          setState(() => _loading = false);
        }
        finishClient();
      },
      cancelOnError: true,
    );

    return doneCompleter.future;
  }

  LookupResult _ensureDistinctOriginIndices(LookupResult res) {
    final groups = res.locationGroups;
    if (groups.isEmpty) return res;
    final seen = <int>{};
    var hasDuplicates = false;
    for (final g in groups) {
      if (!seen.add(g.originIndex)) {
        hasDuplicates = true;
        break;
      }
    }
    if (!hasDuplicates) return res;
    return res.copyWith(
      locationGroups: [
        for (var i = 0; i < groups.length; i++)
          groups[i].copyWith(originIndex: i),
      ],
    );
  }

  void _onLookupSettled(LookupResult res, int reqSeq) {
    if (_settledVerifiedSeq == reqSeq) return;
    _settledVerifiedSeq = reqSeq;

    if (res.verification != null || res.locationGroups.isEmpty) return;
    if (!IpGeoService.isValidIp(res.detectedIp) ||
        IpGeoService.isPrivateOrReservedIp(res.detectedIp)) {
      return;
    }

    final cached = _verifyCache[res.detectedIp];
    if (cached != null &&
        DateTime.now().difference(cached.measuredAt) < _verifyCacheTtl &&
        cached.outcome != LatencyOutcome.failed &&
        cached.outcome != LatencyOutcome.rateLimited &&
        cached.verdictsByGroupIndex.length == res.locationGroups.length) {
      final applied = _applyVerificationToResult(res, cached);
      setState(() {
        _result = applied;
      });
      return;
    }

    final needsAdjudication = LocationConsensus.hasConflict(res.locationGroups) ||
        (res.locationGroups.length >= 2 &&
            LocationConsensus.confidence(
                  res.locationGroups,
                  verified: false,
                ) ==
                ConsensusConfidence.low);
    if (needsAdjudication) {
      unawaited(
        _triggerLatencyVerification(
          res.detectedIp,
          res.locationGroups,
          reqSeq,
        ),
      );
    }
  }

  LookupResult _applyVerificationToResult(
    LookupResult res,
    LatencyVerification verification,
  ) {
    final hasAnyVerdict = verification.verdictsByGroupIndex.isNotEmpty;
    final updatedGroups = <LocationGroup>[
      for (var i = 0; i < res.locationGroups.length; i++)
        () {
          final g = res.locationGroups[i];
          final verdict = verification.verdictsByGroupIndex[i] ??
              (hasAnyVerdict ? ClusterVerdict.plausible : g.verdict);
          final evidence = verification.evidenceByGroupIndex[i] ??
              ((verdict == ClusterVerdict.verified ||
                      verdict == ClusterVerdict.likely)
                  ? verification.bestEvidence
                  : g.evidence);
          return g.copyWith(
            verdict: verdict,
            evidence: evidence,
          );
        }(),
    ];
    final ranked = hasAnyVerdict
        ? LocationConsensus.rank(updatedGroups)
        : updatedGroups;
    final validCount = res.estimates.where((e) => e.isSuccess).length;
    return res.copyWith(
      locationGroups: ranked,
      consensusSummary: LocationConsensus.summarize(ranked, validCount),
      verification: verification,
    );
  }

  Future<void> _triggerLatencyVerification(
    String ip,
    List<LocationGroup> groups,
    int reqSeq, {
    bool forceRefresh = false,
  }) async {
    if (!mounted || reqSeq != _lookupSeq) return;
    if (!IpGeoService.isValidIp(ip) || IpGeoService.isPrivateOrReservedIp(ip)) {
      return;
    }

    if (!forceRefresh) {
      final cached = _verifyCache[ip];
      if (cached != null &&
          DateTime.now().difference(cached.measuredAt) < _verifyCacheTtl &&
          cached.outcome != LatencyOutcome.failed &&
          cached.outcome != LatencyOutcome.rateLimited &&
          cached.verdictsByGroupIndex.length == groups.length) {
        final current = _result;
        if (current != null && current.lookupSeq == reqSeq) {
          setState(() {
            _result = _applyVerificationToResult(current, cached);
          });
        }
        return;
      }
    }

    _cancelActiveVerification();
    final myVerifySeq = ++_verifySeq;
    setState(() {
      _verifyingLatency = true;
    });

    final verifyClient =
        widget.latencyVerifyFn == null ? http.Client() : null;
    _activeVerifyClient = verifyClient;

    LatencyVerification verification;
    try {
      if (widget.latencyVerifyFn != null) {
        verification = await widget.latencyVerifyFn!(ip, groups);
      } else {
        verification = await const MultiPlaneAdjudicator().adjudicate(
          ip,
          groups,
          client: verifyClient,
        );
      }
    } catch (_) {
      verification = LatencyVerification(
        ip: ip,
        outcome: LatencyOutcome.failed,
        verdictsByGroupIndex: const {},
        ruledOutCount: 0,
        measuredAt: DateTime.now(),
      );
    } finally {
      verifyClient?.close();
      if (identical(_activeVerifyClient, verifyClient)) {
        _activeVerifyClient = null;
      }
    }

    if (!mounted || myVerifySeq != _verifySeq || reqSeq != _lookupSeq) return;

    if (verification.outcome != LatencyOutcome.failed) {
      _verifyCache[ip] = verification;
    }

    final current = _result;
    setState(() {
      _verifyingLatency = false;
      if (current != null &&
          current.lookupSeq == reqSeq &&
          current.detectedIp == ip) {
        // Apply against the same list passed to verify when available so
        // verdictsByGroupIndex matches exact indices.
        final baseRes = identical(current.locationGroups, groups)
            ? current
            : current.copyWith(locationGroups: groups);
        _result = _applyVerificationToResult(baseRes, verification);
      }
    });
  }

  Future<void> _copyToClipboard(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text('Copied $label: $text'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openFullScreenMap(LocationGroup group) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => FullScreenMapPage(
          group: group,
          mapOptions: buildClusterMapOptions(group, interactive: true),
          tileProvider: widget.tileProvider,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final showSkeleton = _loading &&
        (result == null ||
            (result.locationGroups.isEmpty && !result.isComplete));
    final isStreaming = result != null && !result.isComplete && !showSkeleton;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kLightSystemUiOverlayStyle,
      child: Scaffold(
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: _showSplash
              ? const SplashView(
                  key: ValueKey('splash'),
                )
              : SafeArea(
                  key: const ValueKey('home'),
                  top: false,
                  bottom: false,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final tier = layoutTierFor(
                        Size(constraints.maxWidth, constraints.maxHeight),
                      );
                      final metrics = TierMetrics.of(tier);
                      if (tier == LayoutTier.expanded) {
                        return _buildExpandedBody(
                          maxHeight: constraints.maxHeight,
                          metrics: metrics,
                          showSkeleton: showSkeleton,
                          isStreaming: isStreaming,
                          result: result,
                        );
                      }
                      return _buildSingleColumnBody(
                        tier: tier,
                        maxHeight: constraints.maxHeight,
                        metrics: metrics,
                        showSkeleton: showSkeleton,
                        isStreaming: isStreaming,
                        result: result,
                      );
                    },
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildHeader({
    required bool isStreaming,
    required bool showSkeleton,
    required LookupResult? result,
  }) {
    return Row(
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: const Color(0xFFE2E8F0),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: Image.asset(
              'assets/images/app_icon.png',
              width: 26,
              height: 26,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.radar,
                color: Color(0xFF0D9488),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Text(
            'IP Geolocation',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: isStreaming && result != null
              ? _StreamingProgressPill(
                  key: const ValueKey('streaming-pill'),
                  completed: result.completedProviders,
                  total: result.totalProviders,
                )
              : const SizedBox.shrink(
                  key: ValueKey('streaming-done'),
                ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: showSkeleton
              ? null
              : () => _runLookup(customIp: _activeTargetIp),
          icon: const Icon(
            Icons.refresh,
            color: Color(0xFF334155),
          ),
          tooltip: 'Refresh',
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () {
            setState(() => _showSearch = !_showSearch);
          },
          icon: Icon(
            _showSearch ? Icons.close : Icons.search,
            color: const Color(0xFF334155),
          ),
          tooltip: _showSearch ? 'Close Search' : 'Lookup IP',
        ),
      ],
    );
  }

  Widget _buildSingleColumnBody({
    required LayoutTier tier,
    required double maxHeight,
    required TierMetrics metrics,
    required bool showSkeleton,
    required bool isStreaming,
    required LookupResult? result,
  }) {
    final skeletonLayout = tier == LayoutTier.medium
        ? SkeletonLayout.mediumStacked
        : SkeletonLayout.stacked;
    final insets = MediaQuery.paddingOf(context);
    final scrollable = RefreshIndicator(
      edgeOffset: insets.top,
      color: const Color(0xFF0D9488),
      backgroundColor: Colors.white,
      onRefresh: () => _runLookup(customIp: _activeTargetIp),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          metrics.outerPadding,
          metrics.outerPadding + insets.top,
          metrics.outerPadding,
          metrics.outerPadding + insets.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(
              isStreaming: isStreaming,
              showSkeleton: showSkeleton,
              result: result,
            ),
            if (_showSearch) ...[
              const SizedBox(height: 10),
              _buildSearchBar(),
            ],
            const SizedBox(height: 14),
            if (showSkeleton)
              SkeletonLoadingView(
                key: const ValueKey('skeleton'),
                layout: skeletonLayout,
              )
            else ...[
              _buildMinimalSummary(result!, tier),
              const SizedBox(height: 14),
              _buildLocationCards(result, tier),
            ],
          ],
        ),
      ),
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: metrics.maxWidth),
        child: Container(
          constraints: BoxConstraints(
            minHeight: maxHeight,
          ),
          color: const Color(0xFFF8FAFC),
          child: (insets.top > 0 || insets.bottom > 0)
              ? Stack(
                  children: [
                    scrollable,
                    if (insets.top > 0)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: insets.top + 10,
                        child: const IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0xE6F8FAFC),
                                  Color(0x80F8FAFC),
                                  Color(0x00F8FAFC),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (insets.bottom > 0)
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        height: insets.bottom,
                        child: const IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [
                                  Color(0xCCF8FAFC),
                                  Color(0x00F8FAFC),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                )
              : scrollable,
        ),
      ),
    );
  }

  Widget _buildExpandedBody({
    required double maxHeight,
    required TierMetrics metrics,
    required bool showSkeleton,
    required bool isStreaming,
    required LookupResult? result,
  }) {
    final insets = MediaQuery.paddingOf(context);
    final unavailableCard =
        (!showSkeleton && result != null) ? _buildUnavailableCard(result) : null;

    final panes = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: TierMetrics.sidePaneWidth,
          child: SingleChildScrollView(
            key: const PageStorageKey<String>('pane:insight'),
            controller: _insightScrollController,
            padding: EdgeInsets.only(bottom: metrics.outerPadding + insets.bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_showSearch) ...[
                  _buildSearchBar(),
                  const SizedBox(height: 12),
                ],
                if (showSkeleton)
                  const SkeletonLoadingView(
                    key: ValueKey('skeleton-summary'),
                    layout: SkeletonLayout.summaryOnly,
                  )
                else ...[
                  _buildMinimalSummary(result!, LayoutTier.expanded),
                  if (unavailableCard != null) ...[
                    const SizedBox(height: 12),
                    unavailableCard,
                  ],
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: TierMetrics.paneGap),
        Expanded(
          child: RefreshIndicator(
            color: const Color(0xFF0D9488),
            backgroundColor: Colors.white,
            onRefresh: () => _runLookup(customIp: _activeTargetIp),
            child: SingleChildScrollView(
              key: const PageStorageKey<String>('pane:map'),
              controller: _mapScrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(
                bottom: metrics.outerPadding + insets.bottom,
              ),
              child: showSkeleton
                  ? const SkeletonLoadingView(
                      key: ValueKey('skeleton-locations'),
                      layout: SkeletonLayout.locationsOnly,
                    )
                  : _buildLocationCards(
                      result!,
                      LayoutTier.expanded,
                      includeUnavailable: false,
                    ),
            ),
          ),
        ),
      ],
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: metrics.maxWidth),
        child: Container(
          height: maxHeight,
          color: const Color(0xFFF8FAFC),
          padding: EdgeInsets.fromLTRB(
            metrics.outerPadding,
            metrics.outerPadding + insets.top,
            metrics.outerPadding,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(
                isStreaming: isStreaming,
                showSkeleton: showSkeleton,
                result: result,
              ),
              const SizedBox(height: 14),
              Expanded(
                child: insets.bottom > 0
                    ? Stack(
                        children: [
                          panes,
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            height: insets.bottom,
                            child: const IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      Color(0xCCF8FAFC),
                                      Color(0x00F8FAFC),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : panes,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _ipController,
              builder: (context, value, _) {
                return TextField(
                  controller: _ipController,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Enter IPv4 or IPv6 (blank = Local)',
                    hintStyle: const TextStyle(color: Color(0xFF94A3B8)),
                    errorText: _inputError,
                    errorMaxLines: 2,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    prefixIcon: const Icon(
                      Icons.public,
                      color: Color(0xFF64748B),
                    ),
                    suffixIcon: value.text.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _ipController.clear();
                              setState(() => _inputError = null);
                            },
                            icon: const Icon(
                              Icons.clear,
                              color: Color(0xFF64748B),
                            ),
                            tooltip: 'Clear',
                          ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    isDense: true,
                  ),
                  onSubmitted: (v) => _runLookup(customIp: v),
                );
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF065F46),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      _ipController.clear();
                      setState(() => _showSearch = false);
                      _runLookup();
                    },
                    icon: const Icon(Icons.my_location, size: 18),
                    label: const Text('Local'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF1E293B),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _runLookup(customIp: _ipController.text),
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Lookup'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMinimalSummary(LookupResult result, LayoutTier tier) {
    final effectiveSelfIpv4 = result.selfIpv4 ?? _selfIpv4;
    final effectiveSelfIpv6 = result.selfIpv6 ?? _selfIpv6;
    final hasGroups = result.locationGroups.isNotEmpty;
    final isVerified = result.verification?.outcome == LatencyOutcome.verified ||
        result.locationGroups.any((g) => g.verdict == ClusterVerdict.verified);
    final isLikely = result.verification?.outcome == LatencyOutcome.likely ||
        result.locationGroups.any((g) => g.verdict == ClusterVerdict.likely);
    final baseConfidence = hasGroups
        ? LocationConsensus.confidence(
            result.locationGroups,
            verified: isVerified,
            likely: isLikely,
          )
        : null;
    final confidence = result.verification?.confidenceOverride ?? baseConfidence;
    final canShowLatencyRow = result.isComplete &&
        hasGroups &&
        IpGeoService.isValidIp(result.detectedIp) &&
        !IpGeoService.isPrivateOrReservedIp(result.detectedIp) &&
        (_verifyingLatency || result.verification != null);

    final ipCard = DetectedIpCard(
      primaryIp: result.detectedIp,
      selfIpv4: result.isCustomLookup ? null : effectiveSelfIpv4,
      selfIpv6: result.isCustomLookup ? null : effectiveSelfIpv6,
      isCustomLookup: result.isCustomLookup,
      onSelectIp: (ip) => _runLookup(customIp: ip),
      onCopy: (ip) => _copyToClipboard(ip, 'IP'),
      onResetToSelf: result.isCustomLookup ? () => _runLookup() : null,
    );

    final geoTile = StatTile(
      label: 'Geo Consensus',
      value: result.consensusSummary,
      icon: Icons.verified_user_outlined,
      iconColor: const Color(0xFF059669),
      iconBgColor: const Color(0xFFECFDF5),
      iconBorderColor: const Color(0xFFD1FAE5),
      confidence: confidence,
      footer: canShowLatencyRow
          ? LatencyStatusRow(
              isVerifying: _verifyingLatency,
              verification: result.verification,
              onVerify: () => _triggerLatencyVerification(
                result.detectedIp,
                result.locationGroups,
                result.lookupSeq,
                forceRefresh: true,
              ),
            )
          : null,
      onTap: result.consensusSummary != 'Unavailable'
          ? () => _copyToClipboard(result.consensusSummary, 'location')
          : null,
    );

    final asnTile = result.asnSummary != null
        ? StatTile(
            label: 'ASN & Owner',
            value: result.asnSummary!,
            icon: Icons.router_outlined,
            iconColor: const Color(0xFFD97706),
            iconBgColor: const Color(0xFFFFFBEB),
            iconBorderColor: const Color(0xFFFEF3C7),
            onTap: () => _copyToClipboard(result.asnSummary!, 'ASN'),
          )
        : null;

    if (tier == LayoutTier.medium && asnTile != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ipCard,
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: geoTile),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: asnTile),
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ipCard,
        const SizedBox(height: 10),
        geoTile,
        if (asnTile != null) ...[
          const SizedBox(height: 10),
          asnTile,
        ],
      ],
    );
  }

  Widget? _buildUnavailableCard(LookupResult result) {
    if (result.failedProviders.isEmpty) return null;
    return Card(
      child: CollapsibleSection<ProviderEstimate>(
        key: ValueKey('unavailable:${result.lookupSeq}'),
        initiallyExpanded: result.isComplete && result.locationGroups.isEmpty,
        leadingIcon: Icons.error_outline,
        leadingColor: const Color(0xFFDC2626),
        title: 'Unavailable (${result.failedProviders.length})',
        items: result.failedProviders,
        itemBuilder: (_, est) => ProviderRow(
          icon: Icons.cancel_outlined,
          iconColor: const Color(0xFFEF4444),
          title: est.providerName,
          subtitle: est.error ?? 'Unavailable',
          subtitleColor: const Color(0xFFDC2626),
          latencyMs: est.latencyMs,
        ),
      ),
    );
  }

  Widget _buildLocationCards(
    LookupResult result,
    LayoutTier tier, {
    bool includeUnavailable = true,
  }) {
    final locationGroups = result.locationGroups;
    final mapHeight = TierMetrics.of(tier).mapHeightFor(locationGroups.length);
    final unavailableCard =
        includeUnavailable ? _buildUnavailableCard(result) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (locationGroups.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No geolocation coordinates available.',
                  style: TextStyle(color: Color(0xFF64748B)),
                ),
              ),
            ),
          )
        else
          for (var i = 0; i < locationGroups.length; i++) ...[
            ClusterMapCard(
              key: ValueKey(
                'cluster:${result.lookupSeq}:${locationGroups[i].originIndex}',
              ),
              lookupSeq: result.lookupSeq,
              clusterIndex: locationGroups[i].originIndex,
              detectedIp: result.detectedIp,
              group: locationGroups[i],
              mapHeight: mapHeight,
              tileProvider: widget.tileProvider,
              onOpenFullScreen: () => _openFullScreenMap(locationGroups[i]),
            ),
            if (includeUnavailable || i < locationGroups.length - 1)
              const SizedBox(height: 12),
          ],
        if (unavailableCard != null) unavailableCard,
      ],
    );
  }
}

class _StreamingProgressPill extends StatefulWidget {
  final int completed;
  final int total;

  const _StreamingProgressPill({
    super.key,
    required this.completed,
    required this.total,
  });

  @override
  State<_StreamingProgressPill> createState() => _StreamingProgressPillState();
}

class _StreamingProgressPillState extends State<_StreamingProgressPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDFA),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFFCCFBF1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: Tween<double>(begin: 0.35, end: 1.0).animate(
              _pulseController,
            ),
            child: Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: Color(0xFF0D9488),
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            '${widget.completed}/${widget.total}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Color(0xFF0F766E),
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
