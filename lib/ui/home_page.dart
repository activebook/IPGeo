import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;

import '../models/geo_models.dart';
import '../services/ip_geo_service.dart';
import 'widgets/cluster_map_card.dart';
import 'widgets/collapsible_section.dart';
import 'widgets/splash_and_skeleton.dart';
import 'widgets/summary_cards.dart';

class IpGeolocationHomePage extends StatefulWidget {
  final LookupFn? lookupFn;
  final Duration splashDuration;
  final TileProvider? tileProvider;

  const IpGeolocationHomePage({
    super.key,
    this.lookupFn,
    this.splashDuration = const Duration(milliseconds: 1100),
    this.tileProvider,
  });

  @override
  State<IpGeolocationHomePage> createState() => _IpGeolocationHomePageState();
}

class _IpGeolocationHomePageState extends State<IpGeolocationHomePage> {
  final TextEditingController _ipController = TextEditingController();

  late bool _showSplash;
  bool _splashCountdownStarted = false;
  bool _splashIconReady = false;
  Timer? _splashTimer;
  bool _showSearch = false;
  bool _loading = false;
  String? _inputError;
  LookupResult? _result;
  String? _selfIpv4;
  String? _selfIpv6;
  String? _activeTargetIp;
  http.Client? _activeClient;
  int _lookupSeq = 0;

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
          .timeout(const Duration(milliseconds: 2500), onTimeout: () {})
          .catchError((_) {})
          .whenComplete(() {
        if (!mounted) return;
        setState(() => _splashIconReady = true);
        _splashTimer = Timer(widget.splashDuration, () {
          if (mounted) {
            setState(() => _showSplash = false);
          }
        });
      });
    }
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _activeClient?.close();
    _activeClient = null;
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

    _activeClient?.close();
    final requestClient = widget.lookupFn == null ? http.Client() : null;
    _activeClient = requestClient;
    _activeTargetIp = ip;

    final reqSeq = ++_lookupSeq;
    setState(() {
      _inputError = null;
      _loading = true;
    });

    try {
      final res = widget.lookupFn != null
          ? await widget.lookupFn!(
              customIp: ip,
              lookupSeq: reqSeq,
              knownIpv4: _selfIpv4,
              knownIpv6: _selfIpv6,
            )
          : await IpGeoService.lookup(
              customIp: ip,
              client: requestClient,
              lookupSeq: reqSeq,
              knownIpv4: _selfIpv4,
              knownIpv6: _selfIpv6,
            );
      if (!mounted || reqSeq != _lookupSeq) return;

      setState(() {
        if (ip.isEmpty) {
          _selfIpv4 = res.selfIpv4;
          _selfIpv6 = res.selfIpv6;
        }
        _result = res;
        _loading = false;
      });
    } finally {
      requestClient?.close();
      if (identical(_activeClient, requestClient)) {
        _activeClient = null;
      }
    }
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

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kLightSystemUiOverlayStyle,
      child: Scaffold(
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: _showSplash
              ? SplashView(
                  key: const ValueKey('splash'),
                  iconReady: _splashIconReady,
                )
              : SafeArea(
                  key: const ValueKey('home'),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      return Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Container(
                            constraints: BoxConstraints(
                              minHeight: constraints.maxHeight,
                            ),
                            color: const Color(0xFFF8FAFC),
                            child: RefreshIndicator(
                              color: const Color(0xFF0D9488),
                              backgroundColor: Colors.white,
                              onRefresh: () =>
                                  _runLookup(customIp: _activeTargetIp),
                              child: SingleChildScrollView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: const Color(0xFFE2E8F0),
                                            ),
                                          ),
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(7),
                                            child: Image.asset(
                                              'assets/images/app_icon.png',
                                              width: 26,
                                              height: 26,
                                              errorBuilder: (_, __, ___) =>
                                                  const Icon(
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
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          onPressed: _loading
                                              ? null
                                              : () => _runLookup(
                                                    customIp: _activeTargetIp,
                                                  ),
                                          icon: const Icon(
                                            Icons.refresh,
                                            color: Color(0xFF334155),
                                          ),
                                          tooltip: 'Refresh',
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () {
                                            setState(
                                              () => _showSearch = !_showSearch,
                                            );
                                          },
                                          icon: Icon(
                                            _showSearch
                                                ? Icons.close
                                                : Icons.search,
                                            color: const Color(0xFF334155),
                                          ),
                                          tooltip: _showSearch
                                              ? 'Close Search'
                                              : 'Lookup IP',
                                        ),
                                      ],
                                    ),
                                    if (_showSearch) ...[
                                      const SizedBox(height: 10),
                                      _buildSearchBar(),
                                    ],
                                    const SizedBox(height: 14),
                                    if (_loading || result == null)
                                      const SkeletonLoadingView(
                                        key: ValueKey('skeleton'),
                                      )
                                    else ...[
                                      _buildMinimalSummary(result),
                                      const SizedBox(height: 14),
                                      _buildLocationCards(result),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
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

  Widget _buildMinimalSummary(LookupResult result) {
    final effectiveSelfIpv4 = result.selfIpv4 ?? _selfIpv4;
    final effectiveSelfIpv6 = result.selfIpv6 ?? _selfIpv6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DetectedIpCard(
          primaryIp: result.detectedIp,
          selfIpv4: result.isCustomLookup ? null : effectiveSelfIpv4,
          selfIpv6: result.isCustomLookup ? null : effectiveSelfIpv6,
          isCustomLookup: result.isCustomLookup,
          onSelectIp: _loading ? null : (ip) => _runLookup(customIp: ip),
          onCopy: (ip) => _copyToClipboard(ip, 'IP'),
          onResetToSelf:
              (_loading || !result.isCustomLookup) ? null : () => _runLookup(),
        ),
        const SizedBox(height: 10),
        StatTile(
          label: 'Geo Consensus',
          value: result.consensusSummary,
          icon: Icons.verified_user_outlined,
          iconColor: const Color(0xFF059669),
          iconBgColor: const Color(0xFFECFDF5),
          iconBorderColor: const Color(0xFFD1FAE5),
          onTap: result.consensusSummary != 'Unavailable'
              ? () => _copyToClipboard(result.consensusSummary, 'location')
              : null,
        ),
        if (result.asnSummary != null) ...[
          const SizedBox(height: 10),
          StatTile(
            label: 'ASN & Owner',
            value: result.asnSummary!,
            icon: Icons.router_outlined,
            iconColor: const Color(0xFFD97706),
            iconBgColor: const Color(0xFFFFFBEB),
            iconBorderColor: const Color(0xFFFEF3C7),
            onTap: () => _copyToClipboard(result.asnSummary!, 'ASN'),
          ),
        ],
      ],
    );
  }

  Widget _buildLocationCards(LookupResult? result) {
    if (result == null) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final locationGroups = result.locationGroups;
    final mapHeight = locationGroups.length == 1 ? 260.0 : 200.0;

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
          for (final group in locationGroups) ...[
            ClusterMapCard(
              lookupSeq: result.lookupSeq,
              detectedIp: result.detectedIp,
              group: group,
              mapHeight: mapHeight,
              tileProvider: widget.tileProvider,
              onOpenFullScreen: () => _openFullScreenMap(group),
            ),
            const SizedBox(height: 12),
          ],
        if (result.failedProviders.isNotEmpty)
          Card(
            child: CollapsibleSection<ProviderEstimate>(
              key: ValueKey('unavailable:${result.lookupSeq}'),
              initiallyExpanded: locationGroups.isEmpty,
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
          ),
      ],
    );
  }
}
