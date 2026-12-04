import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../models/geo_models.dart';
import 'location_consensus.dart';
import 'provider_profiles.dart';

class IpGeoService {
  static const _timeout = Duration(seconds: 5);
  static const _ipv4DetectTimeout = Duration(seconds: 3);
  static const _ipv6DetectTimeout = Duration(milliseconds: 1200);
  static const _defaultCoalesceWindow = Duration(milliseconds: 250);

  static Map<String, String> get _requestHeaders => {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  static bool isValidIp(String raw) {
    final ip = raw.trim();
    if (ip.isEmpty) return false;
    try {
      Uri.parseIPv4Address(ip);
      return true;
    } catch (_) {}
    try {
      Uri.parseIPv6Address(ip);
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool isPrivateOrReservedIp(String raw) {
    final ip = raw.trim();
    if (ip.isEmpty) return false;
    try {
      final v4 = Uri.parseIPv4Address(ip);
      return _isPrivateOrReservedV4(v4);
    } catch (_) {}
    try {
      final v6 = Uri.parseIPv6Address(ip);
      return _isPrivateOrReservedV6(v6);
    } catch (_) {
      return false;
    }
  }

  static bool _isPrivateOrReservedV4(List<int> b) {
    if (b.length != 4) return false;
    final b0 = b[0];
    final b1 = b[1];
    if (b0 == 0) return true; // 0.0.0.0/8 (this network)
    if (b0 == 10) return true; // 10.0.0.0/8 (RFC 1918)
    if (b0 == 100 && (b1 & 0xC0) == 64) return true; // 100.64.0.0/10 (CGNAT)
    if (b0 == 127) return true; // 127.0.0.0/8 (loopback)
    if (b0 == 169 && b1 == 254) return true; // 169.254.0.0/16 (link-local)
    if (b0 == 172 && b1 >= 16 && b1 <= 31) return true; // 172.16.0.0/12 (RFC 1918)
    if (b0 == 192 && b1 == 168) return true; // 192.168.0.0/16 (RFC 1918)
    if (b0 >= 224) return true; // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved
    return false;
  }

  static bool _isPrivateOrReservedV6(List<int> b) {
    if (b.length != 16) return false;
    final isAllZero = b.every((byte) => byte == 0);
    if (isAllZero) return true; // :: unspecified

    final isLoopback = b.sublist(0, 15).every((byte) => byte == 0) && b[15] == 1;
    if (isLoopback) return true; // ::1 loopback

    // IPv4-mapped IPv6 ::ffff:0:0/96
    final isV4Mapped = b.sublist(0, 10).every((byte) => byte == 0) &&
        b[10] == 0xff &&
        b[11] == 0xff;
    if (isV4Mapped) {
      return _isPrivateOrReservedV4(b.sublist(12, 16));
    }

    if ((b[0] & 0xFE) == 0xFC) return true; // fc00::/7 ULA
    if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) return true; // fe80::/10 link-local
    if (b[0] == 0xFF) return true; // ff00::/8 multicast
    return false;
  }

  static double? parseCoord(dynamic value) {
    if (value == null) return null;
    if (value is num) {
      final d = value.toDouble();
      return d.isFinite ? d : null;
    }
    final s = value.toString().trim();
    if (s.isEmpty) return null;
    final d = double.tryParse(s);
    return (d != null && d.isFinite) ? d : null;
  }

  static String? cleanString(dynamic value) {
    if (value == null) return null;
    final s = value.toString().trim();
    if (s.isEmpty) return null;
    final lower = s.toLowerCase();
    if (lower == '-' ||
        lower == '--' ||
        lower == 'nil' ||
        lower == 'null' ||
        lower == 'n/a' ||
        lower == 'unknown') {
      return null;
    }
    return s;
  }

  static String? normalizeAsn(dynamic value) {
    final cleaned = cleanString(value);
    if (cleaned == null) return null;
    final match = RegExp(r'^(?:as)?(\d+)$', caseSensitive: false)
        .firstMatch(cleaned);
    if (match != null) {
      final numPart = match.group(1)!;
      if (numPart == '0') return null;
      return 'AS$numPart';
    }
    return null;
  }

  static ({String? asn, String? owner}) splitAsnAndOwner(dynamic value) {
    final cleaned = cleanString(value);
    if (cleaned == null) return (asn: null, owner: null);
    final match = RegExp(r'^(as\d+)\s+(.+)$', caseSensitive: false)
        .firstMatch(cleaned);
    if (match != null) {
      return (
        asn: normalizeAsn(match.group(1)),
        owner: cleanString(match.group(2)),
      );
    }
    final onlyAsn = normalizeAsn(cleaned);
    if (onlyAsn != null) {
      return (asn: onlyAsn, owner: null);
    }
    return (asn: null, owner: cleaned);
  }

  static String? summarizeAsn(List<ProviderEstimate> estimates) {
    final asnWeights = <String, double>{};
    final ownerWeightsByAsn =
        <String, Map<String, ({double weight, String raw})>>{};
    final fallbackOwnerWeights = <String, ({double weight, String raw})>{};

    for (final est in estimates) {
      final w = ProviderProfiles.weightOf(est.providerName);
      final asn = est.asn;
      final owner = est.isp;
      if (asn != null && asn.isNotEmpty) {
        asnWeights[asn] = (asnWeights[asn] ?? 0.0) + w;
        if (owner != null && owner.isNotEmpty) {
          final key = owner.toLowerCase();
          final map = ownerWeightsByAsn.putIfAbsent(asn, () => {});
          final prev = map[key];
          map[key] = prev == null
              ? (weight: w, raw: owner)
              : (
                  weight: prev.weight + w,
                  raw: owner.length > prev.raw.length ? owner : prev.raw,
                );
        }
      } else if (owner != null && owner.isNotEmpty) {
        final key = owner.toLowerCase();
        final prev = fallbackOwnerWeights[key];
        fallbackOwnerWeights[key] = prev == null
            ? (weight: w, raw: owner)
            : (
                weight: prev.weight + w,
                raw: owner.length > prev.raw.length ? owner : prev.raw,
              );
      }
    }

    if (asnWeights.isNotEmpty) {
      final topAsn = (asnWeights.entries.toList()
            ..sort((a, b) {
              final diff = b.value - a.value;
              if (diff.abs() > 1e-9) return diff > 0 ? 1 : -1;
              return a.key.compareTo(b.key);
            }))
          .first
          .key;
      final owners = ownerWeightsByAsn[topAsn];
      if (owners != null && owners.isNotEmpty) {
        final topOwner = (owners.values.toList()
              ..sort((a, b) {
                final diff = b.weight - a.weight;
                if (diff.abs() > 1e-9) return diff > 0 ? 1 : -1;
                final lenCmp = b.raw.length.compareTo(a.raw.length);
                return lenCmp != 0 ? lenCmp : a.raw.compareTo(b.raw);
              }))
            .first
            .raw;
        return '$topAsn · $topOwner';
      }
      return topAsn;
    }

    if (fallbackOwnerWeights.isNotEmpty) {
      return (fallbackOwnerWeights.values.toList()
            ..sort((a, b) {
              final diff = b.weight - a.weight;
              if (diff.abs() > 1e-9) return diff > 0 ? 1 : -1;
              final lenCmp = b.raw.length.compareTo(a.raw.length);
              return lenCmp != 0 ? lenCmp : a.raw.compareTo(b.raw);
            }))
          .first
          .raw;
    }

    return null;
  }

  static String formatError(Object error) {
    if (error is TimeoutException) {
      return 'Request timed out';
    }
    var msg = error.toString().trim();
    msg = msg.replaceFirst(
      RegExp(r'^(ClientException|SocketException|HandshakeException):\s*'),
      '',
    );
    msg = msg.replaceAll(RegExp(r',?\s*\buri=.*$'), '');
    msg = msg.replaceAll(RegExp(r'https?://\S+'), '');
    msg = msg.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    msg = msg.replaceFirst(RegExp(r'[,;:]\s*$'), '').trim();
    return msg.isEmpty ? 'Failed to fetch' : msg;
  }

  static bool isValidCoordinatePair(double? lat, double? lng) =>
      isValidGeoCoordinatePair(lat, lng);

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  static Map<String, dynamic>? _decodeJsonMap(String body) {
    try {
      return _asMap(jsonDecode(body));
    } on FormatException {
      return null;
    }
  }

  static ProviderEstimate _errorEstimate({
    required String providerName,
    required Color color,
    required int latencyMs,
    required Object error,
  }) {
    return ProviderEstimate(
      providerName: providerName,
      color: color,
      latencyMs: latencyMs,
      error: formatError(error),
    );
  }

  static ProviderEstimate _validatedEstimate({
    required String providerName,
    required Color color,
    required int latencyMs,
    String? ip,
    String? city,
    String? region,
    String? country,
    String? asn,
    String? isp,
    String? timezone,
    double? latitude,
    double? longitude,
    String? error,
  }) {
    final normalizedError = error != null
        ? formatError(error)
        : (!isValidCoordinatePair(latitude, longitude)
            ? 'No valid coordinates returned'
            : null);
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
      error: normalizedError,
    );
  }

  static Future<String?> _detectIp(
    http.Client client,
    String url, {
    required Duration timeout,
  }) async {
    try {
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(timeout);
      if (res.statusCode != 200) return null;
      final data = _decodeJsonMap(res.body);
      return cleanString(data?['ip']);
    } catch (_) {
      return null;
    }
  }

  static Stream<LookupResult> lookupStream({
    String? customIp,
    http.Client? client,
    int lookupSeq = 0,
    String? knownIpv4,
    String? knownIpv6,
    Duration coalesceWindow = _defaultCoalesceWindow,
  }) {
    final target = (customIp ?? '').trim();
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();

    late final StreamController<LookupResult> controller;
    var canceled = false;
    Timer? coalesceTimer;

    void closeResources() {
      coalesceTimer?.cancel();
      coalesceTimer = null;
      if (ownsClient) {
        httpClient.close();
      }
      if (!controller.isClosed) {
        controller.close();
      }
    }

    Future<void> run() async {
      // Fresh local lookups must not inherit stale known IPs across network changes.
      String? selfIpv4 = target.isNotEmpty ? knownIpv4 : null;
      String? selfIpv6 = target.isNotEmpty ? knownIpv6 : null;
      Future<String?>? ipv6BackgroundFuture;
      var ipv6Done = true;

      if (target.isEmpty) {
        final ipv4Future = _detectIp(
          httpClient,
          'https://api.ipify.org?format=json',
          timeout: _ipv4DetectTimeout,
        );
        final ipv6Future = _detectIp(
          httpClient,
          'https://api6.ipify.org?format=json',
          timeout: _ipv6DetectTimeout,
        );
        selfIpv4 = await ipv4Future;
        if (canceled || controller.isClosed) return;
        if (selfIpv4 == null || selfIpv4.isEmpty) {
          selfIpv6 = await ipv6Future;
          if (canceled || controller.isClosed) return;
        } else {
          ipv6Done = false;
          ipv6BackgroundFuture = ipv6Future;
        }
      }

      // Query all providers with the resolved active IP so IPv4/IPv6 results do not mix.
      final queryIp =
          target.isNotEmpty ? target : (selfIpv4 ?? selfIpv6 ?? '');

      final fetcherByName =
          <String, Future<ProviderEstimate> Function(http.Client, String)>{
        'ipwho.is': _fetchIpWhoIs,
        'GeoJS': _fetchGeoJs,
        'ipapi.co': _fetchIpApiCo,
        'FreeIPAPI': _fetchFreeIpApi,
        'IP.SB': _fetchIpSb,
        'IPinfo.io': _fetchIpInfo,
        'IP2Location.io': _fetchIp2Location,
        'IPLocate.io': _fetchIpLocate,
        'IPQuery.io': _fetchIpQuery,
        'ip.guide': _fetchIpGuide,
        'ip-api.com': _fetchIpApiCom,
      };

      final fetchers = <Future<ProviderEstimate> Function(http.Client, String)>[
        for (final profile in ProviderProfiles.active)
          if (fetcherByName.containsKey(profile.name))
            fetcherByName[profile.name]!,
      ];

      final totalProviders = fetchers.length;
      final slots = List<ProviderEstimate?>.filled(totalProviders, null);
      var settledCount = 0;
      var emittedFirstValid = false;

      LookupResult buildSnapshot({required bool isComplete}) {
        final estimates = <ProviderEstimate>[
          for (final est in slots)
            if (est != null) est,
        ];
        final valid = estimates.where((e) => e.isSuccess).toList();
        final failed = estimates.where((e) => !e.isSuccess).toList();
        final locationGroups = LocationConsensus.group(valid);
        final firstValid = valid.isNotEmpty ? valid.first : null;

        var effectiveV4 = selfIpv4;
        var effectiveV6 = selfIpv6;
        if (target.isEmpty) {
          final inferredIp = firstValid?.ip;
          if (inferredIp != null && inferredIp.isNotEmpty) {
            if (inferredIp.contains(':')) {
              effectiveV6 ??= inferredIp;
            } else {
              effectiveV4 ??= inferredIp;
            }
          }
        }

        final detectedIp = target.isNotEmpty
            ? target
            : (effectiveV4 ?? firstValid?.ip ?? effectiveV6 ?? 'Unavailable');

        final dedupedIpv6 = (effectiveV6 != null &&
                effectiveV6.isNotEmpty &&
                effectiveV6 != detectedIp)
            ? effectiveV6
            : null;

        final isExternalCustom =
            target.isNotEmpty && target != effectiveV4 && target != effectiveV6;

        return LookupResult(
          queriedTarget: target.isEmpty ? 'My Public IP' : target,
          estimates: estimates,
          locationGroups: locationGroups,
          failedProviders: failed,
          consensusSummary:
              LocationConsensus.summarize(locationGroups, valid.length),
          asnSummary: summarizeAsn(valid.isNotEmpty ? valid : estimates),
          detectedIp: detectedIp,
          detectedIpv6: isExternalCustom ? null : dedupedIpv6,
          selfIpv4: effectiveV4,
          selfIpv6: effectiveV6,
          isCustomLookup: isExternalCustom,
          lookupSeq: lookupSeq,
          completedProviders: settledCount,
          totalProviders: totalProviders,
          isComplete: isComplete,
        );
      }

      void emitNow({required bool isComplete}) {
        if (canceled || controller.isClosed) return;
        controller.add(buildSnapshot(isComplete: isComplete));
      }

      void scheduleCoalesced() {
        if (canceled || controller.isClosed) return;
        final allProvidersDone = settledCount == totalProviders;
        if (allProvidersDone) {
          coalesceTimer?.cancel();
          coalesceTimer = null;
          emitNow(isComplete: true);
          if (ipv6Done) {
            closeResources();
          }
          return;
        }

        final hasAnyValid = slots.any((e) => e != null && e.isSuccess);
        if (!emittedFirstValid && hasAnyValid) {
          coalesceTimer?.cancel();
          coalesceTimer = null;
          emittedFirstValid = true;
          emitNow(isComplete: false);
          return;
        }

        if (coalesceWindow <= Duration.zero) {
          emitNow(isComplete: false);
          return;
        }

        coalesceTimer ??= Timer(coalesceWindow, () {
          coalesceTimer = null;
          if (canceled || controller.isClosed) return;
          final doneNow = settledCount == totalProviders;
          emitNow(isComplete: doneNow);
          if (doneNow && ipv6Done) {
            closeResources();
          }
        });
      }

      if (ipv6BackgroundFuture != null) {
        ipv6BackgroundFuture.then((v6) {
          ipv6Done = true;
          if (canceled || controller.isClosed) return;
          if (v6 != null && v6.isNotEmpty) {
            selfIpv6 = v6;
            if (settledCount == totalProviders) {
              emitNow(isComplete: true);
              closeResources();
              return;
            }
            if (emittedFirstValid) {
              scheduleCoalesced();
            }
          } else if (settledCount == totalProviders) {
            closeResources();
          }
        });
      }

      for (var i = 0; i < totalProviders; i++) {
        final index = i;
        fetchers[index](httpClient, queryIp).then((estimate) {
          if (canceled || controller.isClosed) return;
          slots[index] = estimate;
          settledCount++;
          scheduleCoalesced();
        });
      }
    }

    controller = StreamController<LookupResult>(
      onListen: () {
        unawaited(run());
      },
      onCancel: () {
        canceled = true;
        coalesceTimer?.cancel();
        coalesceTimer = null;
        if (ownsClient) {
          httpClient.close();
        }
      },
    );

    return controller.stream;
  }

  static Future<LookupResult> lookup({
    String? customIp,
    http.Client? client,
    int lookupSeq = 0,
    String? knownIpv4,
    String? knownIpv6,
  }) =>
      lookupStream(
        customIp: customIp,
        client: client,
        lookupSeq: lookupSeq,
        knownIpv4: knownIpv4,
        knownIpv6: knownIpv6,
        coalesceWindow: Duration.zero,
      ).last;

  static Future<ProviderEstimate> _fetchIpWhoIs(
    http.Client client,
    String ip,
  ) async {
    const name = 'ipwho.is';
    const color = Color(0xFF38BDF8);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://ipwho.is/'
          : 'https://ipwho.is/${Uri.encodeComponent(ip)}';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['success'] == false) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: (data['message'] ?? 'Lookup failed').toString(),
        );
      }
      final conn = _asMap(data['connection']);
      final tz = _asMap(data['timezone']);
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city']),
        region: cleanString(data['region']),
        country: cleanString(data['country']),
        asn: normalizeAsn(conn?['asn']),
        isp: cleanString(conn?['org']) ?? cleanString(conn?['isp']),
        timezone: cleanString(tz?['id']),
        latitude: parseCoord(data['latitude']),
        longitude: parseCoord(data['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchGeoJs(
    http.Client client,
    String ip,
  ) async {
    const name = 'GeoJS';
    const color = Color(0xFFA78BFA);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://get.geojs.io/v1/ip/geo.json'
          : 'https://get.geojs.io/v1/ip/geo/${Uri.encodeComponent(ip)}.json';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      final parsedOrg = splitAsnAndOwner(data['organization']);
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city']),
        region: cleanString(data['region']),
        country: cleanString(data['country']),
        asn: normalizeAsn(data['asn']) ?? parsedOrg.asn,
        isp: cleanString(data['organization_name']) ?? parsedOrg.owner,
        timezone: cleanString(data['timezone']),
        latitude: parseCoord(data['latitude']),
        longitude: parseCoord(data['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIpApiCo(
    http.Client client,
    String ip,
  ) async {
    const name = 'ipapi.co';
    const color = Color(0xFF34D399);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://ipapi.co/json/'
          : 'https://ipapi.co/${Uri.encodeComponent(ip)}/json/';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] == true) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: (data['reason'] ?? 'Rate limited').toString(),
        );
      }
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city']),
        region: cleanString(data['region']),
        country: cleanString(data['country_name']),
        asn: normalizeAsn(data['asn']),
        isp: cleanString(data['org']),
        timezone: cleanString(data['timezone']),
        latitude: parseCoord(data['latitude']),
        longitude: parseCoord(data['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchFreeIpApi(
    http.Client client,
    String ip,
  ) async {
    const name = 'FreeIPAPI';
    const color = Color(0xFFFBBF24);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://freeipapi.com/api/json'
          : 'https://freeipapi.com/api/json/${Uri.encodeComponent(ip)}';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ipAddress']),
        city: cleanString(data['cityName']),
        region: cleanString(data['regionName']),
        country: cleanString(data['countryName']),
        asn: normalizeAsn(data['asn']),
        isp: cleanString(data['asnOrganization']),
        timezone: cleanString(data['timeZone']),
        latitude: parseCoord(data['latitude']),
        longitude: parseCoord(data['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIpSb(
    http.Client client,
    String ip,
  ) async {
    const name = 'IP.SB';
    const color = Color(0xFFF472B6);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://api.ip.sb/geoip'
          : 'https://api.ip.sb/geoip/${Uri.encodeComponent(ip)}';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['code'] != null && data['message'] != null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: data['message'].toString(),
        );
      }
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city']),
        region: cleanString(data['region']),
        country: cleanString(data['country']),
        asn: normalizeAsn(data['asn']),
        isp: cleanString(data['asn_organization']) ??
            cleanString(data['isp']) ??
            cleanString(data['organization']),
        timezone: cleanString(data['timezone']),
        latitude: parseCoord(data['latitude']),
        longitude: parseCoord(data['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIpInfo(
    http.Client client,
    String ip,
  ) async {
    const name = 'IPinfo.io';
    const color = Color(0xFF2DD4BF);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://ipinfo.io/json'
          : 'https://ipinfo.io/${Uri.encodeComponent(ip)}/json';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['bogon'] == true) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Bogon IP',
        );
      }
      if (data['error'] != null) {
        final err = _asMap(data['error']);
        final msg = err != null
            ? (err['message'] ?? err['title'] ?? 'Lookup failed')
            : data['error'];
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: msg.toString(),
        );
      }
      final locParts = (data['loc']?.toString() ?? '').split(',');
      final lat = locParts.length == 2 ? parseCoord(locParts[0]) : null;
      final lng = locParts.length == 2 ? parseCoord(locParts[1]) : null;
      final parsedOrg = splitAsnAndOwner(data['org']);
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city']),
        region: cleanString(data['region']),
        country: cleanString(data['country']),
        asn: parsedOrg.asn,
        isp: parsedOrg.owner,
        timezone: cleanString(data['timezone']),
        latitude: lat,
        longitude: lng,
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIp2Location(
    http.Client client,
    String ip,
  ) async {
    const name = 'IP2Location.io';
    const color = Color(0xFFFB7185);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://api.ip2location.io/'
          : 'https://api.ip2location.io/?ip=${Uri.encodeComponent(ip)}';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null) {
        final err = _asMap(data['error']);
        final msg =
            err != null ? (err['error_message'] ?? 'Lookup failed') : data['error'];
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: msg.toString(),
        );
      }
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city_name']),
        region: cleanString(data['region_name']),
        country: cleanString(data['country_name']),
        asn: normalizeAsn(data['asn']),
        isp: cleanString(data['as']),
        timezone: cleanString(data['time_zone']),
        latitude: parseCoord(data['latitude']),
        longitude: parseCoord(data['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIpLocate(
    http.Client client,
    String ip,
  ) async {
    const name = 'IPLocate.io';
    const color = Color(0xFF818CF8);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://iplocate.io/api/lookup/'
          : 'https://iplocate.io/api/lookup/${Uri.encodeComponent(ip)}';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: data['error'].toString(),
        );
      }
      final asnMap = _asMap(data['asn']);
      final company = _asMap(data['company']);
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city']),
        region: cleanString(data['subdivision']),
        country: cleanString(data['country']),
        asn: normalizeAsn(asnMap?['asn'] ?? data['asn']),
        isp: cleanString(company?['name']) ??
            cleanString(asnMap?['name']) ??
            cleanString(data['org']),
        timezone: cleanString(data['time_zone']),
        latitude: parseCoord(data['latitude']),
        longitude: parseCoord(data['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIpQuery(
    http.Client client,
    String ip,
  ) async {
    const name = 'IPQuery.io';
    const color = Color(0xFF4ADE80);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://api.ipquery.io/?format=json'
          : 'https://api.ipquery.io/${Uri.encodeComponent(ip)}?format=json';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: data['error'].toString(),
        );
      }
      final loc = _asMap(data['location']);
      final isp = _asMap(data['isp']);
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(loc?['city']),
        region: cleanString(loc?['state']),
        country: cleanString(loc?['country']),
        asn: normalizeAsn(isp?['asn']),
        isp: cleanString(isp?['org']) ?? cleanString(isp?['isp']),
        timezone: cleanString(loc?['timezone']),
        latitude: parseCoord(loc?['latitude']),
        longitude: parseCoord(loc?['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIpGuide(
    http.Client client,
    String ip,
  ) async {
    const name = 'ip.guide';
    const color = Color(0xFFF97316);
    final sw = Stopwatch()..start();
    try {
      final url = ip.isEmpty
          ? 'https://ip.guide/'
          : 'https://ip.guide/${Uri.encodeComponent(ip)}';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null || data['message'] != null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: (data['error'] ?? data['message']).toString(),
        );
      }
      final loc = _asMap(data['location']);
      final net = _asMap(data['network']);
      final asnMap = _asMap(net?['autonomous_system']);
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(loc?['city']),
        region: null,
        country: cleanString(loc?['country']),
        asn: normalizeAsn(asnMap?['asn']),
        isp: cleanString(asnMap?['organization']) ??
            cleanString(asnMap?['name']),
        timezone: cleanString(loc?['timezone']),
        latitude: parseCoord(loc?['latitude']),
        longitude: parseCoord(loc?['longitude']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }

  static Future<ProviderEstimate> _fetchIpApiCom(
    http.Client client,
    String ip,
  ) async {
    const name = 'ip-api.com';
    const color = Color(0xFFBE185D);
    final sw = Stopwatch()..start();
    try {
      const fields =
          'status,message,country,regionName,city,lat,lon,timezone,isp,org,as,query';
      final url = ip.isEmpty
          ? 'http://ip-api.com/json/?fields=$fields'
          : 'http://ip-api.com/json/${Uri.encodeComponent(ip)}?fields=$fields';
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(_timeout);
      sw.stop();
      if (res.statusCode != 200) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      final status = cleanString(data['status'])?.toLowerCase();
      if (status == 'fail' || (status != null && status != 'success')) {
        return _errorEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: (data['message'] ?? 'Lookup failed').toString(),
        );
      }
      final parsedAs = splitAsnAndOwner(data['as']);
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['query']),
        city: cleanString(data['city']),
        region: cleanString(data['regionName']),
        country: cleanString(data['country']),
        asn: parsedAs.asn,
        isp: parsedAs.owner ??
            cleanString(data['org']) ??
            cleanString(data['isp']),
        timezone: cleanString(data['timezone']),
        latitude: parseCoord(data['lat']),
        longitude: parseCoord(data['lon']),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return _errorEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: e,
      );
    }
  }
}
