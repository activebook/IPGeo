import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ip_geo_triangulator/main.dart';

final Uint8List _kTransparentTilePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _MemoryTestTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_kTransparentTilePng);
  }
}

ProviderEstimate _estimate({
  String providerName = 'TestProvider',
  Color color = Colors.blue,
  String? ip = '8.8.8.8',
  String? city,
  String? region,
  String? country,
  String? asn,
  String? isp,
  double? latitude,
  double? longitude,
  int latencyMs = 50,
  String? error,
}) {
  return ProviderEstimate(
    providerName: providerName,
    color: color,
    ip: ip,
    city: city,
    region: region,
    country: country,
    asn: asn,
    isp: isp,
    latitude: latitude,
    longitude: longitude,
    latencyMs: latencyMs,
    error: error,
  );
}

void main() {
  group('Coordinate validation', () {
    test('rejects (0, 0), NaN, Infinity, null, and out-of-range coordinates', () {
      expect(_estimate(latitude: 0.0, longitude: 0.0).hasValidCoords, isFalse);
      expect(_estimate(latitude: 0.0, longitude: 0.0).isSuccess, isFalse);
      expect(_estimate(latitude: 0.0, longitude: 0.0).latLng, isNull);

      expect(_estimate(latitude: double.nan, longitude: 10.0).hasValidCoords, isFalse);
      expect(_estimate(latitude: 10.0, longitude: double.infinity).hasValidCoords, isFalse);
      expect(_estimate(latitude: 91.0, longitude: 0.0).hasValidCoords, isFalse);
      expect(_estimate(latitude: -90.1, longitude: 0.0).hasValidCoords, isFalse);
      expect(_estimate(latitude: 0.0, longitude: 180.1).hasValidCoords, isFalse);
      expect(_estimate(latitude: 0.0, longitude: -180.1).hasValidCoords, isFalse);
      expect(_estimate(latitude: null, longitude: 10.0).hasValidCoords, isFalse);
    });

    test('accepts valid coordinates unless error is set', () {
      final ok = _estimate(latitude: 37.3861, longitude: -122.0839);
      expect(ok.hasValidCoords, isTrue);
      expect(ok.isSuccess, isTrue);
      expect(ok.latLng, isNotNull);

      final withError = _estimate(
        latitude: 37.3861,
        longitude: -122.0839,
        error: 'Rate limited',
      );
      expect(withError.hasValidCoords, isTrue);
      expect(withError.isSuccess, isFalse);
    });
  });

  group('IP validation', () {
    test('strictly validates IPv4, IPv6, and IPv4-mapped IPv6 and rejects empty/invalid inputs', () {
      expect(IpGeoService.isValidIp(''), isFalse);
      expect(IpGeoService.isValidIp('   '), isFalse);
      expect(IpGeoService.isValidIp('8.8.8.8'), isTrue);
      expect(IpGeoService.isValidIp('1.1.1.1'), isTrue);
      expect(IpGeoService.isValidIp('2001:4860:4860::8888'), isTrue);
      expect(IpGeoService.isValidIp('::1'), isTrue);
      expect(IpGeoService.isValidIp('::ffff:8.8.8.8'), isTrue);

      expect(IpGeoService.isValidIp('999.999.999.999'), isFalse);
      expect(IpGeoService.isValidIp('google.com'), isFalse);
      expect(IpGeoService.isValidIp('1.2.3'), isFalse);
      expect(IpGeoService.isValidIp('2001:::8888'), isFalse);
      expect(IpGeoService.isValidIp('8.8.8.8/24'), isFalse);
    });

    test('detects private, loopback, CGNAT, link-local, and reserved IPs accurately', () {
      expect(IpGeoService.isPrivateOrReservedIp('127.0.0.1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('10.0.0.1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('172.16.5.4'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('172.31.255.254'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('172.32.0.1'), isFalse);
      expect(IpGeoService.isPrivateOrReservedIp('192.168.1.1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('100.64.0.1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('169.254.10.1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('0.0.0.0'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('224.0.0.1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('::1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('::'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('fe80::1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('fd00::1'), isTrue);
      expect(IpGeoService.isPrivateOrReservedIp('::ffff:192.168.1.1'), isTrue);

      expect(IpGeoService.isPrivateOrReservedIp('8.8.8.8'), isFalse);
      expect(IpGeoService.isPrivateOrReservedIp('1.1.1.1'), isFalse);
      expect(IpGeoService.isPrivateOrReservedIp('2606:4700:4700::1111'), isFalse);
    });
  });

  group('LocationConsensus normalization, Unicode, antimeridian, and similarity', () {
    test('normalizes diacritics, abbreviations, and preserves non-Latin Unicode letters', () {
      expect(LocationConsensus.normalize('São Paulo'), 'sao paulo');
      expect(LocationConsensus.normalize('Saint-Louis'), 'st louis');
      expect(LocationConsensus.normalize('Mount View'), 'mt view');
      expect(LocationConsensus.normalize('東京'), '東京');
      expect(LocationConsensus.normalize('Москва-Сити'), 'москва сити');
      expect(LocationConsensus.normalize('القاهرة'), 'القاهرة');
      expect(LocationConsensus.normalizeCountry('SE'), 'sweden');
      expect(LocationConsensus.normalizeCountry('CH'), 'switzerland');
      expect(LocationConsensus.normalizeCountry('IT'), 'italy');
      expect(LocationConsensus.normalizeCountry('TW'), 'taiwan');
      expect(LocationConsensus.normalizeCountry('GB'), 'united kingdom');
      expect(LocationConsensus.normalizeRegion('WA', country: 'US'), 'washington');
      expect(LocationConsensus.normalizeRegion('NY', country: 'US'), 'new york');
      expect(LocationConsensus.normalizeRegion('DC', country: 'US'), 'district of columbia');
    });

    test('computes antimeridian-safe circular centroid and groups compatible Pacific points', () {
      final fijiEast = _estimate(
        providerName: 'P1',
        city: 'Suva',
        country: 'FJ',
        latitude: -18.1416,
        longitude: 179.95,
      );
      final fijiWest = _estimate(
        providerName: 'P2',
        city: 'Suva',
        country: 'Fiji',
        latitude: -18.1416,
        longitude: -179.95,
      );
      final groups = LocationConsensus.group([fijiEast, fijiWest]);
      expect(groups.length, 1);
      expect(groups.first.anchorLatLng!.longitude.abs(), greaterThan(179.0));

      final options = buildClusterMapOptions(groups.first, interactive: false);
      expect(options.initialCenter.longitude.abs(), greaterThan(179.0));

      final emptyOptions = buildClusterMapOptions(
        LocationGroup(
          city: '',
          region: '',
          country: '',
          displayLocation: 'Unknown',
          providers: const [],
        ),
      );
      expect(emptyOptions.initialZoom, 2);
    });

    test('does not false-match substrings like virginia/west virginia or niger/nigeria', () {
      expect(LocationConsensus.areSimilar('virginia', 'west virginia'), isFalse);
      expect(LocationConsensus.areSimilar('kansas', 'arkansas'), isFalse);
      expect(LocationConsensus.areSimilar('niger', 'nigeria'), isFalse);
      expect(LocationConsensus.areSimilar('oman', 'romania'), isFalse);
      expect(LocationConsensus.areSimilar('india', 'indiana'), isFalse);
      expect(LocationConsensus.areSimilar('york', 'new york'), isFalse);
    });
  });

  group('LocationConsensus grouping and summaries', () {
    test('merges ISO-2 country and state codes with full names and non-Latin names', () {
      final estimates = [
        _estimate(
          providerName: 'IPinfo.io',
          city: 'Mountain View',
          region: 'California',
          country: 'US',
          latitude: 37.3861,
          longitude: -122.0839,
        ),
        _estimate(
          providerName: 'ipwho.is',
          city: 'Mountain View',
          region: 'CA',
          country: 'United States',
          latitude: 37.3900,
          longitude: -122.0812,
        ),
        _estimate(
          providerName: 'ip.guide',
          city: 'Mountain View',
          region: null,
          country: 'United States',
          latitude: 37.4056,
          longitude: -122.0775,
        ),
      ];

      final groups = LocationConsensus.group(estimates);
      expect(groups.length, 1);
      expect(groups.first.providers.length, 3);
      expect(groups.first.country, 'United States');
      expect(
        LocationConsensus.summarize(groups, 3),
        'Mountain View, California, United States (3/3 agree)',
      );

      final tokyoGroups = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: '東京',
          country: 'Japan',
          latitude: 35.68,
          longitude: 139.76,
        ),
        _estimate(
          providerName: 'B',
          city: '東京',
          country: 'JP',
          latitude: 35.68,
          longitude: 139.77,
        ),
      ]);
      expect(tokyoGroups.length, 1);
      expect(tokyoGroups.first.providers.length, 2);
    });

    test('does not merge empty-field estimates across distant coordinates', () {
      final springfieldIl = _estimate(
        providerName: 'P1',
        city: 'Springfield',
        region: 'Illinois',
        country: 'United States',
        latitude: 39.7817,
        longitude: -89.6501,
      );
      final springfieldMoMissingRegion = _estimate(
        providerName: 'P2',
        city: 'Springfield',
        region: null,
        country: 'United States',
        latitude: 37.2090,
        longitude: -93.2923,
      );
      final groups = LocationConsensus.group([
        springfieldIl,
        springfieldMoMissingRegion,
      ]);
      expect(groups.length, 2);
    });

    test('reports tie deterministically, plus majority and plurality accurately', () {
      final tieGroups = LocationConsensus.group([
        _estimate(
          providerName: 'C',
          city: 'New York',
          region: 'New York',
          country: 'United States',
          latitude: 40.71,
          longitude: -74.00,
        ),
        _estimate(
          providerName: 'D',
          city: 'New York',
          region: 'New York',
          country: 'United States',
          latitude: 40.71,
          longitude: -74.00,
        ),
        _estimate(
          providerName: 'A',
          city: 'Ashburn',
          region: 'Virginia',
          country: 'United States',
          latitude: 39.04,
          longitude: -77.48,
        ),
        _estimate(
          providerName: 'B',
          city: 'Ashburn',
          region: 'Virginia',
          country: 'United States',
          latitude: 39.04,
          longitude: -77.48,
        ),
      ]);
      expect(
        LocationConsensus.summarize(tieGroups, 4),
        'Ashburn, Virginia, United States (2/4 tie)',
      );

      final pluralityGroups = [
        LocationGroup(
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'Japan',
          displayLocation: 'Tokyo, Tokyo, Japan',
          providers: [
            _estimate(providerName: 'A', latitude: 35.68, longitude: 139.76),
            _estimate(providerName: 'B', latitude: 35.68, longitude: 139.76),
          ],
        ),
        LocationGroup(
          city: 'Osaka',
          region: 'Osaka',
          country: 'Japan',
          displayLocation: 'Osaka, Osaka, Japan',
          providers: [
            _estimate(providerName: 'C', latitude: 34.69, longitude: 135.50),
          ],
        ),
        LocationGroup(
          city: 'Singapore',
          region: '',
          country: 'Singapore',
          displayLocation: 'Singapore, Singapore',
          providers: [
            _estimate(providerName: 'D', latitude: 1.35, longitude: 103.82),
          ],
        ),
        LocationGroup(
          city: 'Seoul',
          region: '',
          country: 'South Korea',
          displayLocation: 'Seoul, South Korea',
          providers: [
            _estimate(providerName: 'E', latitude: 37.56, longitude: 126.97),
          ],
        ),
      ];
      expect(
        LocationConsensus.summarize(pluralityGroups, 5),
        'Tokyo, Tokyo, Japan (2/5 plurality)',
      );
    });
  });

  group('ASN & Owner normalization and consensus', () {
    test('normalizes integer/string ASNs and splits combined ASN+owner strings', () {
      expect(IpGeoService.normalizeAsn(15169), 'AS15169');
      expect(IpGeoService.normalizeAsn('15169'), 'AS15169');
      expect(IpGeoService.normalizeAsn('as13335'), 'AS13335');
      expect(IpGeoService.normalizeAsn(0), isNull);
      expect(IpGeoService.normalizeAsn('-'), isNull);

      final split1 = IpGeoService.splitAsnAndOwner('AS15169 Google LLC');
      expect(split1.asn, 'AS15169');
      expect(split1.owner, 'Google LLC');

      final split2 = IpGeoService.splitAsnAndOwner('Cloudflare, Inc.');
      expect(split2.asn, isNull);
      expect(split2.owner, 'Cloudflare, Inc.');
    });

    test('summarizes majority ASN deterministically across ties and most common owner name', () {
      final summary = IpGeoService.summarizeAsn([
        _estimate(asn: 'AS15169', isp: 'Google LLC'),
        _estimate(asn: 'AS15169', isp: 'Google LLC'),
        _estimate(asn: 'AS15169', isp: 'Google'),
        _estimate(asn: 'AS13335', isp: 'Cloudflare'),
      ]);
      expect(summary, 'AS15169 · Google LLC');

      final tied = IpGeoService.summarizeAsn([
        _estimate(asn: 'AS15169', isp: 'Google'),
        _estimate(asn: 'AS13335', isp: 'Cloudflare'),
      ]);
      expect(tied, 'AS13335 · Cloudflare');
    });
  });

  group('Error message sanitization', () {
    test('strips URI details, trailing punctuation, and exception prefixes', () {
      final ex = http.ClientException(
        'Failed to fetch',
        Uri.parse('https://api.ip2location.io/?ip=2a09%3Abac5%3A6248%3A3141%3A%3A4e8%3A58'),
      );
      expect(IpGeoService.formatError(ex), 'Failed to fetch');
      expect(
        IpGeoService.formatError(TimeoutException('Future not completed')),
        'Request timed out',
      );
      expect(
        IpGeoService.formatError(
          'SocketException: Connection refused, uri=https://ipwho.is/8.8.8.8',
        ),
        'Connection refused',
      );
      expect(
        IpGeoService.formatError(
          'Rate limited: https://ipinfo.io/pricing',
        ),
        'Rate limited',
      );
    });
  });

  group('IpGeoService.lookup with MockClient', () {
    test('parses all 10 providers consistently on resolved dual-stack IPv4 and handles error/malformed JSON safely', () async {
      final requestedUrls = <String>[];
      final mockClient = MockClient((request) async {
        final url = request.url.toString();
        requestedUrls.add(url);

        if (url.contains('api.ipify.org')) {
          return http.Response(jsonEncode({'ip': '8.8.8.8'}), 200);
        }
        if (url.contains('api6.ipify.org')) {
          return http.Response(jsonEncode({'ip': '2001:4860:4860::8888'}), 200);
        }
        if (url.contains('ipwho.is')) {
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'success': true,
              'city': 'Mountain View',
              'region': 'California',
              'country': 'United States',
              'connection': {'asn': 15169, 'org': 'Google LLC'},
              'timezone': {'id': 'America/Los_Angeles'},
              'latitude': 37.3861,
              'longitude': -122.0839,
            }),
            200,
          );
        }
        if (url.contains('get.geojs.io')) {
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'city': 'Mountain View',
              'region': 'California',
              'country': 'United States',
              'organization': 'AS15169 Google LLC',
              'latitude': '37.3861',
              'longitude': '-122.0839',
            }),
            200,
          );
        }
        final host = request.url.host;
        if (host == 'ipapi.co') {
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'city': 'Mountain View',
              'region': 'California',
              'country_name': 'United States',
              'asn': 'AS15169',
              'org': 'Google LLC',
              'latitude': 37.3861,
              'longitude': -122.0839,
            }),
            200,
          );
        }
        if (host == 'freeipapi.com') {
          return http.Response(
            jsonEncode({
              'ipAddress': '8.8.8.8',
              'cityName': 'Mountain View',
              'regionName': 'California',
              'countryName': 'United States',
              'asn': '15169',
              'asnOrganization': 'Google LLC',
              'latitude': 37.3861,
              'longitude': -122.0839,
            }),
            200,
          );
        }
        if (url.contains('api.ip.sb')) {
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'city': 'Mountain View',
              'region': 'California',
              'country': 'United States',
              'asn': 15169,
              'asn_organization': 'Google LLC',
              'latitude': 37.3861,
              'longitude': -122.0839,
            }),
            200,
          );
        }
        if (url.contains('ipinfo.io')) {
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'city': 'Mountain View',
              'region': 'California',
              'country': 'US',
              'org': 'AS15169 Google LLC',
              'loc': '37.3861,-122.0839',
            }),
            200,
          );
        }
        if (url.contains('api.ip2location.io')) {
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'city_name': 'Mountain View',
              'region_name': 'California',
              'country_name': 'United States',
              'asn': '15169',
              'as': 'Google LLC',
              'latitude': 37.3861,
              'longitude': -122.0839,
            }),
            200,
          );
        }
        if (url.contains('iplocate.io')) {
          // Intentionally send string/bool instead of Map for nested objects to verify TypeError safety
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'city': 'Mountain View',
              'subdivision': 'California',
              'country': 'United States',
              'asn': 'AS15169',
              'company': false,
              'org': 'Google LLC',
              'latitude': 37.3861,
              'longitude': -122.0839,
            }),
            200,
          );
        }
        if (url.contains('api.ipquery.io')) {
          // API-level error containing URL must be sanitized
          return http.Response(
            jsonEncode({
              'error': 'Rate limit exceeded: https://api.ipquery.io/docs',
            }),
            200,
          );
        }
        if (url.contains('ip.guide')) {
          return http.Response(
            jsonEncode({
              'ip': '8.8.8.8',
              'location': {
                'city': 'Mountain View',
                'country': 'United States',
                'latitude': 37.3861,
                'longitude': -122.0839,
              },
              'network': {
                'autonomous_system': {
                  'asn': 15169,
                  'organization': 'Google LLC',
                },
              },
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final res = await IpGeoService.lookup(
        client: mockClient,
        knownIpv6: '2001:db8::stale',
      );
      expect(res.detectedIp, '8.8.8.8');
      expect(res.selfIpv4, '8.8.8.8');
      expect(res.selfIpv6, '2001:4860:4860::8888');
      expect(
        res.locationGroups.length,
        1,
        reason:
            'groups=${res.locationGroups.map((g) => '${g.displayLocation}:${g.providers.map((p) => p.providerName).toList()}').toList()} '
            'failed=${res.failedProviders.map((f) => '${f.providerName}:${f.error}').toList()}',
      );
      expect(res.locationGroups.first.providers.length, 9);
      expect(res.failedProviders.length, 1);
      expect(res.failedProviders.first.providerName, 'IPQuery.io');
      expect(res.failedProviders.first.error, 'Rate limit exceeded');
      expect(res.consensusSummary, 'Mountain View, California, United States (9/9 agree)');
      expect(res.asnSummary, 'AS15169 · Google LLC');

      // Every geolocation provider must have received explicit 8.8.8.8 target
      final providerRequests = requestedUrls
          .where((u) => !u.contains('ipify.org'))
          .toList();
      expect(providerRequests.length, 10);
      expect(providerRequests.every((u) => u.contains('8.8.8.8')), isTrue);
    });

    test('handles IPv6-only self lookup cleanly and clears stale selfIpv6 on network change', () async {
      final mockClient = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('api.ipify.org')) {
          return http.Response('unavailable', 500);
        }
        if (url.contains('api6.ipify.org')) {
          return http.Response(jsonEncode({'ip': '2001:db8::1'}), 200);
        }
        if (url.contains('ipwho.is')) {
          return http.Response(
            jsonEncode({
              'ip': '2001:db8::1',
              'success': true,
              'city': 'Zurich',
              'region': 'Zurich',
              'country': 'Switzerland',
              'connection': {'asn': 15169, 'org': 'Google LLC', 'isp': 'Google LLC'},
              'latitude': 47.3769,
              'longitude': 8.5417,
            }),
            200,
          );
        }
        if (url.contains('get.geojs.io')) {
          return http.Response(
            jsonEncode({
              'ip': '2001:db8::1',
              'city': 'nil',
              'region': '-',
              'country': 'Switzerland',
              'latitude': '0',
              'longitude': '0',
            }),
            200,
          );
        }
        return http.Response('{"error":"disabled in test"}', 404);
      });

      final res = await IpGeoService.lookup(client: mockClient);
      expect(res.detectedIp, '2001:db8::1');
      expect(res.detectedIpv6, isNull);
      expect(res.locationGroups.length, 1);
      expect(
        res.failedProviders.any(
          (e) =>
              e.providerName == 'GeoJS' &&
              e.error == 'No valid coordinates returned',
        ),
        isTrue,
      );

      // Simulate network switch to IPv4-only: stale selfIpv6 must not carry forward
      final v4OnlyClient = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('api.ipify.org')) {
          return http.Response(jsonEncode({'ip': '1.1.1.1'}), 200);
        }
        if (url.contains('api6.ipify.org')) {
          return http.Response('unreachable', 500);
        }
        return http.Response('{"error":"disabled"}', 404);
      });
      final v4OnlyRes = await IpGeoService.lookup(
        client: v4OnlyClient,
        knownIpv4: '203.0.113.5',
        knownIpv6: '2001:db8::1',
      );
      expect(v4OnlyRes.selfIpv4, '1.1.1.1');
      expect(v4OnlyRes.selfIpv6, isNull);
    });
  });

  group('IpGeolocationApp widget tests', () {
    final testTiles = _MemoryTestTileProvider();

    testWidgets('renders dual-stack IPs, ASN, copy interactions, refresh, private IP feedback, and fullscreen map', (tester) async {
      String? copiedClipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall methodCall) async {
          if (methodCall.method == 'Clipboard.setData') {
            copiedClipboardText =
                (methodCall.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      var lookupCount = 0;
      final resultV4 = LookupResult(
        queriedTarget: 'My Public IP',
        estimates: [
          _estimate(
            providerName: 'ipwho.is',
            ip: '203.0.113.5',
            city: 'Tokyo',
            region: 'Tokyo',
            country: 'Japan',
            asn: 'AS2516',
            isp: 'KDDI CORPORATION',
            latitude: 35.6762,
            longitude: 139.6503,
          ),
        ],
        locationGroups: [
          LocationGroup(
            city: 'Tokyo',
            region: 'Tokyo',
            country: 'Japan',
            displayLocation: 'Tokyo, Tokyo, Japan',
            providers: [
              _estimate(
                providerName: 'ipwho.is',
                ip: '203.0.113.5',
                city: 'Tokyo',
                region: 'Tokyo',
                country: 'Japan',
                asn: 'AS2516',
                isp: 'KDDI CORPORATION',
                latitude: 35.6762,
                longitude: 139.6503,
              ),
            ],
          ),
        ],
        failedProviders: [
          _estimate(
            providerName: 'IP2Location.io',
            latitude: null,
            longitude: null,
            error: 'Failed to fetch',
          ),
        ],
        consensusSummary: 'Tokyo, Tokyo, Japan (1/1 agree)',
        asnSummary: 'AS2516 · KDDI CORPORATION',
        detectedIp: '203.0.113.5',
        detectedIpv6: '2001:db8::99',
        selfIpv4: '203.0.113.5',
        selfIpv6: '2001:db8::99',
        lookupSeq: 1,
      );

      final resultV6 = LookupResult(
        queriedTarget: '2001:db8::99',
        estimates: [
          _estimate(
            providerName: 'ipwho.is',
            ip: '2001:db8::99',
            city: 'Osaka',
            region: 'Osaka',
            country: 'Japan',
            asn: 'AS2516',
            isp: 'KDDI CORPORATION',
            latitude: 34.6937,
            longitude: 135.5023,
          ),
        ],
        locationGroups: [
          LocationGroup(
            city: 'Osaka',
            region: 'Osaka',
            country: 'Japan',
            displayLocation: 'Osaka, Osaka, Japan',
            providers: [
              _estimate(
                providerName: 'ipwho.is',
                ip: '2001:db8::99',
                city: 'Osaka',
                region: 'Osaka',
                country: 'Japan',
                asn: 'AS2516',
                isp: 'KDDI CORPORATION',
                latitude: 34.6937,
                longitude: 135.5023,
              ),
            ],
          ),
        ],
        failedProviders: const [],
        consensusSummary: 'Osaka, Osaka, Japan (1/1 agree)',
        asnSummary: 'AS2516 · KDDI CORPORATION',
        detectedIp: '2001:db8::99',
        detectedIpv6: null,
        selfIpv4: '203.0.113.5',
        selfIpv6: '2001:db8::99',
        lookupSeq: 2,
      );

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: testTiles,
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async {
            lookupCount++;
            if (customIp == '2001:db8::99') return resultV6;
            return resultV4;
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('IP Geolocation'), findsOneWidget);
      expect(find.text('203.0.113.5'), findsOneWidget);
      expect(find.text('2001:db8::99'), findsOneWidget);
      expect(find.text('Tokyo, Tokyo, Japan (1/1 agree)'), findsOneWidget);
      expect(find.text('ASN & Owner'), findsOneWidget);

      // Copy active IP on tap
      await tester.tap(find.text('203.0.113.5'));
      await tester.pumpAndSettle();
      expect(copiedClipboardText, '203.0.113.5');
      expect(find.text('Copied IP: 203.0.113.5'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      // Unavailable accordion starts collapsed; expand to inspect failure reason
      final unavailHeader = find.text('Unavailable (1)');
      await tester.ensureVisible(unavailHeader);
      await tester.tap(unavailHeader);
      await tester.pumpAndSettle();
      final unavailRow = find.text('IP2Location.io');
      await tester.ensureVisible(unavailRow);
      expect(unavailRow.hitTestable(), findsOneWidget);

      // Open fullscreen interactive map and check Esri attribution
      final fullScreenBtn = find.byTooltip('Open interactive map');
      await tester.ensureVisible(fullScreenBtn);
      await tester.tap(fullScreenBtn);
      await tester.pumpAndSettle();
      expect(find.byType(FullScreenMapPage), findsOneWidget);
      expect(find.text('Tokyo, Tokyo, Japan'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Switch to IPv6
      await tester.ensureVisible(find.text('2001:db8::99'));
      await tester.tap(find.text('2001:db8::99'));
      await tester.pumpAndSettle();
      expect(find.text('Osaka, Osaka, Japan (1/1 agree)'), findsOneWidget);

      // One-tap Refresh re-queries active lookup
      final countBeforeRefresh = lookupCount;
      final refreshBtn = find.byTooltip('Refresh');
      await tester.ensureVisible(refreshBtn);
      await tester.tap(refreshBtn);
      await tester.pumpAndSettle();
      expect(lookupCount, countBeforeRefresh + 1);

      // Open search bar and test invalid format + private IP rejection
      final lookupBtn = find.byTooltip('Lookup IP');
      await tester.ensureVisible(lookupBtn);
      await tester.tap(lookupBtn);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'not-an-ip');
      await tester.tap(find.text('Lookup'));
      await tester.pump();
      expect(
        find.text('Invalid IP format. Enter a valid IPv4 or IPv6 address.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), '192.168.1.1');
      await tester.tap(find.text('Lookup'));
      await tester.pump();
      expect(
        find.text(
          'Private or reserved IP addresses do not have a public geolocation.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows centered IPGeo splash screen on open and transitions to home', (tester) async {
      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: const Duration(milliseconds: 250),
          tileProvider: testTiles,
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async {
            return LookupResult(
              queriedTarget: 'My Public IP',
              estimates: [
                _estimate(
                  providerName: 'ipwho.is',
                  ip: '1.1.1.1',
                  city: 'Sydney',
                  region: 'New South Wales',
                  country: 'Australia',
                  asn: 'AS13335',
                  isp: 'Cloudflare, Inc.',
                  latitude: -33.8688,
                  longitude: 151.2093,
                ),
              ],
              locationGroups: [
                LocationGroup(
                  city: 'Sydney',
                  region: 'New South Wales',
                  country: 'Australia',
                  displayLocation: 'Sydney, New South Wales, Australia',
                  providers: [
                    _estimate(
                      providerName: 'ipwho.is',
                      ip: '1.1.1.1',
                      city: 'Sydney',
                      region: 'New South Wales',
                      country: 'Australia',
                      asn: 'AS13335',
                      isp: 'Cloudflare, Inc.',
                      latitude: -33.8688,
                      longitude: 151.2093,
                    ),
                  ],
                ),
              ],
              failedProviders: const [],
              consensusSummary: 'Sydney, New South Wales, Australia (1/1 agree)',
              asnSummary: 'AS13335 · Cloudflare, Inc.',
              detectedIp: '1.1.1.1',
              lookupSeq: 1,
            );
          },
        ),
      );

      await tester.pump();

      expect(find.byKey(const ValueKey('splash')), findsOneWidget);
      expect(find.text('IPGeo'), findsOneWidget);
      expect(find.text('Multi-Provider IP Geolocation'), findsNothing);
      expect(find.byType(Image), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('splash')), findsNothing);
      expect(find.text('IP Geolocation'), findsOneWidget);
      expect(find.text('1.1.1.1'), findsOneWidget);
    });

    testWidgets('shows shimmering skeleton screen, equal-width buttons, accordion toggle, and drops stale overlapping lookup', (tester) async {
      final seq1Completer = Completer<LookupResult>();
      final seq2Completer = Completer<LookupResult>();

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: testTiles,
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) {
            if (lookupSeq == 1) return seq1Completer.future;
            return seq2Completer.future;
          },
        ),
      );
      await tester.pump();

      // Shimmer skeleton replaces spinning loader while lookup is in flight
      expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Open search bar and verify Local + Lookup equal widths
      await tester.tap(find.byTooltip('Lookup IP'));
      await tester.pump();

      final localFinder = find.widgetWithText(FilledButton, 'Local');
      final lookupFinder = find.widgetWithText(FilledButton, 'Lookup');
      expect(localFinder, findsOneWidget);
      expect(lookupFinder, findsOneWidget);
      expect(
        tester.getSize(localFinder).width,
        closeTo(tester.getSize(lookupFinder).width, 0.5),
      );

      // Trigger lookup #2 while #1 is still in flight
      await tester.enterText(find.byType(TextField), '8.8.8.8');
      await tester.tap(lookupFinder);
      await tester.pump();

      // Complete lookup #2 first
      seq2Completer.complete(
        LookupResult(
          queriedTarget: '8.8.8.8',
          estimates: [
            _estimate(
              providerName: 'ipwho.is',
              ip: '8.8.8.8',
              city: 'Mountain View',
              region: 'California',
              country: 'United States',
              asn: 'AS15169',
              isp: 'Google LLC',
              latitude: 37.3861,
              longitude: -122.0839,
            ),
          ],
          locationGroups: [
            LocationGroup(
              city: 'Mountain View',
              region: 'California',
              country: 'United States',
              displayLocation: 'Mountain View, California, United States',
              providers: [
                _estimate(
                  providerName: 'ipwho.is',
                  ip: '8.8.8.8',
                  city: 'Mountain View',
                  region: 'California',
                  country: 'United States',
                  asn: 'AS15169',
                  isp: 'Google LLC',
                  latitude: 37.3861,
                  longitude: -122.0839,
                ),
              ],
            ),
          ],
          failedProviders: const [],
          consensusSummary: 'Mountain View, California, United States (1/1 agree)',
          asnSummary: 'AS15169 · Google LLC',
          detectedIp: '8.8.8.8',
          isCustomLookup: true,
          lookupSeq: 2,
        ),
      );
      await tester.pumpAndSettle();

      // Complete stale lookup #1 out-of-order: UI must remain on 8.8.8.8
      seq1Completer.complete(
        const LookupResult(
          queriedTarget: 'My Public IP',
          estimates: [],
          locationGroups: [],
          failedProviders: [],
          consensusSummary: 'Stale City (1/1 agree)',
          asnSummary: 'AS9999 · Stale ISP',
          detectedIp: '198.51.100.9',
          lookupSeq: 1,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('skeleton')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(DetectedIpCard),
          matching: find.text('8.8.8.8'),
        ),
        findsOneWidget,
      );
      expect(find.text('198.51.100.9'), findsNothing);
      expect(find.text('AS15169 · Google LLC'), findsOneWidget);
      expect(
        find.text('37.3861, -122.0839 · AS15169 · Google LLC'),
        findsOneWidget,
      );

      // Verify custom accordion collapses and expands cleanly
      final providerFinder = find.text('Providers (1)');
      await tester.ensureVisible(providerFinder);
      final rowFinder = find.text('37.3861, -122.0839 · AS15169 · Google LLC');
      await tester.tap(providerFinder);
      await tester.pumpAndSettle();
      expect(rowFinder.hitTestable(), findsNothing);

      await tester.tap(providerFinder);
      await tester.pumpAndSettle();
      await tester.ensureVisible(rowFinder);
      expect(rowFinder.hitTestable(), findsOneWidget);
    });

    testWidgets('ProviderRow places latency on title line and wraps long details cleanly on narrow screens', (tester) async {
      const longSubtitle =
          '41.2591, -95.8517 · AS396982 · Comcast Cable Communications Holdings, LLC';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 310,
                child: Card(
                  child: ProviderRow(
                    icon: Icons.check_circle,
                    iconColor: Color(0xFFA78BFA),
                    title: 'ip.guide',
                    subtitle: longSubtitle,
                    subtitleColor: Color(0xFF64748B),
                    latencyMs: 235,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final titleBox = tester.getRect(find.text('ip.guide'));
      final latencyBox = tester.getRect(find.text('235 ms'));
      final subtitleBox = tester.getRect(find.text(longSubtitle));

      // Latency shares Line 1 above the details line, leaving full card width for details
      expect((latencyBox.top - titleBox.top).abs(), lessThan(4.0));
      expect(subtitleBox.top, greaterThanOrEqualTo(titleBox.bottom - 1.0));
      expect(subtitleBox.height, greaterThan(18.0));
    });
  });

  group('Progressive streaming lookupStream & UI stages', () {
    test('IpGeoService.lookupStream emits immediately on first valid response, coalesces intermediate batches, and completes cleanly', () async {
      final completers = <String, Completer<http.Response>>{};
      Completer<http.Response> completerFor(String key) =>
          completers.putIfAbsent(key, Completer<http.Response>.new);

      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('api.ipify.org')) {
          return http.Response(jsonEncode({'ip': '8.8.8.8'}), 200);
        }
        if (url.contains('api6.ipify.org')) {
          return http.Response('unavailable', 500);
        }
        return completerFor(request.url.host).future;
      });

      final snapshots = <LookupResult>[];
      final done = Completer<void>();
      final sub = IpGeoService.lookupStream(
        client: client,
        coalesceWindow: const Duration(milliseconds: 80),
      ).listen(snapshots.add, onDone: done.complete);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(snapshots, isEmpty);

      // Fail 1 provider first: no immediate valid emission yet
      completerFor('api.ip2location.io').complete(http.Response('err', 500));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(snapshots, isEmpty);

      // Complete 1st valid provider: must emit immediately without waiting for other 8!
      completerFor('ipwho.is').complete(
        http.Response(
          jsonEncode({
            'ip': '8.8.8.8',
            'success': true,
            'city': 'Mountain View',
            'region': 'California',
            'country': 'United States',
            'connection': {'asn': 15169, 'org': 'Google LLC'},
            'latitude': 37.3861,
            'longitude': -122.0839,
          }),
          200,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(snapshots.length, 1);
      expect(snapshots.first.isComplete, isFalse);
      expect(snapshots.first.completedProviders, 2);
      expect(snapshots.first.locationGroups.length, 1);
      expect(snapshots.first.locationGroups.first.providers.length, 1);

      // Resolve remaining 8 providers rapidly inside one burst
      final validHosts = [
        ('get.geojs.io', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country': 'United States', 'organization': 'AS15169 Google LLC', 'latitude': '37.3861', 'longitude': '-122.0839'}),
        ('ipapi.co', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country_name': 'United States', 'asn': 'AS15169', 'org': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('freeipapi.com', {'ipAddress': '8.8.8.8', 'cityName': 'Mountain View', 'regionName': 'California', 'countryName': 'United States', 'asn': '15169', 'asnOrganization': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('api.ip.sb', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country': 'United States', 'asn': 15169, 'asn_organization': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('ipinfo.io', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country': 'US', 'org': 'AS15169 Google LLC', 'loc': '37.3861,-122.0839'}),
        ('iplocate.io', {'ip': '8.8.8.8', 'city': 'Mountain View', 'subdivision': 'California', 'country': 'United States', 'asn': 'AS15169', 'org': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('api.ipquery.io', {'ip': '8.8.8.8', 'location': {'city': 'Mountain View', 'state': 'California', 'country': 'United States', 'latitude': 37.3861, 'longitude': -122.0839}, 'isp': {'asn': 'AS15169', 'org': 'Google LLC'}}),
        ('ip.guide', {'ip': '8.8.8.8', 'location': {'city': 'Mountain View', 'country': 'United States', 'latitude': 37.3861, 'longitude': -122.0839}, 'network': {'autonomous_system': {'asn': 15169, 'organization': 'Google LLC'}}}),
      ];
      for (final (host, body) in validHosts) {
        completerFor(host).complete(http.Response(jsonEncode(body), 200));
      }

      await done.future;
      await sub.cancel();

      expect(snapshots.last.isComplete, isTrue);
      expect(snapshots.last.completedProviders, 10);
      expect(snapshots.last.totalProviders, 10);
      expect(snapshots.last.locationGroups.first.providers.length, 9);
      expect(snapshots.last.failedProviders.length, 1);
    });

    testWidgets('streams progressive snapshots smoothly, shows header pill until complete, and auto-expands Unavailable when all fail', (tester) async {
      final controller = StreamController<LookupResult>();
      addTearDown(controller.close);

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupStreamFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) =>
              controller.stream,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);

      // Failed-only partial update keeps skeleton visible without empty-state flash
      controller.add(
        LookupResult(
          queriedTarget: 'My Public IP',
          estimates: [
            _estimate(providerName: 'IP2Location.io', error: 'Request timed out'),
          ],
          locationGroups: const [],
          failedProviders: [
            _estimate(providerName: 'IP2Location.io', error: 'Request timed out'),
          ],
          consensusSummary: 'Unavailable',
          detectedIp: '8.8.8.8',
          lookupSeq: 1,
          completedProviders: 1,
          totalProviders: 10,
          isComplete: false,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);

      // First valid provider leaves skeleton immediately and renders 2/10 pill + map
      final p1 = _estimate(
        providerName: 'GeoJS',
        ip: '8.8.8.8',
        city: 'Mountain View',
        region: 'California',
        country: 'United States',
        asn: 'AS15169',
        isp: 'Google LLC',
        latitude: 37.3861,
        longitude: -122.0839,
      );
      controller.add(
        LookupResult(
          queriedTarget: 'My Public IP',
          estimates: [p1],
          locationGroups: [
            LocationGroup(
              city: 'Mountain View',
              region: 'California',
              country: 'United States',
              displayLocation: 'Mountain View, California, United States',
              providers: [p1],
            ),
          ],
          failedProviders: [
            _estimate(providerName: 'IP2Location.io', error: 'Request timed out'),
          ],
          consensusSummary: 'Mountain View, California, United States (1/1 agree)',
          asnSummary: 'AS15169 · Google LLC',
          detectedIp: '8.8.8.8',
          lookupSeq: 1,
          completedProviders: 2,
          totalProviders: 10,
          isComplete: false,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const ValueKey('skeleton')), findsNothing);
      expect(find.text('2/10'), findsOneWidget);
      expect(find.text('Providers (1)'), findsOneWidget);
      expect(find.text('Unavailable (1)'), findsOneWidget);
      expect(find.text('Request timed out').hitTestable(), findsNothing);

      // Settled snapshot completes stream and removes progress pill
      final p2 = _estimate(
        providerName: 'ipinfo.io',
        ip: '8.8.8.8',
        city: 'Mountain View',
        region: 'California',
        country: 'United States',
        asn: 'AS15169',
        isp: 'Google LLC',
        latitude: 37.3900,
        longitude: -122.0812,
      );
      controller.add(
        LookupResult(
          queriedTarget: 'My Public IP',
          estimates: [p1, p2],
          locationGroups: [
            LocationGroup(
              city: 'Mountain View',
              region: 'California',
              country: 'United States',
              displayLocation: 'Mountain View, California, United States',
              providers: [p1, p2],
            ),
          ],
          failedProviders: [
            _estimate(providerName: 'IP2Location.io', error: 'Request timed out'),
          ],
          consensusSummary: 'Mountain View, California, United States (2/2 agree)',
          asnSummary: 'AS15169 · Google LLC',
          detectedIp: '8.8.8.8',
          lookupSeq: 1,
          completedProviders: 10,
          totalProviders: 10,
          isComplete: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Providers (2)'), findsOneWidget);
      expect(find.text('2/10'), findsNothing);
      expect(find.text('10/10'), findsNothing);
    });

    testWidgets('auto-expands Unavailable when streaming finishes with all providers failed', (tester) async {
      final controller = StreamController<LookupResult>();
      addTearDown(controller.close);

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupStreamFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) =>
              controller.stream,
        ),
      );
      await tester.pump();

      controller.add(
        LookupResult(
          queriedTarget: 'My Public IP',
          estimates: [
            _estimate(providerName: 'ipwho.is', error: 'Request timed out'),
          ],
          locationGroups: const [],
          failedProviders: [
            _estimate(providerName: 'ipwho.is', error: 'Request timed out'),
          ],
          consensusSummary: 'Unavailable',
          detectedIp: 'Unavailable',
          lookupSeq: 1,
          completedProviders: 10,
          totalProviders: 10,
          isComplete: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('skeleton')), findsNothing);
      expect(find.text('No geolocation coordinates available.'), findsOneWidget);
      expect(find.text('Unavailable (1)'), findsOneWidget);
      expect(find.text('Request timed out').hitTestable(), findsOneWidget);
    });
  });
}
