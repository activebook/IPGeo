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
import 'package:latlong2/latlong.dart';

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

void useSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void usePhoneSurface(WidgetTester tester) =>
    useSurface(tester, const Size(700, 600));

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
        const LocationGroup(
          city: '',
          region: '',
          country: '',
          displayLocation: 'Unknown',
          providers: [],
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
        'Ashburn, Virginia, United States (2/4 · tie)',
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
        'Tokyo, Tokyo, Japan (2/5 · weighted plurality)',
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
        if (url.contains('ip-api.com')) {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'query': '8.8.8.8',
              'city': 'Mountain View',
              'regionName': 'California',
              'country': 'United States',
              'as': 'AS15169 Google LLC',
              'org': 'Google LLC',
              'isp': 'Google LLC',
              'lat': 37.3861,
              'lon': -122.0839,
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
      final expectedCount = ProviderProfiles.active.length;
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
      expect(res.locationGroups.first.providers.length, expectedCount - 1);
      expect(res.failedProviders.length, 1);
      expect(res.failedProviders.first.providerName, 'IPQuery.io');
      expect(res.failedProviders.first.error, 'Rate limit exceeded');
      expect(
        res.consensusSummary,
        'Mountain View, California, United States (${expectedCount - 1}/${expectedCount - 1} agree)',
      );
      expect(res.asnSummary, 'AS15169 · Google LLC');

      // Every active geolocation provider must have received explicit 8.8.8.8 target
      final providerRequests = requestedUrls
          .where((u) => !u.contains('ipify.org'))
          .toList();
      expect(providerRequests.length, expectedCount);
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
      usePhoneSurface(tester);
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
      usePhoneSurface(tester);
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
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('splash')),
          matching: find.byType(AnimatedOpacity),
        ),
        findsNothing,
      );

      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('splash')), findsNothing);
      expect(find.text('IP Geolocation'), findsOneWidget);
      expect(find.text('1.1.1.1'), findsOneWidget);
    });

    testWidgets('shows shimmering skeleton screen, equal-width buttons, accordion toggle, and drops stale overlapping lookup', (tester) async {
      usePhoneSurface(tester);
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
      usePhoneSurface(tester);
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

      // Resolve remaining active providers rapidly inside one burst
      final validHosts = [
        ('get.geojs.io', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country': 'United States', 'organization': 'AS15169 Google LLC', 'latitude': '37.3861', 'longitude': '-122.0839'}),
        ('ipapi.co', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country_name': 'United States', 'asn': 'AS15169', 'org': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('freeipapi.com', {'ipAddress': '8.8.8.8', 'cityName': 'Mountain View', 'regionName': 'California', 'countryName': 'United States', 'asn': '15169', 'asnOrganization': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('api.ip.sb', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country': 'United States', 'asn': 15169, 'asn_organization': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('ipinfo.io', {'ip': '8.8.8.8', 'city': 'Mountain View', 'region': 'California', 'country': 'US', 'org': 'AS15169 Google LLC', 'loc': '37.3861,-122.0839'}),
        ('iplocate.io', {'ip': '8.8.8.8', 'city': 'Mountain View', 'subdivision': 'California', 'country': 'United States', 'asn': 'AS15169', 'org': 'Google LLC', 'latitude': 37.3861, 'longitude': -122.0839}),
        ('api.ipquery.io', {'ip': '8.8.8.8', 'location': {'city': 'Mountain View', 'state': 'California', 'country': 'United States', 'latitude': 37.3861, 'longitude': -122.0839}, 'isp': {'asn': 'AS15169', 'org': 'Google LLC'}}),
        ('ip.guide', {'ip': '8.8.8.8', 'location': {'city': 'Mountain View', 'country': 'United States', 'latitude': 37.3861, 'longitude': -122.0839}, 'network': {'autonomous_system': {'asn': 15169, 'organization': 'Google LLC'}}}),
        ('ip-api.com', {'status': 'success', 'query': '8.8.8.8', 'city': 'Mountain View', 'regionName': 'California', 'country': 'United States', 'as': 'AS15169 Google LLC', 'lat': 37.3861, 'lon': -122.0839}),
      ];
      for (final (host, body) in validHosts) {
        completerFor(host).complete(http.Response(jsonEncode(body), 200));
      }

      await done.future;
      await sub.cancel();

      final expectedTotal = ProviderProfiles.active.length;
      expect(snapshots.last.isComplete, isTrue);
      expect(snapshots.last.completedProviders, expectedTotal);
      expect(snapshots.last.totalProviders, expectedTotal);
      expect(snapshots.last.locationGroups.first.providers.length, expectedTotal - 1);
      expect(snapshots.last.failedProviders.length, 1);
    });

    testWidgets('streams progressive snapshots smoothly, shows header pill until complete, and auto-expands Unavailable when all fail', (tester) async {
      usePhoneSurface(tester);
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
      usePhoneSurface(tester);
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

  group('ProviderProfiles & trust-weighted consensus', () {
    tearDown(() {
      ProviderProfiles.debugOverridePlatformIsWeb = null;
    });

    test('exposes 10 Web providers without ip-api.com and 11 Android providers with ip-api.com', () {
      ProviderProfiles.debugOverridePlatformIsWeb = true;
      final web = ProviderProfiles.active;
      expect(web.length, 10);
      expect(web.any((p) => p.name == 'ip-api.com'), isFalse);

      ProviderProfiles.debugOverridePlatformIsWeb = false;
      final android = ProviderProfiles.active;
      expect(android.length, 11);
      expect(android.any((p) => p.name == 'ip-api.com'), isTrue);

      for (final highName in ['ip-api.com', 'IP.SB', 'GeoJS', 'ip.guide']) {
        expect(ProviderProfiles.weightOf(highName), 3.0);
        expect(ProviderProfiles.isHighTrust(highName), isTrue);
      }
      for (final stdName in ['ipwho.is', 'ipapi.co', 'FreeIPAPI', 'IPinfo.io']) {
        expect(ProviderProfiles.weightOf(stdName), 1.0);
        expect(ProviderProfiles.isHighTrust(stdName), isFalse);
      }
      expect(ProviderProfiles.weightOf('UnknownSource'), 1.0);
      expect(ProviderProfiles.isHighTrust('UnknownSource'), isFalse);
    });

    test('weights 4 high-trust Tokyo estimates over 5 standard Utah estimates and handles ties', () {
      final leasedEstimates = [
        for (final name in ['ip-api.com', 'IP.SB', 'GeoJS', 'ip.guide'])
          _estimate(
            providerName: name,
            ip: '108.165.201.139',
            city: 'Tokyo',
            region: 'Tokyo',
            country: 'Japan',
            asn: 'AS206264',
            isp: 'Amarutu Technology Ltd',
            latitude: 35.6762,
            longitude: 139.6503,
          ),
        for (final name in [
          'ipwho.is',
          'ipapi.co',
          'FreeIPAPI',
          'IPinfo.io',
          'IP2Location.io',
        ])
          _estimate(
            providerName: name,
            ip: '108.165.201.139',
            city: 'Orem',
            region: 'Utah',
            country: 'United States',
            asn: 'AS206264',
            isp: 'InterLIR',
            latitude: 40.2972,
            longitude: -111.6705,
          ),
      ];

      final groups = LocationConsensus.group(leasedEstimates);
      expect(groups.length, 2);
      expect(groups.first.displayLocation, 'Tokyo, Tokyo, Japan');
      expect(groups.first.totalWeight, 12.0);
      expect(groups[1].displayLocation, 'Orem, Utah, United States');
      expect(groups[1].totalWeight, 5.0);

      expect(
        LocationConsensus.summarize(groups, leasedEstimates.length),
        'Tokyo, Tokyo, Japan (4/9 · weighted majority)',
      );
      expect(
        IpGeoService.summarizeAsn(leasedEstimates),
        'AS206264 · Amarutu Technology Ltd',
      );
      expect(
        LocationConsensus.confidence(groups, verified: false),
        ConsensusConfidence.low,
      );
      expect(
        LocationConsensus.confidence(groups, verified: true),
        ConsensusConfidence.high,
      );

      // Equal total weight yields tie (1 high-trust = 3.0 vs 3 standard = 3.0)
      final tiedByWeight = LocationConsensus.group([
        _estimate(
          providerName: 'GeoJS',
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'Japan',
          latitude: 35.6762,
          longitude: 139.6503,
        ),
        for (final std in ['ipwho.is', 'ipapi.co', 'FreeIPAPI'])
          _estimate(
            providerName: std,
            city: 'Orem',
            region: 'Utah',
            country: 'United States',
            latitude: 40.2972,
            longitude: -111.6705,
          ),
      ]);
      expect(
        LocationConsensus.summarize(tiedByWeight, 4),
        'Orem, Utah, United States (3/4 · tie)',
      );

      // Ruled-out clusters always sort last while preserving single-cluster strings
      final afterVerdict = LocationConsensus.rank([
        groups[0].copyWith(
          verdict: ClusterVerdict.verified,
          evidence: const ProbeEvidence(
            city: 'Tokyo',
            country: 'JP',
            minRttMs: 7.7,
          ),
        ),
        groups[1].copyWith(verdict: ClusterVerdict.ruledOut),
      ]);
      expect(afterVerdict.first.displayLocation, 'Tokyo, Tokyo, Japan');
      expect(afterVerdict.last.displayLocation, 'Orem, Utah, United States');
      expect(
        LocationConsensus.summarize(afterVerdict, leasedEstimates.length),
        'Tokyo, Tokyo, Japan (4/9 · weighted majority)',
      );
    });
  });

  group('ip-api.com parser & Web platform gating', () {
    tearDown(() {
      ProviderProfiles.debugOverridePlatformIsWeb = null;
    });

    test('parses ip-api.com success, status=fail, and HTTP 429 cleanly', () async {
      ProviderProfiles.debugOverridePlatformIsWeb = false;
      final successClient = MockClient((req) async {
        if (req.url.host == 'ip-api.com') {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'country': 'Japan',
              'regionName': 'Tokyo',
              'city': 'Tokyo',
              'lat': 35.6895,
              'lon': 139.6917,
              'timezone': 'Asia/Tokyo',
              'isp': 'Ace Data Centers',
              'org': 'InterLIR LLC',
              'as': 'AS206264 Amarutu Technology Ltd',
              'query': '108.165.201.139',
            }),
            200,
          );
        }
        return http.Response('{"error":"disabled"}', 404);
      });

      final okRes = await IpGeoService.lookup(
        customIp: '108.165.201.139',
        client: successClient,
      );
      expect(okRes.estimates.length, 11);
      final ipApiEst = okRes.estimates.firstWhere(
        (e) => e.providerName == 'ip-api.com',
      );
      expect(ipApiEst.isSuccess, isTrue);
      expect(ipApiEst.city, 'Tokyo');
      expect(ipApiEst.region, 'Tokyo');
      expect(ipApiEst.country, 'Japan');
      expect(ipApiEst.asn, 'AS206264');
      expect(ipApiEst.isp, 'Amarutu Technology Ltd');

      final failPayloadClient = MockClient((req) async {
        if (req.url.host == 'ip-api.com') {
          return http.Response(
            jsonEncode({
              'status': 'fail',
              'message': 'reserved range',
              'query': '192.0.2.1',
            }),
            200,
          );
        }
        return http.Response('{"error":"disabled"}', 404);
      });
      final failRes = await IpGeoService.lookup(
        customIp: '192.0.2.1',
        client: failPayloadClient,
      );
      expect(
        failRes.failedProviders
            .firstWhere((e) => e.providerName == 'ip-api.com')
            .error,
        'reserved range',
      );

      final rateLimitedClient = MockClient((req) async {
        if (req.url.host == 'ip-api.com') {
          return http.Response('Too Many Requests', 429);
        }
        return http.Response('{"error":"disabled"}', 404);
      });
      final rlRes = await IpGeoService.lookup(
        customIp: '108.165.201.139',
        client: rateLimitedClient,
      );
      expect(
        rlRes.failedProviders
            .firstWhere((e) => e.providerName == 'ip-api.com')
            .error,
        'HTTP 429',
      );

      // Web omits ip-api.com completely (10 providers, never in Unavailable)
      ProviderProfiles.debugOverridePlatformIsWeb = true;
      final webRes = await IpGeoService.lookup(
        customIp: '108.165.201.139',
        client: rateLimitedClient,
      );
      expect(webRes.estimates.length, 10);
      expect(webRes.totalProviders, 10);
      expect(
        webRes.estimates.any((e) => e.providerName == 'ip-api.com'),
        isFalse,
      );
    });
  });

  group('LatencyVerifier via Globalping MockClient', () {
    final tokyoGroup = LocationGroup(
      city: 'Tokyo',
      region: 'Tokyo',
      country: 'Japan',
      displayLocation: 'Tokyo, Tokyo, Japan',
      providers: [
        _estimate(
          providerName: 'GeoJS',
          ip: '108.165.201.139',
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'Japan',
          latitude: 35.6762,
          longitude: 139.6503,
        ),
      ],
    );
    final utahGroup = LocationGroup(
      city: 'Orem',
      region: 'Utah',
      country: 'United States',
      displayLocation: 'Orem, Utah, United States',
      providers: [
        _estimate(
          providerName: 'IPinfo.io',
          ip: '108.165.201.139',
          city: 'Orem',
          region: 'Utah',
          country: 'United States',
          latitude: 40.2972,
          longitude: -111.6705,
        ),
      ],
    );

    test('(a) rules out impossible Utah cluster from 7.7 ms Tokyo probe and verifies Tokyo', () async {
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-ok'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-ok',
            'status': 'finished',
            'results': [
              {
                'probe': {
                  'city': 'Tokyo',
                  'country': 'JP',
                  'latitude': 35.68,
                  'longitude': 139.76,
                },
                'result': {
                  'status': 'finished',
                  'stats': {'min': 7.7, 'avg': 8.2, 'loss': 0},
                },
              },
              {
                'probe': {
                  'city': 'Ogden',
                  'country': 'US',
                  'latitude': 41.22,
                  'longitude': -111.97,
                },
                'result': {
                  'status': 'finished',
                  'stats': {'min': 158.0, 'avg': 160.0, 'loss': 0},
                },
              },
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(res.outcome, LatencyOutcome.verified);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(res.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
      expect(res.ruledOutCount, 1);
      expect(res.bestEvidence?.city, 'Tokyo');
      expect(res.bestEvidence?.minRttMs, 7.7);
    });

    test('(b) cascades through ICMP, TCP 443, TCP 80, and traceroute on 100% loss and returns inconclusive(pingBlocked: true)', () async {
      final postBodies = <Map<String, dynamic>>[];
      var seq = 0;

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          postBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          seq++;
          return http.Response(jsonEncode({'id': 'm-$seq'}), 202);
        }
        final isTrace = req.url.path.endsWith('m-4');
        return http.Response(
          jsonEncode({
            'id': 'm-$seq',
            'status': 'finished',
            'results': [
              {
                'probe': {
                  'city': 'Tokyo',
                  'country': 'JP',
                  'latitude': 35.68,
                  'longitude': 139.76,
                },
                'result': isTrace
                    ? {'status': 'finished', 'hops': <dynamic>[]}
                    : {
                        'status': 'finished',
                        'stats': {'min': null, 'avg': null, 'loss': 100},
                      },
              },
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(postBodies.length, 4);

      expect(postBodies[0]['type'], 'ping');
      expect(postBodies[0]['measurementOptions']['packets'], 3);
      expect(postBodies[0]['measurementOptions']['protocol'], isNull);
      expect((postBodies[0]['locations'] as List).length, 4);

      expect(postBodies[1]['type'], 'ping');
      expect(postBodies[1]['measurementOptions']['packets'], 2);
      expect(postBodies[1]['measurementOptions']['protocol'], 'TCP');
      expect(postBodies[1]['measurementOptions']['port'], 443);
      expect((postBodies[1]['locations'] as List).length, 2);

      expect(postBodies[2]['type'], 'ping');
      expect(postBodies[2]['measurementOptions']['packets'], 2);
      expect(postBodies[2]['measurementOptions']['protocol'], 'TCP');
      expect(postBodies[2]['measurementOptions']['port'], 80);
      expect((postBodies[2]['locations'] as List).length, 2);

      expect(postBodies[3]['type'], 'traceroute');
      expect(postBodies[3]['measurementOptions']['protocol'], 'ICMP');
      expect((postBodies[3]['locations'] as List).length, 2);

      expect(res.outcome, LatencyOutcome.inconclusive);
      expect(res.pingBlocked, isTrue);
      expect(res.ruledOutCount, 0);
      expect(res.probeMethod, isNull);
    });

    test('(c) detects anycast when far-apart clusters both reply under 10 ms without ruling either out', () async {
      final frankfurtGroup = LocationGroup(
        city: 'Frankfurt',
        region: 'Hesse',
        country: 'Germany',
        displayLocation: 'Frankfurt, Hesse, Germany',
        providers: [
          _estimate(
            providerName: 'IPinfo.io',
            city: 'Frankfurt',
            country: 'Germany',
            latitude: 50.1109,
            longitude: 8.6821,
          ),
        ],
      );

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-any'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-any',
            'status': 'finished',
            'results': [
              {
                'probe': {
                  'city': 'Tokyo',
                  'country': 'JP',
                  'latitude': 35.68,
                  'longitude': 139.76,
                },
                'result': {
                  'status': 'finished',
                  'stats': {'min': 2.1, 'avg': 2.4, 'loss': 0},
                },
              },
              {
                'probe': {
                  'city': 'Frankfurt',
                  'country': 'DE',
                  'latitude': 50.11,
                  'longitude': 8.68,
                },
                'result': {
                  'status': 'finished',
                  'stats': {'min': 3.4, 'avg': 3.8, 'loss': 0},
                },
              },
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('1.1.1.1', [tokyoGroup, frankfurtGroup]);

      expect(res.outcome, LatencyOutcome.anycast);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.anycast);
      expect(res.verdictsByGroupIndex[1], ClusterVerdict.anycast);
      expect(res.ruledOutCount, 0);
    });

    test('(d) maps HTTP 429 to rateLimited with X-RateLimit-Reset timestamp', () async {
      final fixedNow = DateTime.utc(2026, 12, 4, 10, 0, 0);
      final client = MockClient((req) async {
        return http.Response(
          '{"error":{"message":"Rate limit exceeded"}}',
          429,
          headers: {'x-ratelimit-reset': '1800'},
        );
      });

      final res = await LatencyVerifier(
        client: client,
        now: () => fixedNow,
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(res.outcome, LatencyOutcome.rateLimited);
      expect(res.rateLimitResetAt, fixedNow.add(const Duration(seconds: 1800)));
    });

    test('(e) uses finished partial probes when polling exceeds budget, and fails if none completed', () async {
      final partialClient = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-partial'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-partial',
            'status': 'in-progress',
            'results': [
              {
                'probe': {
                  'city': 'Tokyo',
                  'country': 'JP',
                  'latitude': 35.68,
                  'longitude': 139.76,
                },
                'result': {
                  'status': 'finished',
                  'stats': {'min': 7.7, 'avg': 8.0, 'loss': 0},
                },
              },
              {
                'probe': {
                  'city': 'Ogden',
                  'country': 'US',
                  'latitude': 41.22,
                  'longitude': -111.97,
                },
                'result': {'status': 'in-progress'},
              },
            ],
          }),
          200,
        );
      });

      final partialRes = await LatencyVerifier(
        client: partialClient,
        timeout: const Duration(milliseconds: 45),
        pollInterval: const Duration(milliseconds: 15),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(partialRes.outcome, LatencyOutcome.verified);
      expect(partialRes.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(partialRes.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);

      final emptyTimeoutClient = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-empty'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-empty',
            'status': 'in-progress',
            'results': [
              {
                'probe': {
                  'city': 'Tokyo',
                  'country': 'JP',
                  'latitude': 35.68,
                  'longitude': 139.76,
                },
                'result': {'status': 'in-progress'},
              },
            ],
          }),
          200,
        );
      });

      final emptyRes = await LatencyVerifier(
        client: emptyTimeoutClient,
        timeout: const Duration(milliseconds: 45),
        pollInterval: const Duration(milliseconds: 15),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(emptyRes.outcome, LatencyOutcome.failed);
    });

    test('(f) HTTP 422 triggers country-only retry and completes successfully', () async {
      final postPayloads = <List<dynamic>>[];
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final locs = body['locations'] as List<dynamic>;
          postPayloads.add(locs);
          if (postPayloads.length == 1) {
            return http.Response('{"error":{"type":"no_probes_found"}}', 422);
          }
          return http.Response(jsonEncode({'id': 'm-422-ok'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-422-ok',
            'status': 'finished',
            'results': [
              {
                'probe': {
                  'city': 'Tokyo',
                  'country': 'JP',
                  'latitude': 35.68,
                  'longitude': 139.76,
                },
                'result': {
                  'status': 'finished',
                  'stats': {'min': 6.5, 'avg': 7.0, 'loss': 0},
                },
              },
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(postPayloads.length, 2);
      expect(
        postPayloads[0].map((e) => (e as Map)['magic']),
        contains('Orem, United States'),
      );
      expect(
        postPayloads[1].map((e) => (e as Map)['magic']),
        ['Japan', 'United States'],
      );
      expect(res.outcome, LatencyOutcome.verified);
      expect(res.ruledOutCount, 1);
    });
  });

  group('Latency verification & trust UI widget tests', () {
    testWidgets('auto-verifies conflicting clusters, updates confidence/badges, collapses ruled-out map, and uses no CircularProgressIndicator', (tester) async {
      usePhoneSurface(tester);
      final verifyCompleter = Completer<LatencyVerification>();
      var verifyCalls = 0;
      var lookupCalls = 0;

      final tokyoEsts = [
        for (final name in ['IP.SB', 'GeoJS', 'ip.guide'])
          _estimate(
            providerName: name,
            ip: '108.165.201.139',
            city: 'Tokyo',
            region: 'Tokyo',
            country: 'Japan',
            asn: 'AS206264',
            isp: 'Amarutu Technology Ltd',
            latitude: 35.6762,
            longitude: 139.6503,
          ),
      ];
      final utahEsts = [
        for (final name in ['ipwho.is', 'ipapi.co', 'FreeIPAPI', 'IPinfo.io'])
          _estimate(
            providerName: name,
            ip: '108.165.201.139',
            city: 'Orem',
            region: 'Utah',
            country: 'United States',
            asn: 'AS206264',
            isp: 'InterLIR',
            latitude: 40.2972,
            longitude: -111.6705,
          ),
      ];

      final allEsts = [...tokyoEsts, ...utahEsts];
      final initialGroups = LocationConsensus.group(allEsts);
      final settled = LookupResult(
        queriedTarget: '108.165.201.139',
        estimates: allEsts,
        locationGroups: initialGroups,
        failedProviders: const [],
        consensusSummary:
            LocationConsensus.summarize(initialGroups, allEsts.length),
        asnSummary: IpGeoService.summarizeAsn(allEsts),
        detectedIp: '108.165.201.139',
        isCustomLookup: true,
        lookupSeq: 1,
      );

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async {
            lookupCalls++;
            return settled.copyWith(lookupSeq: lookupSeq);
          },
          latencyVerifyFn: (ip, groups) {
            verifyCalls++;
            return verifyCompleter.future;
          },
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(verifyCalls, 1);
      expect(find.text('Verifying by latency…'), findsOneWidget);
      expect(find.bySemanticsLabel('Confidence: low'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.bySemanticsLabel('High-trust source'), findsWidgets);

      verifyCompleter.complete(
        LatencyVerification(
          ip: '108.165.201.139',
          outcome: LatencyOutcome.verified,
          verdictsByGroupIndex: const {
            0: ClusterVerdict.verified,
            1: ClusterVerdict.ruledOut,
          },
          evidenceByGroupIndex: const {
            0: ProbeEvidence(
              city: 'Tokyo',
              country: 'JP',
              minRttMs: 7.7,
              distanceKm: 5,
            ),
            1: ProbeEvidence(
              city: 'Tokyo',
              country: 'JP',
              minRttMs: 7.7,
              distanceKm: 8700,
            ),
          },
          bestEvidence: const ProbeEvidence(
            city: 'Tokyo',
            country: 'JP',
            minRttMs: 7.7,
            distanceKm: 5,
          ),
          ruledOutCount: 1,
          measuredAt: DateTime.now(),
        ),
      );

      await tester.pumpAndSettle();

      expect(
        find.text('Verified · Tokyo probe 7.7 ms · 1 cluster ruled out'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Confidence: high'), findsOneWidget);
      expect(find.text('Verified · 7.7 ms'), findsOneWidget);
      expect(find.text('Ruled out'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      final cards = tester
          .widgetList<ClusterMapCard>(find.byType(ClusterMapCard))
          .toList();
      expect(cards.length, 2);
      expect(cards[0].group.displayLocation, 'Tokyo, Tokyo, Japan');
      expect(cards[1].group.displayLocation, 'Orem, Utah, United States');

      // Only the non-ruled-out Tokyo card shows its inline map; Utah stays collapsed
      expect(find.byType(FlutterMap), findsOneWidget);

      // Tapping the ruled-out card header expands its map on demand
      await tester.ensureVisible(find.text('Orem, Utah, United States'));
      await tester.tap(find.text('Orem, Utah, United States'));
      await tester.pumpAndSettle();
      expect(find.byType(FlutterMap), findsNWidgets(2));

      // Re-running lookup hits the 30-min cache without calling latencyVerifyFn again
      final refreshFinder = find.byTooltip('Refresh');
      await tester.ensureVisible(refreshFinder);
      await tester.pumpAndSettle();
      await tester.tap(refreshFinder);
      await tester.pumpAndSettle();
      expect(lookupCalls, 2);
      expect(verifyCalls, 1);
      expect(
        find.text('Verified · Tokyo probe 7.7 ms · 1 cluster ruled out'),
        findsOneWidget,
      );
    });

    testWidgets('hides latency footer when there is no conflict, and supports Retry on unavailable, Anycast, Inconclusive, and cancels stale verification on conflict lookups', (tester) async {
      usePhoneSurface(tester);
      final slowVerifyCompleter = Completer<LatencyVerification>();
      var callCount = 0;

      LookupResult makeSingleResult(String ip, int seq) {
        final est = _estimate(
          providerName: 'GeoJS',
          ip: ip,
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'Japan',
          asn: 'AS206264',
          isp: 'Amarutu Technology Ltd',
          latitude: 35.6762,
          longitude: 139.6503,
        );
        final groups = LocationConsensus.group([est]);
        return LookupResult(
          queriedTarget: ip,
          estimates: [est],
          locationGroups: groups,
          failedProviders: const [],
          consensusSummary: LocationConsensus.summarize(groups, 1),
          asnSummary: 'AS206264 · Amarutu Technology Ltd',
          detectedIp: ip,
          isCustomLookup: true,
          lookupSeq: seq,
        );
      }

      LookupResult makeConflictResult(String ip, int seq) {
        final ests = [
          _estimate(
            providerName: 'GeoJS',
            ip: ip,
            city: 'Tokyo',
            region: 'Tokyo',
            country: 'Japan',
            asn: 'AS206264',
            isp: 'Amarutu Technology Ltd',
            latitude: 35.6762,
            longitude: 139.6503,
          ),
          _estimate(
            providerName: 'ipwho.is',
            ip: ip,
            city: 'Orem',
            region: 'Utah',
            country: 'United States',
            asn: 'AS206264',
            isp: 'InterLIR',
            latitude: 40.2972,
            longitude: -111.6705,
          ),
        ];
        final groups = LocationConsensus.group(ests);
        return LookupResult(
          queriedTarget: ip,
          estimates: ests,
          locationGroups: groups,
          failedProviders: const [],
          consensusSummary: LocationConsensus.summarize(groups, ests.length),
          asnSummary: 'AS206264 · Amarutu Technology Ltd',
          detectedIp: ip,
          isCustomLookup: true,
          lookupSeq: seq,
        );
      }

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async {
            final ip = (customIp == null || customIp.isEmpty)
                ? '198.51.100.42'
                : customIp;
            if (ip == '198.51.100.42') {
              return makeSingleResult(ip, lookupSeq);
            }
            return makeConflictResult(ip, lookupSeq);
          },
          latencyVerifyFn: (ip, groups) {
            callCount++;
            if (ip == '108.165.201.139' && callCount == 1) {
              return slowVerifyCompleter.future;
            }
            if (ip == '1.1.1.1') {
              return Future.value(
                LatencyVerification(
                  ip: ip,
                  outcome: LatencyOutcome.anycast,
                  verdictsByGroupIndex: const {
                    0: ClusterVerdict.anycast,
                    1: ClusterVerdict.anycast,
                  },
                  bestEvidence: const ProbeEvidence(
                    city: 'Tokyo',
                    country: 'JP',
                    minRttMs: 2.0,
                  ),
                  ruledOutCount: 0,
                  measuredAt: DateTime.now(),
                ),
              );
            }
            if (ip == '9.9.9.9') {
              if (callCount == 3) {
                return Future.value(
                  LatencyVerification(
                    ip: ip,
                    outcome: LatencyOutcome.rateLimited,
                    verdictsByGroupIndex: const {},
                    ruledOutCount: 0,
                    measuredAt: DateTime.now(),
                  ),
                );
              }
              return Future.value(
                LatencyVerification(
                  ip: ip,
                  outcome: LatencyOutcome.verified,
                  verdictsByGroupIndex: const {
                    0: ClusterVerdict.verified,
                    1: ClusterVerdict.ruledOut,
                  },
                  bestEvidence: const ProbeEvidence(
                    city: 'Tokyo',
                    country: 'JP',
                    minRttMs: 6.4,
                  ),
                  ruledOutCount: 1,
                  measuredAt: DateTime.now(),
                ),
              );
            }
            return Future.value(
              LatencyVerification(
                ip: ip,
                outcome: LatencyOutcome.inconclusive,
                verdictsByGroupIndex: const {},
                ruledOutCount: 0,
                measuredAt: DateTime.now(),
                pingBlocked: true,
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // Single cluster settles cleanly with neither auto-trigger nor manual button
      expect(callCount, 0);
      expect(find.text('Verify by latency'), findsNothing);
      expect(find.byType(LatencyStatusRow), findsNothing);

      // Start a conflicting lookup (108.165.201.139) -> auto-verifies
      await tester.tap(find.byTooltip('Lookup IP'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.enterText(find.byType(TextField), '108.165.201.139');
      await tester.tap(find.text('Lookup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(callCount, 1);
      expect(find.text('Verifying by latency…'), findsOneWidget);

      // Start a new conflicting lookup (1.1.1.1) while first verification is still in flight
      await tester.enterText(find.byType(TextField), '1.1.1.1');
      await tester.tap(find.text('Lookup'));
      await tester.pumpAndSettle();

      // Late completion of stale verification must be ignored
      slowVerifyCompleter.complete(
        LatencyVerification(
          ip: '108.165.201.139',
          outcome: LatencyOutcome.verified,
          verdictsByGroupIndex: const {0: ClusterVerdict.verified},
          bestEvidence: const ProbeEvidence(
            city: 'Tokyo',
            country: 'JP',
            minRttMs: 7.7,
          ),
          ruledOutCount: 0,
          measuredAt: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(DetectedIpCard),
          matching: find.text('1.1.1.1'),
        ),
        findsOneWidget,
      );
      expect(find.text('Anycast · location varies by viewer'), findsOneWidget);

      // 9.9.9.9 -> rateLimited shows Retry button, and Retry re-runs verification cleanly
      await tester.enterText(find.byType(TextField), '9.9.9.9');
      await tester.tap(find.text('Lookup'));
      await tester.pumpAndSettle();
      expect(find.text('Latency check unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(
        find.text('Verified · Tokyo probe 6.4 ms · 1 cluster ruled out'),
        findsOneWidget,
      );

      // 8.8.4.4 -> pingBlocked inconclusive message
      await tester.enterText(find.byType(TextField), '8.8.4.4');
      await tester.tap(find.text('Lookup'));
      await tester.pumpAndSettle();
      expect(
        find.text('Latency check inconclusive (ping blocked)'),
        findsOneWidget,
      );
    });
  });

  group('Clustering v2: text-first grouping & majority pin', () {
    List<ProviderEstimate> phoenixEstimates() => [
          _estimate(
            providerName: 'ipwho.is',
            ip: '198.51.100.42',
            city: 'Phoenix',
            region: 'Arizona',
            country: 'United States',
            latitude: 33.4484,
            longitude: -112.0740,
          ),
          _estimate(
            providerName: 'ipapi.co',
            ip: '198.51.100.42',
            city: 'Phoenix',
            region: 'Arizona',
            country: 'United States',
            latitude: 33.4484,
            longitude: -112.0740,
          ),
          _estimate(
            providerName: 'IPLocate.io',
            ip: '198.51.100.42',
            city: 'Phoenix',
            region: 'Arizona',
            country: 'United States',
            latitude: 33.4484,
            longitude: -112.0740,
          ),
          _estimate(
            providerName: 'IPinfo.io',
            ip: '198.51.100.42',
            city: 'Phoenix',
            region: 'AZ',
            country: 'US',
            latitude: 33.4484,
            longitude: -112.0740,
          ),
          _estimate(
            providerName: 'IP.SB',
            ip: '198.51.100.42',
            city: 'Phoenix',
            region: 'Arizona',
            country: 'United States',
            latitude: 37.7510,
            longitude: -97.8220,
          ),
          _estimate(
            providerName: 'GeoJS',
            ip: '198.51.100.42',
            city: 'Phoenix',
            region: 'AZ',
            country: 'US',
            latitude: 37.7510,
            longitude: -97.8220,
          ),
          _estimate(
            providerName: 'ip.guide',
            ip: '198.51.100.42',
            city: 'Phoenix',
            region: null,
            country: 'United States',
            latitude: 37.7510,
            longitude: -97.8220,
          ),
        ];

    test('1. Phoenix fallback: merges all 7 matching names and sets majority pin in Phoenix', () {
      final groups = LocationConsensus.group(phoenixEstimates());
      expect(groups.length, 1);
      final phoenix = groups.first;
      expect(phoenix.providers.length, 7);
      expect(phoenix.pinMembers.length, 4);
      expect(
        LocationConsensus.distanceKm(
          phoenix.anchorLatLng!,
          const LatLng(33.4484, -112.0740),
        ),
        lessThan(1.0),
      );
      expect(
        LocationConsensus.summarize(groups, 7),
        'Phoenix, Arizona, United States (7/7 agree)',
      );
    });

    test('2. Count beats weight: 4 standard Phoenix pins outvote 3 high-trust Kansas outliers', () {
      final groups = LocationConsensus.group(phoenixEstimates());
      expect(groups.length, 1);
      final pin = groups.first.anchorLatLng!;
      expect(
        LocationConsensus.distanceKm(pin, const LatLng(33.4484, -112.0740)),
        lessThan(1.0),
      );
      expect(
        LocationConsensus.distanceKm(pin, const LatLng(37.7510, -97.8220)),
        greaterThan(1000.0),
      );
      expect(
        groups.first.pinMembers.map((p) => p.providerName).toSet(),
        {'ipwho.is', 'ipapi.co', 'IPLocate.io', 'IPinfo.io'},
      );
    });

    test('3. Unweighted pin tie-break uses coordinate precision and providerName, never trust weight', () {
      final tied = [
        _estimate(
          providerName: 'IP.SB',
          city: 'Phoenix',
          region: 'Arizona',
          country: 'United States',
          latitude: 37.7510,
          longitude: -97.8220,
        ),
        _estimate(
          providerName: 'GeoJS',
          city: 'Phoenix',
          region: 'Arizona',
          country: 'United States',
          latitude: 37.7510,
          longitude: -97.8220,
        ),
        _estimate(
          providerName: 'ipwho.is',
          city: 'Phoenix',
          region: 'Arizona',
          country: 'United States',
          latitude: 33.4484,
          longitude: -112.0740,
        ),
        _estimate(
          providerName: 'IPinfo.io',
          city: 'Phoenix',
          region: 'Arizona',
          country: 'United States',
          latitude: 33.4484,
          longitude: -112.0740,
        ),
      ];

      final groups = LocationConsensus.group(tied);
      expect(groups.length, 1);
      expect(
        LocationConsensus.distanceKm(
          groups.first.anchorLatLng!,
          const LatLng(33.4484, -112.0740),
        ),
        lessThan(1.0),
      );
      expect(
        groups.first.pinMembers.map((p) => p.providerName).toSet(),
        {'ipwho.is', 'IPinfo.io'},
      );

      // Direct majorityPin precision & lexicographical tie-break checks
      final precVote = LocationConsensus.majorityPin([
        _estimate(
          providerName: 'GeoJS',
          latitude: 38.0,
          longitude: -97.0,
        ),
        _estimate(
          providerName: 'ipwho.is',
          latitude: 37.7510,
          longitude: -97.8220,
        ),
      ]);
      expect(precVote.pin!.latitude, closeTo(37.7510, 1e-6));

      final lexVote = LocationConsensus.majorityPin([
        _estimate(
          providerName: 'ZedProvider',
          latitude: 33.4484,
          longitude: -112.0740,
        ),
        _estimate(
          providerName: 'AlphaProvider',
          latitude: 37.7510,
          longitude: -97.8220,
        ),
      ]);
      // Precision 7 (33.4484, -112.0740) beats 6, so tie precision first:
      expect(lexVote.pin!.latitude, closeTo(33.4484, 1e-6));

      final equalPrecLexVote = LocationConsensus.majorityPin([
        _estimate(
          providerName: 'ZedProvider',
          latitude: 40.123,
          longitude: -74.123,
        ),
        _estimate(
          providerName: 'AlphaProvider',
          latitude: 33.456,
          longitude: -112.456,
        ),
      ]);
      expect(equalPrecLexVote.pin!.latitude, closeTo(33.456, 1e-6));
    });

    test('4. Same city with different real regions stays split', () {
      final groups = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Portland',
          region: 'Oregon',
          country: 'US',
          latitude: 45.5152,
          longitude: -122.6784,
        ),
        _estimate(
          providerName: 'B',
          city: 'Portland',
          region: 'Maine',
          country: 'US',
          latitude: 43.6591,
          longitude: -70.2568,
        ),
      ]);
      expect(groups.length, 2);
    });

    test('5. Same city with different region naming merges and upgrades wrappers/aliases', () {
      // Wrapper safety & ISO-3166-2 country-scoped aliases
      expect(LocationConsensus.normalizeRegion('SAR'), 'sar');
      expect(LocationConsensus.normalizeRegion('Hong Kong SAR'), 'hong kong');
      expect(
        LocationConsensus.normalizeRegion('State of California'),
        'california',
      );
      expect(
        LocationConsensus.normalizeRegion('Guangdong Province'),
        'guangdong',
      );
      expect(
        LocationConsensus.normalizeRegion('Beijing Municipality'),
        'beijing',
      );
      expect(LocationConsensus.normalizeRegion('ON', country: 'Canada'), 'ontario');
      expect(
        LocationConsensus.normalizeRegion('NSW', country: 'Australia'),
        'new south wales',
      );
      expect(
        LocationConsensus.normalizeRegion('WA', country: 'AU'),
        'western australia',
      );
      expect(
        LocationConsensus.normalizeRegion('WA', country: 'US'),
        'washington',
      );
      expect(LocationConsensus.normalizeCity('Frankfurt am Main'), 'frankfurt');
      expect(LocationConsensus.normalizeCity('Taipei City'), 'taipei');
      expect(
        LocationConsensus.normalizeCity('Ciudad de México'),
        'mexico city',
      );
      expect(LocationConsensus.normalizeCity('CDMX'), 'mexico city');

      // textMatch safeguards
      expect(
        LocationConsensus.textMatch(
          const LocationGroup(
            city: '',
            region: '',
            country: '',
            displayLocation: 'Unknown',
            providers: [],
          ),
          _estimate(),
        ),
        TextMatch.none,
      );
      expect(
        LocationConsensus.textMatch(
          const LocationGroup(
            city: 'Austin',
            region: 'Texas',
            country: 'United States',
            displayLocation: 'Austin, Texas, United States',
            providers: [],
          ),
          _estimate(region: 'Texas', country: 'United States'),
        ),
        TextMatch.weak,
      );

      final london = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'London',
          region: 'England',
          country: 'UK',
          latitude: 51.5074,
          longitude: -0.1278,
        ),
        _estimate(
          providerName: 'B',
          city: 'London',
          region: 'Greater London',
          country: 'UK',
          latitude: 51.5072,
          longitude: -0.1276,
        ),
      ]);
      expect(london.length, 1);
      expect(london.first.providers.length, 2);

      final frankfurt = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Frankfurt am Main',
          region: 'Hesse',
          country: 'DE',
          latitude: 50.1109,
          longitude: 8.6821,
        ),
        _estimate(
          providerName: 'B',
          city: 'Frankfurt',
          region: 'Hessen',
          country: 'DE',
          latitude: 50.1155,
          longitude: 8.6842,
        ),
      ]);
      expect(frankfurt.length, 1);
      expect(frankfurt.first.providers.length, 2);

      // Phase 1 wrapper normalization merges even when coordinates differ
      final tokyoWrappers = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Tokyo',
          region: 'Tokyo Prefecture',
          country: 'JP',
          latitude: 35.6762,
          longitude: 139.6503,
        ),
        _estimate(
          providerName: 'B',
          city: 'Tokyo',
          region: 'Tokyo Metropolis',
          country: 'JP',
          latitude: 37.5,
          longitude: 141.5,
        ),
      ]);
      expect(tokyoWrappers.length, 1);
      expect(tokyoWrappers.first.providers.length, 2);

      final toronto = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Toronto',
          region: 'ON',
          country: 'CA',
          latitude: 43.6532,
          longitude: -79.3832,
        ),
        _estimate(
          providerName: 'B',
          city: 'Toronto',
          region: 'Ontario',
          country: 'Canada',
          latitude: 43.6510,
          longitude: -79.3470,
        ),
      ]);
      expect(toronto.length, 1);
      expect(toronto.first.region, 'Ontario');
      expect(toronto.first.country, 'Canada');

      final sydney = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Sydney',
          region: 'NSW',
          country: 'AU',
          latitude: -33.8688,
          longitude: 151.2093,
        ),
        _estimate(
          providerName: 'B',
          city: 'Sydney',
          region: 'New South Wales',
          country: 'Australia',
          latitude: -33.8650,
          longitude: 151.2094,
        ),
      ]);
      expect(sydney.length, 1);
      expect(sydney.first.region, 'New South Wales');
      expect(sydney.first.country, 'Australia');
    });

    test('6. Weak match merges region-less within 100 km or null-coords into heaviest', () {
      final closeWeak = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Springfield',
          region: 'Illinois',
          country: 'US',
          latitude: 39.7817,
          longitude: -89.6501,
        ),
        _estimate(
          providerName: 'B',
          city: 'Springfield',
          region: null,
          country: 'US',
          latitude: 39.8500,
          longitude: -89.6000,
        ),
      ]);
      expect(closeWeak.length, 1);
      expect(closeWeak.first.providers.length, 2);

      final nullCoordsWeak = LocationConsensus.group([
        _estimate(
          providerName: 'GeoJS',
          city: 'Springfield',
          region: 'Illinois',
          country: 'United States',
          latitude: 39.7817,
          longitude: -89.6501,
        ),
        _estimate(
          providerName: 'ipwho.is',
          city: 'Springfield',
          region: 'Missouri',
          country: 'United States',
          latitude: 37.2090,
          longitude: -93.2923,
        ),
        _estimate(
          providerName: 'ip.guide',
          city: 'Springfield',
          region: null,
          country: 'United States',
          latitude: null,
          longitude: null,
        ),
      ]);
      expect(nullCoordsWeak.length, 2);
      expect(
        nullCoordsWeak
            .firstWhere((g) => g.region == 'Illinois')
            .providers
            .length,
        2,
      );
      expect(
        nullCoordsWeak
            .firstWhere((g) => g.region == 'Missouri')
            .providers
            .length,
        1,
      );
    });

    test('7. District-to-city merge merges Shinjuku into Tokyo while keeping Yokohama separate', () {
      final groups = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Shinjuku',
          region: 'Tokyo',
          country: 'JP',
          latitude: 35.6938,
          longitude: 139.7034,
        ),
        _estimate(
          providerName: 'B',
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'Japan',
          latitude: 35.6895,
          longitude: 139.6917,
        ),
        _estimate(
          providerName: 'C',
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'JP',
          latitude: 35.6895,
          longitude: 139.6917,
        ),
        _estimate(
          providerName: 'D',
          city: 'Yokohama',
          region: 'Kanagawa',
          country: 'JP',
          latitude: 35.4437,
          longitude: 139.6380,
        ),
      ]);

      expect(groups.length, 2);
      expect(groups.first.displayLocation, 'Tokyo, Tokyo, Japan');
      expect(groups.first.providers.length, 3);
      expect(groups[1].displayLocation, 'Yokohama, Kanagawa, JP');

      // Consistent country-code upgrade when winner uses ISO-2 and loser has full name
      final upgraded = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Shinjuku',
          region: 'Tokyo',
          country: 'Japan',
          latitude: 35.6938,
          longitude: 139.7034,
        ),
        _estimate(
          providerName: 'B',
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'JP',
          latitude: 35.6895,
          longitude: 139.6917,
        ),
        _estimate(
          providerName: 'C',
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'JP',
          latitude: 35.6895,
          longitude: 139.6917,
        ),
      ]);
      expect(upgraded.length, 1);
      expect(upgraded.first.displayLocation, 'Tokyo, Tokyo, Japan');
      expect(upgraded.first.country, 'Japan');
    });

    test('8. Unambiguous coarse absorption absorbs only when unambiguous and marks isCoarse', () {
      // Single US city group absorbs country-only United States without shifting pin
      final singleCityPlusCoarse = LocationConsensus.group([
        _estimate(
          providerName: 'ipwho.is',
          city: 'Phoenix',
          region: 'AZ',
          country: 'US',
          latitude: 33.4484,
          longitude: -112.0740,
        ),
        _estimate(
          providerName: 'ip.guide',
          city: null,
          region: null,
          country: 'United States',
          latitude: 37.7510,
          longitude: -97.8220,
        ),
      ]);
      expect(singleCityPlusCoarse.length, 1);
      final absorbedGroup = singleCityPlusCoarse.first;
      expect(absorbedGroup.providers.length, 2);
      expect(absorbedGroup.pinMembers.length, 1);
      expect(
        absorbedGroup.providers
            .firstWhere((p) => p.providerName == 'ip.guide')
            .isCoarse,
        isTrue,
      );
      expect(
        absorbedGroup.providers
            .firstWhere((p) => p.providerName == 'ipwho.is')
            .isCoarse,
        isFalse,
      );
      expect(
        LocationConsensus.distanceKm(
          absorbedGroup.anchorLatLng!,
          const LatLng(33.4484, -112.0740),
        ),
        lessThan(1.0),
      );

      // Two competing US city groups -> far country-only stays in its own coarse group
      final competingCitiesPlusCoarse = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Phoenix',
          region: 'AZ',
          country: 'US',
          latitude: 33.4484,
          longitude: -112.0740,
        ),
        _estimate(
          providerName: 'B',
          city: 'Ashburn',
          region: 'VA',
          country: 'US',
          latitude: 39.0438,
          longitude: -77.4874,
        ),
        _estimate(
          providerName: 'C',
          city: null,
          region: null,
          country: 'United States',
          latitude: 37.7510,
          longitude: -97.8220,
        ),
      ]);
      expect(competingCitiesPlusCoarse.length, 3);
      final coarseOnly = competingCitiesPlusCoarse
          .firstWhere((g) => g.city.isEmpty && g.country == 'United States');
      expect(coarseOnly.providers.length, 1);
      expect(coarseOnly.providers.first.isCoarse, isTrue);

      // Region-specific coarse estimate absorbs into matching region even with competing cities,
      // and never falls back to a different region
      final competingWithRegions = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Phoenix',
          region: 'AZ',
          country: 'US',
          latitude: 33.4484,
          longitude: -112.0740,
        ),
        _estimate(
          providerName: 'B',
          city: 'Ashburn',
          region: 'VA',
          country: 'US',
          latitude: 39.0438,
          longitude: -77.4874,
        ),
        _estimate(
          providerName: 'C',
          city: null,
          region: 'Arizona',
          country: 'United States',
          latitude: 34.0489,
          longitude: -111.0937,
        ),
        _estimate(
          providerName: 'D',
          city: null,
          region: 'Texas',
          country: 'United States',
          latitude: 31.9686,
          longitude: -99.9018,
        ),
      ]);
      expect(competingWithRegions.length, 3);
      expect(
        competingWithRegions.firstWhere((g) => g.city == 'Phoenix').providers.length,
        2,
      );
      expect(
        competingWithRegions
            .firstWhere((g) => g.city.isEmpty && g.region == 'Texas')
            .providers
            .first
            .isCoarse,
        isTrue,
      );

      // Country-only Japan with no JP city group -> its own coarse group
      final japanOnly = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: null,
          region: null,
          country: 'Japan',
          latitude: 35.68,
          longitude: 139.76,
        ),
      ]);
      expect(japanOnly.length, 1);
      expect(japanOnly.first.displayLocation, 'Japan');
      expect(japanOnly.first.providers.first.isCoarse, isTrue);
      expect(japanOnly.first.pinMembers.length, 1);

      // Unnamed estimate attaches within 100 km, else own group
      final unnamed = LocationConsensus.group([
        _estimate(
          providerName: 'A',
          city: 'Phoenix',
          region: 'Arizona',
          country: 'United States',
          latitude: 33.4484,
          longitude: -112.0740,
        ),
        _estimate(
          providerName: 'B',
          city: null,
          region: null,
          country: null,
          latitude: 33.4600,
          longitude: -112.0800,
        ),
        _estimate(
          providerName: 'C',
          city: null,
          region: null,
          country: null,
          latitude: 40.7128,
          longitude: -74.0060,
        ),
      ]);
      expect(unnamed.length, 2);
      expect(
        unnamed.firstWhere((g) => g.city == 'Phoenix').providers.length,
        2,
      );
    });

    testWidgets('9. Widget renders 1 ClusterMapCard, 7 ProviderRows with no outlier hints, and 4 map markers', (tester) async {
      usePhoneSurface(tester);
      final ests = phoenixEstimates();
      final groups = LocationConsensus.group(ests);
      final settled = LookupResult(
        queriedTarget: '198.51.100.42',
        estimates: ests,
        locationGroups: groups,
        failedProviders: const [],
        consensusSummary: LocationConsensus.summarize(groups, ests.length),
        asnSummary: 'AS14315 · Test ASN',
        detectedIp: '198.51.100.42',
        isCustomLookup: true,
        lookupSeq: 1,
      );

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              settled.copyWith(lookupSeq: lookupSeq),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ClusterMapCard), findsOneWidget);
      expect(find.byType(ProviderRow), findsNWidgets(7));
      expect(find.text('Providers (7)'), findsOneWidget);
      expect(find.textContaining('outlier', findRichText: true), findsNothing);
      expect(find.textContaining('coarse', findRichText: true), findsNothing);
      expect(find.textContaining('fallback', findRichText: true), findsNothing);

      final inlineMarkerLayer = tester.widget<MarkerLayer>(
        find.descendant(
          of: find.byType(ClusterMapCard),
          matching: find.byType(MarkerLayer),
        ),
      );
      expect(inlineMarkerLayer.markers.length, 4);

      // Fullscreen map plots only the 4 pinMembers while its legend lists all 7 providers
      final fullScreenBtn = find.byTooltip('Open interactive map');
      await tester.ensureVisible(fullScreenBtn);
      await tester.tap(fullScreenBtn);
      await tester.pumpAndSettle();
      expect(find.byType(FullScreenMapPage), findsOneWidget);

      final fullScreenMarkers = tester.widget<MarkerLayer>(
        find.descendant(
          of: find.byType(FullScreenMapPage),
          matching: find.byType(MarkerLayer),
        ),
      );
      expect(fullScreenMarkers.markers.length, 4);
      expect(
        find.descendant(
          of: find.byType(FullScreenMapPage),
          matching: find.byType(Chip),
        ),
        findsNWidgets(7),
      );
    });

    test('10. Latency integration verifies merged Phoenix majority pin without ruling it out', () async {
      final groups = LocationConsensus.group(phoenixEstimates());
      expect(groups.length, 1);

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-phx'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-phx',
            'status': 'finished',
            'results': [
              {
                'probe': {
                  'city': 'Phoenix',
                  'country': 'US',
                  'latitude': 33.45,
                  'longitude': -112.07,
                },
                'result': {
                  'status': 'finished',
                  'stats': {'min': 8.9, 'avg': 9.4, 'loss': 0},
                },
              },
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('198.51.100.42', groups);

      expect(res.outcome, LatencyOutcome.verified);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(res.ruledOutCount, 0);
      expect(res.bestEvidence?.city, 'Phoenix');
      expect(res.bestEvidence?.minRttMs, 8.9);
    });
  });

  group('Latency Verification v2: 4-stage cascade & two-tier thresholds', () {
    final tokyoGroup = LocationGroup(
      city: 'Tokyo',
      region: 'Tokyo',
      country: 'Japan',
      displayLocation: 'Tokyo, Tokyo, Japan',
      providers: [
        _estimate(
          providerName: 'GeoJS',
          ip: '108.165.201.139',
          city: 'Tokyo',
          region: 'Tokyo',
          country: 'Japan',
          latitude: 35.6762,
          longitude: 139.6503,
        ),
      ],
    );
    final utahGroup = LocationGroup(
      city: 'Orem',
      region: 'Utah',
      country: 'United States',
      displayLocation: 'Orem, Utah, United States',
      providers: [
        _estimate(
          providerName: 'IPinfo.io',
          ip: '108.165.201.139',
          city: 'Orem',
          region: 'Utah',
          country: 'United States',
          latitude: 40.2972,
          longitude: -111.6705,
        ),
      ],
    );
    final frankfurtGroup = LocationGroup(
      city: 'Frankfurt',
      region: 'Hesse',
      country: 'Germany',
      displayLocation: 'Frankfurt, Hesse, Germany',
      providers: [
        _estimate(
          providerName: 'IP.SB',
          ip: '1.1.1.1',
          city: 'Frankfurt',
          region: 'Hesse',
          country: 'Germany',
          latitude: 50.1109,
          longitude: 8.6821,
        ),
      ],
    );
    final dallasGroup = LocationGroup(
      city: 'Dallas',
      region: 'Texas',
      country: 'United States',
      displayLocation: 'Dallas, Texas, United States',
      providers: [
        _estimate(
          providerName: 'GeoJS',
          ip: '198.51.100.50',
          city: 'Dallas',
          region: 'Texas',
          country: 'United States',
          latitude: 32.7767,
          longitude: -96.7970,
        ),
      ],
    );
    final nyGroup = LocationGroup(
      city: 'New York',
      region: 'New York',
      country: 'United States',
      displayLocation: 'New York, New York, United States',
      providers: [
        _estimate(
          providerName: 'ipwho.is',
          ip: '198.51.100.50',
          city: 'New York',
          region: 'New York',
          country: 'United States',
          latitude: 40.7128,
          longitude: -74.0060,
        ),
      ],
    );
    final austinGroup = LocationGroup(
      city: 'Austin',
      region: 'Texas',
      country: 'United States',
      displayLocation: 'Austin, Texas, United States',
      providers: [
        _estimate(
          providerName: 'ipapi.co',
          ip: '198.51.100.50',
          city: 'Austin',
          region: 'Texas',
          country: 'United States',
          latitude: 30.2672,
          longitude: -97.7431,
        ),
      ],
    );

    Map<String, dynamic> pingProbe(
      String city,
      String country,
      double lat,
      double lng, {
      double? minRtt,
      int loss = 0,
    }) {
      return {
        'probe': {
          'city': city,
          'country': country,
          'latitude': lat,
          'longitude': lng,
        },
        'result': {
          'status': 'finished',
          'stats': {'min': minRtt, 'avg': minRtt, 'loss': loss},
        },
      };
    }

    Map<String, dynamic> traceProbe(
      String city,
      String country,
      double lat,
      double lng,
      List<Map<String, dynamic>> hops,
    ) {
      return {
        'probe': {
          'city': city,
          'country': country,
          'latitude': lat,
          'longitude': lng,
        },
        'result': {
          'status': 'finished',
          'hops': hops,
        },
      };
    }

    test('1. Relaxed Tier 1 (30 ms) verifies 22.4 ms & detects anycast at 24/27 ms', () async {
      final verifiedClient = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-t1-v'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-t1-v',
            'status': 'finished',
            'results': [
              pingProbe('Tokyo', 'JP', 35.68, 139.76, minRtt: 22.4),
              pingProbe('Ogden', 'US', 41.22, -111.97, minRtt: 158.0),
            ],
          }),
          200,
        );
      });

      final verifiedRes = await LatencyVerifier(
        client: verifiedClient,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(verifiedRes.outcome, LatencyOutcome.verified);
      expect(verifiedRes.probeMethod, ProbeMethod.icmp);
      expect(verifiedRes.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(verifiedRes.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
      expect(verifiedRes.ruledOutCount, 1);
      expect(verifiedRes.bestEvidence?.minRttMs, 22.4);

      final anycastClient = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-t1-a'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-t1-a',
            'status': 'finished',
            'results': [
              pingProbe('Tokyo', 'JP', 35.68, 139.76, minRtt: 24.0),
              pingProbe('Frankfurt', 'DE', 50.11, 8.68, minRtt: 27.0),
            ],
          }),
          200,
        );
      });

      final anycastRes = await LatencyVerifier(
        client: anycastClient,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('1.1.1.1', [tokyoGroup, frankfurtGroup]);

      expect(anycastRes.outcome, LatencyOutcome.anycast);
      expect(anycastRes.probeMethod, ProbeMethod.icmp);
      expect(anycastRes.verdictsByGroupIndex[0], ClusterVerdict.anycast);
      expect(anycastRes.verdictsByGroupIndex[1], ClusterVerdict.anycast);
      expect(anycastRes.ruledOutCount, 0);
    });

    test('2. Cascade stops at Stage 2 (TCP 443) without calling TCP 80 or traceroute', () async {
      final postBodies = <Map<String, dynamic>>[];
      var seq = 0;

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          postBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          seq++;
          return http.Response(jsonEncode({'id': 'm-$seq'}), 202);
        }
        if (req.url.path.endsWith('m-1')) {
          return http.Response(
            jsonEncode({
              'id': 'm-1',
              'status': 'finished',
              'results': [
                pingProbe('Tokyo', 'JP', 35.68, 139.76, loss: 100),
                pingProbe('Ogden', 'US', 41.22, -111.97, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'm-2',
            'status': 'finished',
            'results': [
              pingProbe('Tokyo', 'JP', 35.68, 139.76, minRtt: 18.5),
              pingProbe('Ogden', 'US', 41.22, -111.97, minRtt: 158.0),
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(postBodies.length, 2);
      expect(postBodies[1]['type'], 'ping');
      expect(postBodies[1]['measurementOptions'], {
        'packets': 2,
        'protocol': 'TCP',
        'port': 443,
      });
      expect(
        (postBodies[1]['locations'] as List).map((e) => (e as Map)['magic']),
        ['Tokyo, Japan', 'Orem, United States'],
      );
      expect(res.outcome, LatencyOutcome.verified);
      expect(res.probeMethod, ProbeMethod.tcp443);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(res.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
      expect(res.ruledOutCount, 1);

      // Fallback Stage 2 also retries once with country-only locations on HTTP 422
      final retryPayloads = <List<dynamic>>[];
      var retrySeq = 0;
      final retryClient = MockClient((req) async {
        if (req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final locs = body['locations'] as List<dynamic>;
          retryPayloads.add(locs);
          retrySeq++;
          if (retrySeq == 2) {
            return http.Response('{"error":{"type":"no_probes_found"}}', 422);
          }
          return http.Response(jsonEncode({'id': 'r-$retrySeq'}), 202);
        }
        if (req.url.path.endsWith('r-1')) {
          return http.Response(
            jsonEncode({
              'id': 'r-1',
              'status': 'finished',
              'results': [
                pingProbe('Tokyo', 'JP', 35.68, 139.76, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'r-3',
            'status': 'finished',
            'results': [
              pingProbe('Tokyo', 'JP', 35.68, 139.76, minRtt: 18.5),
            ],
          }),
          200,
        );
      });

      final retryRes = await LatencyVerifier(
        client: retryClient,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(retryPayloads.length, 3);
      expect(
        retryPayloads[1].map((e) => (e as Map)['magic']),
        ['Tokyo, Japan', 'Orem, United States'],
      );
      expect(
        retryPayloads[2].map((e) => (e as Map)['magic']),
        ['Japan', 'United States'],
      );
      expect(retryRes.outcome, LatencyOutcome.verified);
      expect(retryRes.probeMethod, ProbeMethod.tcp443);
    });

    test('3. Cascade stops at Stage 3 (TCP 80) without calling traceroute', () async {
      final postBodies = <Map<String, dynamic>>[];
      var seq = 0;

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          postBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          seq++;
          return http.Response(jsonEncode({'id': 'm-$seq'}), 202);
        }
        if (req.url.path.endsWith('m-1') || req.url.path.endsWith('m-2')) {
          return http.Response(
            jsonEncode({
              'id': 'm-$seq',
              'status': 'finished',
              'results': [
                pingProbe('Tokyo', 'JP', 35.68, 139.76, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'm-3',
            'status': 'finished',
            'results': [
              pingProbe('Tokyo', 'JP', 35.68, 139.76, minRtt: 19.2),
              pingProbe('Ogden', 'US', 41.22, -111.97, minRtt: 158.0),
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(postBodies.length, 3);
      expect(postBodies[2]['type'], 'ping');
      expect(postBodies[2]['measurementOptions'], {
        'packets': 2,
        'protocol': 'TCP',
        'port': 80,
      });
      expect((postBodies[2]['locations'] as List).length, 2);
      expect(res.outcome, LatencyOutcome.verified);
      expect(res.probeMethod, ProbeMethod.tcp80);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(res.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
      expect(res.ruledOutCount, 1);
    });

    test('4. Cascade Stage 4 (traceroute direct reach) runs full Tier 1 verification', () async {
      final postBodies = <Map<String, dynamic>>[];
      var seq = 0;

      final client = MockClient((req) async {
        if (req.method == 'POST') {
          postBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          seq++;
          return http.Response(jsonEncode({'id': 'm-$seq'}), 202);
        }
        if (!req.url.path.endsWith('m-4')) {
          return http.Response(
            jsonEncode({
              'id': 'm-$seq',
              'status': 'finished',
              'results': [
                pingProbe('Tokyo', 'JP', 35.68, 139.76, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'm-4',
            'status': 'finished',
            'results': [
              traceProbe('Tokyo', 'JP', 35.68, 139.76, [
                {
                  'resolvedAddress': '10.0.0.1',
                  'timings': [
                    {'rtt': 0.8},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.1',
                  'timings': [
                    {'rtt': 3.2},
                  ],
                },
                {
                  'resolvedAddress': '203.0.113.5',
                  'timings': [
                    {'rtt': 9.1},
                  ],
                },
                {
                  'resolvedAddress': '108.165.201.139',
                  'timings': [
                    {'rtt': 16.0},
                    {'rtt': 14.5},
                  ],
                },
              ]),
              traceProbe('Ogden', 'US', 41.22, -111.97, [
                {
                  'resolvedAddress': '198.51.100.2',
                  'timings': [
                    {'rtt': 20.0},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.3',
                  'timings': [
                    {'rtt': 60.0},
                  ],
                },
                {
                  'resolvedAddress': '108.165.201.139',
                  'timings': [
                    {'rtt': 152.0},
                  ],
                },
              ]),
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('108.165.201.139', [tokyoGroup, utahGroup]);

      expect(postBodies.length, 4);
      expect(postBodies[3]['type'], 'traceroute');
      expect(postBodies[3]['measurementOptions'], {'protocol': 'ICMP'});
      expect(res.outcome, LatencyOutcome.verified);
      expect(res.probeMethod, ProbeMethod.traceroute);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(res.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
      expect(res.ruledOutCount, 1);
      expect(res.bestEvidence?.city, 'Tokyo');
      expect(res.bestEvidence?.minRttMs, 14.5);

      // Canonical IPv6 comparison via byte equality in traceroute
      var v6Seq = 0;
      final v6CascadeClient = MockClient((req) async {
        if (req.method == 'POST') {
          v6Seq++;
          return http.Response(jsonEncode({'id': 'v6-$v6Seq'}), 202);
        }
        if (v6Seq < 4) {
          return http.Response(
            jsonEncode({
              'id': 'v6-$v6Seq',
              'status': 'finished',
              'results': [
                pingProbe('Tokyo', 'JP', 35.68, 139.76, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'v6-4',
            'status': 'finished',
            'results': [
              traceProbe('Tokyo', 'JP', 35.68, 139.76, [
                {
                  'resolvedAddress': '2001:0db8:0000:0000:0000:0000:0000:0001',
                  'timings': [
                    {'rtt': 11.2},
                  ],
                },
              ]),
            ],
          }),
          200,
        );
      });
      final v6Res = await LatencyVerifier(
        client: v6CascadeClient,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('2001:db8::1', [tokyoGroup, utahGroup]);
      expect(v6Res.outcome, LatencyOutcome.verified);
      expect(v6Res.probeMethod, ProbeMethod.traceroute);
      expect(v6Res.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(v6Res.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
    });

    test('5. Cascade Stage 4 (traceroute incomplete border convergence) yields Tier 2 Likely, never Verified/Ruled out', () async {
      var seq = 0;
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          seq++;
          return http.Response(jsonEncode({'id': 'm-$seq'}), 202);
        }
        if (seq < 4) {
          return http.Response(
            jsonEncode({
              'id': 'm-$seq',
              'status': 'finished',
              'results': [
                pingProbe('Dallas', 'US', 32.78, -96.80, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'm-4',
            'status': 'finished',
            'results': [
              traceProbe('Dallas', 'US', 32.78, -96.80, [
                {
                  'resolvedAddress': '10.0.0.1',
                  'timings': [
                    {'rtt': 0.6},
                  ],
                },
                {
                  'resolvedAddress': '203.0.113.10',
                  'timings': [
                    {'rtt': 4.2},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.12',
                  'timings': [
                    {'rtt': 19.0},
                  ],
                },
              ]),
              traceProbe('New York', 'US', 40.71, -74.01, [
                {
                  'resolvedAddress': '10.0.0.2',
                  'timings': [
                    {'rtt': 0.9},
                  ],
                },
                {
                  'resolvedAddress': '203.0.113.20',
                  'timings': [
                    {'rtt': 35.0},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.45',
                  'timings': [
                    {'rtt': 162.0},
                  ],
                },
              ]),
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('198.51.100.99', [dallasGroup, nyGroup]);

      expect(res.outcome, LatencyOutcome.likely);
      expect(res.probeMethod, ProbeMethod.traceroute);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.likely);
      expect(res.verdictsByGroupIndex[1], ClusterVerdict.plausible);
      expect(res.ruledOutCount, 0);
      expect(res.bestEvidence?.city, 'Dallas');
      expect(res.bestEvidence?.minRttMs, 19.0);

      // IPv6 /48 border subnet convergence at hop 3 also yields Likely
      var v6Seq = 0;
      final v6BorderClient = MockClient((req) async {
        if (req.method == 'POST') {
          v6Seq++;
          return http.Response(jsonEncode({'id': 'v6b-$v6Seq'}), 202);
        }
        if (v6Seq < 4) {
          return http.Response(
            jsonEncode({
              'id': 'v6b-$v6Seq',
              'status': 'finished',
              'results': [
                pingProbe('Dallas', 'US', 32.78, -96.80, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'v6b-4',
            'status': 'finished',
            'results': [
              traceProbe('Dallas', 'US', 32.78, -96.80, [
                {
                  'resolvedAddress': '2001:4860:1::1',
                  'timings': [
                    {'rtt': 2.0},
                  ],
                },
                {
                  'resolvedAddress': '2001:4860:2::1',
                  'timings': [
                    {'rtt': 5.0},
                  ],
                },
                {
                  'resolvedAddress': '2001:db8:abcd:1::1',
                  'timings': [
                    {'rtt': 21.0},
                  ],
                },
              ]),
              traceProbe('New York', 'US', 40.71, -74.01, [
                {
                  'resolvedAddress': '2001:4860:3::1',
                  'timings': [
                    {'rtt': 12.0},
                  ],
                },
                {
                  'resolvedAddress': '2001:4860:4::1',
                  'timings': [
                    {'rtt': 40.0},
                  ],
                },
                {
                  'resolvedAddress': '2001:db8:abcd:2::2',
                  'timings': [
                    {'rtt': 150.0},
                  ],
                },
              ]),
            ],
          }),
          200,
        );
      });

      final v6BorderRes = await LatencyVerifier(
        client: v6BorderClient,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('2001:db8:ffff::1', [dallasGroup, nyGroup]);
      expect(v6BorderRes.outcome, LatencyOutcome.likely);
      expect(v6BorderRes.probeMethod, ProbeMethod.traceroute);
      expect(v6BorderRes.verdictsByGroupIndex[0], ClusterVerdict.likely);
      expect(v6BorderRes.verdictsByGroupIndex[1], ClusterVerdict.plausible);
      expect(v6BorderRes.ruledOutCount, 0);
    });

    test('6. Incomplete traceroute early-drop safety ignores hop <= 2 and private IPs', () async {
      MockClient traceFailClient(List<Map<String, dynamic>> traceResults) {
        var seq = 0;
        return MockClient((req) async {
          if (req.method == 'POST') {
            seq++;
            return http.Response(jsonEncode({'id': 'm-$seq'}), 202);
          }
          if (seq < 4) {
            return http.Response(
              jsonEncode({
                'id': 'm-$seq',
                'status': 'finished',
                'results': [
                  pingProbe('Dallas', 'US', 32.78, -96.80, loss: 100),
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'id': 'm-4',
              'status': 'finished',
              'results': traceResults,
            }),
            200,
          );
        });
      }

      // Stops at hop 2 public IP at 1.5 ms -> ignored
      final hop2Res = await LatencyVerifier(
        client: traceFailClient([
          traceProbe('Dallas', 'US', 32.78, -96.80, [
            {
              'resolvedAddress': '10.0.0.1',
              'timings': [
                {'rtt': 0.5},
              ],
            },
            {
              'resolvedAddress': '198.51.100.12',
              'timings': [
                {'rtt': 1.5},
              ],
            },
            {'resolvedAddress': null, 'timings': <dynamic>[]},
          ]),
          traceProbe('New York', 'US', 40.71, -74.01, [
            {
              'resolvedAddress': '10.0.0.2',
              'timings': [
                {'rtt': 0.7},
              ],
            },
            {
              'resolvedAddress': '198.51.100.45',
              'timings': [
                {'rtt': 45.0},
              ],
            },
          ]),
        ]),
        pollInterval: const Duration(milliseconds: 5),
      ).verify('198.51.100.99', [dallasGroup, nyGroup]);

      expect(hop2Res.outcome, LatencyOutcome.inconclusive);
      expect(hop2Res.pingBlocked, isTrue);
      expect(hop2Res.ruledOutCount, 0);

      // Private IP hops only (10.x / 192.168.x) at 1.5 ms -> ignored
      final privateRes = await LatencyVerifier(
        client: traceFailClient([
          traceProbe('Dallas', 'US', 32.78, -96.80, [
            {
              'resolvedAddress': '10.0.0.1',
              'timings': [
                {'rtt': 0.5},
              ],
            },
            {
              'resolvedAddress': '10.0.0.2',
              'timings': [
                {'rtt': 1.0},
              ],
            },
            {
              'resolvedAddress': '192.168.1.1',
              'timings': [
                {'rtt': 1.5},
              ],
            },
          ]),
        ]),
        pollInterval: const Duration(milliseconds: 5),
      ).verify('198.51.100.99', [dallasGroup, nyGroup]);

      expect(privateRes.outcome, LatencyOutcome.inconclusive);
      expect(privateRes.pingBlocked, isTrue);
      expect(privateRes.ruledOutCount, 0);

      // Hop 3 public IPs on different subnets (no /24 convergence and hop < 4) -> inconclusive
      final diffSubnetRes = await LatencyVerifier(
        client: traceFailClient([
          traceProbe('Dallas', 'US', 32.78, -96.80, [
            {
              'resolvedAddress': '10.0.0.1',
              'timings': [
                {'rtt': 0.5},
              ],
            },
            {
              'resolvedAddress': '203.0.113.10',
              'timings': [
                {'rtt': 4.0},
              ],
            },
            {
              'resolvedAddress': '198.51.100.12',
              'timings': [
                {'rtt': 19.0},
              ],
            },
          ]),
          traceProbe('New York', 'US', 40.71, -74.01, [
            {
              'resolvedAddress': '10.0.0.2',
              'timings': [
                {'rtt': 0.8},
              ],
            },
            {
              'resolvedAddress': '203.0.113.20',
              'timings': [
                {'rtt': 35.0},
              ],
            },
            {
              'resolvedAddress': '203.0.113.45',
              'timings': [
                {'rtt': 162.0},
              ],
            },
          ]),
        ]),
        pollInterval: const Duration(milliseconds: 5),
      ).verify('198.51.100.99', [dallasGroup, nyGroup]);

      expect(diffSubnetRes.outcome, LatencyOutcome.inconclusive);
      expect(diffSubnetRes.pingBlocked, isFalse);
      expect(diffSubnetRes.ruledOutCount, 0);
    });

    test('7. Tier 2 Likely with direct pings promotes Dallas (38 ms) over New York (88 ms) and inherits <= 500 km', () async {
      final client = MockClient((req) async {
        if (req.method == 'POST') {
          return http.Response(jsonEncode({'id': 'm-t2'}), 202);
        }
        return http.Response(
          jsonEncode({
            'id': 'm-t2',
            'status': 'finished',
            'results': [
              pingProbe('Dallas', 'US', 32.78, -96.80, minRtt: 38.0),
              pingProbe('New York', 'US', 40.71, -74.01, minRtt: 88.0),
            ],
          }),
          200,
        );
      });

      final res = await LatencyVerifier(
        client: client,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('198.51.100.50', [dallasGroup, nyGroup, austinGroup]);

      expect(res.outcome, LatencyOutcome.likely);
      expect(res.probeMethod, ProbeMethod.icmp);
      expect(res.verdictsByGroupIndex[0], ClusterVerdict.likely);
      expect(res.verdictsByGroupIndex[1], ClusterVerdict.plausible);
      expect(res.verdictsByGroupIndex[2], ClusterVerdict.likely);
      expect(res.ruledOutCount, 0);
      expect(res.bestEvidence?.city, 'Dallas');
      expect(res.bestEvidence?.minRttMs, 38.0);
    });

    test('8. Tier 2 rejection cases: >= 100 ms, ratio < 2x or margin < 20 ms, and < 2 local candidates', () async {
      Future<LatencyVerification> verifyPingPair(
        List<Map<String, dynamic>> probes,
      ) {
        final client = MockClient((req) async {
          if (req.method == 'POST') {
            return http.Response(jsonEncode({'id': 'm-rej'}), 202);
          }
          return http.Response(
            jsonEncode({
              'id': 'm-rej',
              'status': 'finished',
              'results': probes,
            }),
            200,
          );
        });
        return LatencyVerifier(
          client: client,
          pollInterval: const Duration(milliseconds: 5),
        ).verify('198.51.100.50', [dallasGroup, nyGroup]);
      }

      // (a) Both >= 100 ms (140 ms vs 290 ms) -> inconclusive
      final highRttRes = await verifyPingPair([
        pingProbe('Dallas', 'US', 32.78, -96.80, minRtt: 140.0),
        pingProbe('New York', 'US', 40.71, -74.01, minRtt: 290.0),
      ]);
      expect(highRttRes.outcome, LatencyOutcome.inconclusive);
      expect(highRttRes.pingBlocked, isFalse);

      // (b) Ratio < 2x or margin < 20 ms (32 ms vs 45 ms) -> inconclusive
      final closeRttRes = await verifyPingPair([
        pingProbe('Dallas', 'US', 32.78, -96.80, minRtt: 32.0),
        pingProbe('New York', 'US', 40.71, -74.01, minRtt: 45.0),
      ]);
      expect(closeRttRes.outcome, LatencyOutcome.inconclusive);
      expect(closeRttRes.pingBlocked, isFalse);

      // (b2) Margin < 20 ms even when ratio >= 2x (incomplete traceroute hop 4: 12 ms vs 28 ms)
      var seq = 0;
      final smallMarginClient = MockClient((req) async {
        if (req.method == 'POST') {
          seq++;
          return http.Response(jsonEncode({'id': 'm-$seq'}), 202);
        }
        if (seq < 4) {
          return http.Response(
            jsonEncode({
              'id': 'm-$seq',
              'status': 'finished',
              'results': [
                pingProbe('Dallas', 'US', 32.78, -96.80, loss: 100),
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 'm-4',
            'status': 'finished',
            'results': [
              traceProbe('Dallas', 'US', 32.78, -96.80, [
                {
                  'resolvedAddress': '10.0.0.1',
                  'timings': [
                    {'rtt': 0.5},
                  ],
                },
                {
                  'resolvedAddress': '203.0.113.10',
                  'timings': [
                    {'rtt': 3.0},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.1',
                  'timings': [
                    {'rtt': 7.0},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.12',
                  'timings': [
                    {'rtt': 12.0},
                  ],
                },
              ]),
              traceProbe('New York', 'US', 40.71, -74.01, [
                {
                  'resolvedAddress': '10.0.0.2',
                  'timings': [
                    {'rtt': 0.8},
                  ],
                },
                {
                  'resolvedAddress': '203.0.113.20',
                  'timings': [
                    {'rtt': 10.0},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.2',
                  'timings': [
                    {'rtt': 18.0},
                  ],
                },
                {
                  'resolvedAddress': '198.51.100.45',
                  'timings': [
                    {'rtt': 28.0},
                  ],
                },
              ]),
            ],
          }),
          200,
        );
      });
      final smallMarginRes = await LatencyVerifier(
        client: smallMarginClient,
        pollInterval: const Duration(milliseconds: 5),
      ).verify('198.51.100.99', [dallasGroup, nyGroup]);
      expect(smallMarginRes.outcome, LatencyOutcome.inconclusive);
      expect(smallMarginRes.pingBlocked, isFalse);

      // (c) Only 1 candidate has a local probe (<= 1,000 km) -> inconclusive
      final singleLocalRes = await verifyPingPair([
        pingProbe('Dallas', 'US', 32.78, -96.80, minRtt: 38.0),
        pingProbe('London', 'GB', 51.51, -0.13, minRtt: 150.0),
      ]);
      expect(singleLocalRes.outcome, LatencyOutcome.inconclusive);
      expect(singleLocalRes.pingBlocked, isFalse);
    });

    test('9. LocationConsensus.rank & confidence handle ClusterVerdict.likely', () {
      final verifiedLowWeight = LocationGroup(
        city: 'Austin',
        region: 'Texas',
        country: 'United States',
        displayLocation: 'Austin, Texas, United States',
        verdict: ClusterVerdict.verified,
        providers: [_estimate(providerName: 'ipwho.is', latitude: 30.27, longitude: -97.74)],
      );
      final likelyLowWeight = LocationGroup(
        city: 'Dallas',
        region: 'Texas',
        country: 'United States',
        displayLocation: 'Dallas, Texas, United States',
        verdict: ClusterVerdict.likely,
        providers: [_estimate(providerName: 'ipwho.is', latitude: 32.78, longitude: -96.80)],
      );
      final plausibleHighWeight = LocationGroup(
        city: 'New York',
        region: 'New York',
        country: 'United States',
        displayLocation: 'New York, New York, United States',
        verdict: ClusterVerdict.plausible,
        providers: [
          _estimate(providerName: 'GeoJS', latitude: 40.71, longitude: -74.01),
          _estimate(providerName: 'IP.SB', latitude: 40.71, longitude: -74.01),
        ],
      );
      final unknownHighWeight = LocationGroup(
        city: 'Chicago',
        region: 'Illinois',
        country: 'United States',
        displayLocation: 'Chicago, Illinois, United States',
        verdict: ClusterVerdict.unknown,
        providers: [
          _estimate(providerName: 'ip.guide', latitude: 41.88, longitude: -87.63),
        ],
      );
      final ruledOutHighWeight = LocationGroup(
        city: 'Miami',
        region: 'Florida',
        country: 'United States',
        displayLocation: 'Miami, Florida, United States',
        verdict: ClusterVerdict.ruledOut,
        providers: [
          _estimate(providerName: 'GeoJS', latitude: 25.76, longitude: -80.19),
          _estimate(providerName: 'IP.SB', latitude: 25.76, longitude: -80.19),
        ],
      );

      final ranked = LocationConsensus.rank([
        plausibleHighWeight,
        ruledOutHighWeight,
        likelyLowWeight,
        unknownHighWeight,
        verifiedLowWeight,
      ]);

      expect(
        ranked.map((g) => g.city).toList(),
        ['Austin', 'Dallas', 'New York', 'Chicago', 'Miami'],
      );

      expect(
        LocationConsensus.confidence(
          [likelyLowWeight, plausibleHighWeight],
          verified: false,
        ),
        ConsensusConfidence.medium,
      );
      expect(
        LocationConsensus.confidence(
          [unknownHighWeight, plausibleHighWeight],
          verified: false,
          likely: true,
        ),
        ConsensusConfidence.medium,
      );
      expect(
        LocationConsensus.confidence(
          [verifiedLowWeight, likelyLowWeight],
          verified: false,
        ),
        ConsensusConfidence.high,
      );
    });

    testWidgets('10. Widget Likely state renders status row, amber badge, medium confidence, promoted card, and expanded maps', (tester) async {
      usePhoneSurface(tester);
      final nyHighTrust = [
        for (final name in ['GeoJS', 'IP.SB'])
          _estimate(
            providerName: name,
            ip: '198.51.100.50',
            city: 'New York',
            region: 'New York',
            country: 'United States',
            asn: 'AS19999',
            isp: 'Regional Host',
            latitude: 40.7128,
            longitude: -74.0060,
          ),
      ];
      final dallasLowerWeight = [
        _estimate(
          providerName: 'ip.guide',
          ip: '198.51.100.50',
          city: 'Dallas',
          region: 'Texas',
          country: 'United States',
          asn: 'AS19999',
          isp: 'Regional Host',
          latitude: 32.7767,
          longitude: -96.7970,
        ),
      ];
      final allEsts = [...nyHighTrust, ...dallasLowerWeight];
      final initialGroups = LocationConsensus.group(allEsts);
      expect(initialGroups.first.city, 'New York');
      expect(initialGroups[1].city, 'Dallas');

      final settled = LookupResult(
        queriedTarget: '198.51.100.50',
        estimates: allEsts,
        locationGroups: initialGroups,
        failedProviders: const [],
        consensusSummary:
            LocationConsensus.summarize(initialGroups, allEsts.length),
        asnSummary: IpGeoService.summarizeAsn(allEsts),
        detectedIp: '198.51.100.50',
        isCustomLookup: true,
        lookupSeq: 1,
      );

      final verifyCompleter = Completer<LatencyVerification>();

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              settled.copyWith(lookupSeq: lookupSeq),
          latencyVerifyFn: (ip, groups) => verifyCompleter.future,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Verifying by latency…'), findsOneWidget);
      expect(find.bySemanticsLabel('Confidence: low'), findsOneWidget);

      verifyCompleter.complete(
        LatencyVerification(
          ip: '198.51.100.50',
          outcome: LatencyOutcome.likely,
          verdictsByGroupIndex: const {
            0: ClusterVerdict.plausible,
            1: ClusterVerdict.likely,
          },
          evidenceByGroupIndex: const {
            1: ProbeEvidence(
              city: 'Dallas',
              country: 'US',
              minRttMs: 38.0,
              distanceKm: 5,
            ),
          },
          bestEvidence: const ProbeEvidence(
            city: 'Dallas',
            country: 'US',
            minRttMs: 38.0,
            distanceKm: 5,
          ),
          ruledOutCount: 0,
          measuredAt: DateTime.now(),
          probeMethod: ProbeMethod.icmp,
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Likely · Dallas probe 38.0 ms'), findsOneWidget);
      expect(find.text('Likely · 38.0 ms'), findsOneWidget);
      expect(find.bySemanticsLabel('Confidence: medium'), findsOneWidget);

      final cards = tester
          .widgetList<ClusterMapCard>(find.byType(ClusterMapCard))
          .toList();
      expect(cards.length, 2);
      expect(cards[0].group.displayLocation, 'Dallas, Texas, United States');
      expect(
        cards[1].group.displayLocation,
        'New York, New York, United States',
      );

      // Both maps remain expanded at full opacity
      expect(find.byType(FlutterMap), findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final cardOpacity = tester.widget<AnimatedOpacity>(
          find
              .descendant(
                of: find.byType(ClusterMapCard).at(i),
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        );
        expect(cardOpacity.opacity, 1.0);
      }
    });
  });

  group('Responsive Layout (Compact, Medium, Expanded)', () {
    LookupResult makeResponsiveResult({
      int seq = 1,
      String detectedIp = '1.1.1.1',
      String? asnSummary = 'AS13335 · Cloudflare, Inc.',
      bool twoClusters = false,
      bool withFailed = true,
    }) {
      final sydneyEsts = [
        _estimate(
          providerName: 'ipwho.is',
          ip: detectedIp,
          city: 'Sydney',
          region: 'New South Wales',
          country: 'Australia',
          asn: 'AS13335',
          isp: 'Cloudflare, Inc.',
          latitude: -33.8688,
          longitude: 151.2093,
          latencyMs: 42,
        ),
        _estimate(
          providerName: 'GeoJS',
          ip: detectedIp,
          city: 'Sydney',
          region: 'New South Wales',
          country: 'Australia',
          asn: 'AS13335',
          isp: 'Cloudflare, Inc.',
          latitude: -33.8700,
          longitude: 151.2100,
          latencyMs: 55,
        ),
      ];
      final singaporeEsts = twoClusters
          ? [
              _estimate(
                providerName: 'ipapi.co',
                ip: detectedIp,
                city: 'Singapore',
                region: 'Singapore',
                country: 'Singapore',
                asn: 'AS13335',
                isp: 'Cloudflare, Inc.',
                latitude: 1.3521,
                longitude: 103.8198,
                latencyMs: 91,
              ),
            ]
          : const <ProviderEstimate>[];
      final allEsts = [...sydneyEsts, ...singaporeEsts];
      final groups = LocationConsensus.group(allEsts);
      return LookupResult(
        queriedTarget: detectedIp,
        estimates: allEsts,
        locationGroups: groups,
        failedProviders: withFailed
            ? [
                _estimate(
                  providerName: 'IP2Location.io',
                  error: 'Request timed out',
                  latencyMs: 5000,
                ),
              ]
            : const [],
        consensusSummary: LocationConsensus.summarize(groups, allEsts.length),
        asnSummary: asnSummary,
        detectedIp: detectedIp,
        isCustomLookup: true,
        lookupSeq: seq,
      );
    }

    test('1. layoutTierFor breakpoints and TierMetrics constants match spec', () {
      expect(layoutTierFor(const Size(360, 800)), LayoutTier.compact);
      expect(layoutTierFor(const Size(719, 900)), LayoutTier.compact);
      expect(layoutTierFor(const Size(720, 900)), LayoutTier.medium);
      expect(layoutTierFor(const Size(1099, 900)), LayoutTier.medium);
      expect(layoutTierFor(const Size(1400, 599)), LayoutTier.medium);
      expect(layoutTierFor(const Size(1100, 600)), LayoutTier.expanded);
      expect(layoutTierFor(const Size(1920, 1080)), LayoutTier.expanded);

      final compact = TierMetrics.of(LayoutTier.compact);
      expect(compact.maxWidth, 460);
      expect(compact.outerPadding, 16);
      expect(compact.singleMapHeight, 260);
      expect(compact.multiMapHeight, 200);
      expect(compact.mapHeightFor(1), 260);
      expect(compact.mapHeightFor(2), 200);
      expect(compact.mapHeightFor(0), 200);

      final medium = TierMetrics.of(LayoutTier.medium);
      expect(medium.maxWidth, 760);
      expect(medium.outerPadding, 20);
      expect(medium.singleMapHeight, 300);
      expect(medium.multiMapHeight, 220);

      final expanded = TierMetrics.of(LayoutTier.expanded);
      expect(expanded.maxWidth, 1280);
      expect(expanded.outerPadding, 24);
      expect(expanded.singleMapHeight, 380);
      expect(expanded.multiMapHeight, 280);
      expect(TierMetrics.sidePaneWidth, 400);
      expect(TierMetrics.paneGap, 24);
    });

    testWidgets('2. Compact geometry (412x915 and 700x600) preserves exact 460px single column and 260px map', (tester) async {
      useSurface(tester, const Size(412, 915));

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              makeResponsiveResult(seq: lookupSeq),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(SafeArea),
          matching: find.byWidgetPredicate(
            (w) => w is ConstrainedBox && w.constraints.maxWidth == 460.0,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(tester.getSize(find.byType(SingleChildScrollView)).width, 412.0);
      expect(tester.getSize(find.byType(FlutterMap)).height, 260.0);

      // Widening within Compact (< 720) caps column strictly at 460px
      tester.view.physicalSize = const Size(700, 600);
      await tester.pumpAndSettle();

      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(tester.getSize(find.byType(SingleChildScrollView)).width, 460.0);
      expect(tester.getSize(find.byType(FlutterMap)).height, 260.0);
    });

    testWidgets('3. Medium layout (900x1000) renders 760px column, 3:2 equal-height Geo & ASN tiles, full-width Geo without ASN, and 300/220px maps', (tester) async {
      useSurface(tester, const Size(900, 1000));
      late LookupResult currentResult;
      currentResult = makeResponsiveResult(seq: 1);

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              currentResult.copyWith(lookupSeq: lookupSeq),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SingleChildScrollView), findsOneWidget);
      final colRect = tester.getRect(find.byType(SingleChildScrollView));
      expect(colRect.width, 760.0);
      expect(colRect.left, 70.0);

      final ipRect = tester.getRect(find.byType(DetectedIpCard));
      expect(ipRect.width, 720.0);

      final geoFinder = find.ancestor(
        of: find.text('Geo Consensus'),
        matching: find.byType(StatTile),
      );
      final asnFinder = find.ancestor(
        of: find.text('ASN & Owner'),
        matching: find.byType(StatTile),
      );
      final geoRect = tester.getRect(geoFinder);
      final asnRect = tester.getRect(asnFinder);

      expect(geoRect.top, closeTo(asnRect.top, 0.1));
      expect(geoRect.height, closeTo(asnRect.height, 0.1));
      expect(geoRect.left, closeTo(ipRect.left, 0.1));
      expect(asnRect.right, closeTo(ipRect.right, 0.1));
      expect(asnRect.left - geoRect.right, closeTo(10.0, 0.1));
      expect(geoRect.width / asnRect.width, closeTo(1.5, 0.02));
      expect(tester.getSize(find.byType(FlutterMap)).height, 300.0);

      // Without ASN, Geo Consensus spans full 720px inner width
      currentResult = makeResponsiveResult(asnSummary: null);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(tester.getRect(geoFinder).width, 720.0);

      // Multiple clusters use 220px maps
      currentResult = makeResponsiveResult(twoClusters: true);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      final maps = find.byType(FlutterMap);
      expect(maps, findsNWidgets(2));
      expect(tester.getSize(maps.at(0)).height, 220.0);
      expect(tester.getSize(maps.at(1)).height, 220.0);
    });

    testWidgets('4. Expanded layout (1440x900) renders 1280px 2-pane dashboard, independent scroll, and 380/280px maps', (tester) async {
      useSurface(tester, const Size(1440, 900));
      late LookupResult nextResult;
      nextResult = makeResponsiveResult(seq: 1);

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              nextResult.copyWith(lookupSeq: lookupSeq),
          latencyVerifyFn: (ip, groups) async {
            return LatencyVerification(
              ip: ip,
              outcome: LatencyOutcome.verified,
              verdictsByGroupIndex: const {
                0: ClusterVerdict.verified,
                1: ClusterVerdict.ruledOut,
              },
              evidenceByGroupIndex: const {
                0: ProbeEvidence(
                  city: 'Sydney',
                  country: 'AU',
                  minRttMs: 6.4,
                  distanceKm: 5,
                ),
                1: ProbeEvidence(
                  city: 'Sydney',
                  country: 'AU',
                  minRttMs: 6.4,
                  distanceKm: 6300,
                ),
              },
              bestEvidence: const ProbeEvidence(
                city: 'Sydney',
                country: 'AU',
                minRttMs: 6.4,
                distanceKm: 5,
              ),
              ruledOutCount: 1,
              measuredAt: DateTime.now(),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // Container constrained to 1280px centered in 1440px viewport
      final containerFinder = find.descendant(
        of: find.byType(SafeArea),
        matching: find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.maxWidth == 1280.0,
        ),
      );
      expect(containerFinder, findsOneWidget);
      final containerRect = tester.getRect(containerFinder);
      expect(containerRect.width, 1280.0);
      expect(containerRect.left, 80.0);

      // Fixed header spans full 1232px inner width above both panes
      final titleRect = tester.getRect(find.text('IP Geolocation'));
      final searchBtnRect = tester.getRect(find.byTooltip('Lookup IP'));
      final ipRect = tester.getRect(find.byType(DetectedIpCard));
      expect(ipRect.width, TierMetrics.sidePaneWidth);
      expect(titleRect.left, lessThan(ipRect.right));
      expect(searchBtnRect.right, closeTo(containerRect.right - 24.0, 2.0));
      expect(titleRect.bottom, lessThanOrEqualTo(ipRect.top));

      // Geo Consensus, ASN, and Unavailable live in the 400px left pane
      final geoRect = tester.getRect(
        find.ancestor(
          of: find.text('Geo Consensus'),
          matching: find.byType(StatTile),
        ),
      );
      final asnRect = tester.getRect(
        find.ancestor(
          of: find.text('ASN & Owner'),
          matching: find.byType(StatTile),
        ),
      );
      final unavailRect = tester.getRect(find.text('Unavailable (1)'));
      expect(geoRect.width, 400.0);
      expect(asnRect.top, greaterThanOrEqualTo(geoRect.bottom));
      expect(unavailRect.right, lessThanOrEqualTo(ipRect.right));

      // Right pane holds ClusterMapCard filling remaining width (1232 - 400 - 24 = 808)
      final cardRect = tester.getRect(find.byType(ClusterMapCard));
      expect(cardRect.left, greaterThanOrEqualTo(ipRect.right + 23.9));
      expect(cardRect.width, closeTo(808.0, 0.5));
      expect(tester.getSize(find.byType(FlutterMap)).height, 380.0);

      // Two independently scrolled panes
      expect(find.byType(SingleChildScrollView), findsNWidgets(2));
      final insightPane = find.byKey(const PageStorageKey<String>('pane:insight'));
      final mapPane = find.byKey(const PageStorageKey<String>('pane:map'));
      expect(insightPane, findsOneWidget);
      expect(mapPane, findsOneWidget);

      // Search drawer opens in the left pane under the header
      await tester.tap(find.byTooltip('Lookup IP'));
      await tester.pumpAndSettle();
      final textFieldRect = tester.getRect(find.byType(TextField));
      expect(textFieldRect.right, lessThanOrEqualTo(ipRect.right));

      // Switch to conflicting two-cluster result: sorted verified-first, ruled-out collapsed, expanded card uses 280px map
      nextResult = makeResponsiveResult(twoClusters: true);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();

      final cards = tester
          .widgetList<ClusterMapCard>(find.byType(ClusterMapCard))
          .toList();
      expect(cards.length, 2);
      expect(cards[0].group.displayLocation, 'Sydney, New South Wales, Australia');
      expect(cards[0].group.verdict, ClusterVerdict.verified);
      expect(cards[1].group.displayLocation, 'Singapore, Singapore, Singapore');
      expect(cards[1].group.verdict, ClusterVerdict.ruledOut);
      // Only non-ruled-out cluster map is expanded (280px multi-cluster height)
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(tester.getSize(find.byType(FlutterMap)).height, 280.0);

      // Dragging the map pane vertically leaves left-pane DetectedIpCard untouched
      final ipTopBefore = tester.getRect(find.byType(DetectedIpCard)).top;
      await tester.drag(mapPane, const Offset(0, -180));
      await tester.pumpAndSettle();
      final ipTopAfter = tester.getRect(find.byType(DetectedIpCard)).top;
      expect(ipTopAfter, closeTo(ipTopBefore, 0.1));
    });

    testWidgets('5. Expanded height guard (1400x560) falls back to Medium single-column layout', (tester) async {
      useSurface(tester, const Size(1400, 560));

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              makeResponsiveResult(seq: lookupSeq),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(tester.getSize(find.byType(SingleChildScrollView)).width, 760.0);
    });

    testWidgets('6. Shimmer skeleton mirrors Compact, Medium, and Expanded geometries', (tester) async {
      useSurface(tester, const Size(412, 915));
      final completer = Completer<LookupResult>();

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) =>
              completer.future,
        ),
      );
      await tester.pump();

      var skeletons = tester
          .widgetList<SkeletonLoadingView>(find.byType(SkeletonLoadingView))
          .toList();
      expect(skeletons.length, 1);
      expect(skeletons.first.layout, SkeletonLayout.stacked);
      expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);

      // Medium skeleton
      tester.view.physicalSize = const Size(900, 1000);
      await tester.pump();
      skeletons = tester
          .widgetList<SkeletonLoadingView>(find.byType(SkeletonLoadingView))
          .toList();
      expect(skeletons.length, 1);
      expect(skeletons.first.layout, SkeletonLayout.mediumStacked);
      expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);

      // Expanded skeleton splits summaryOnly (left) and locationsOnly (right)
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pump();
      final summaryFinder = find.descendant(
        of: find.byKey(const PageStorageKey<String>('pane:insight')),
        matching: find.byType(SkeletonLoadingView),
      );
      final locFinder = find.descendant(
        of: find.byKey(const PageStorageKey<String>('pane:map')),
        matching: find.byType(SkeletonLoadingView),
      );
      expect(summaryFinder, findsOneWidget);
      expect(locFinder, findsOneWidget);
      expect(
        tester.widget<SkeletonLoadingView>(summaryFinder).layout,
        SkeletonLayout.summaryOnly,
      );
      expect(
        tester.widget<SkeletonLoadingView>(locFinder).layout,
        SkeletonLayout.locationsOnly,
      );
      expect(
        tester.getRect(locFinder).left,
        greaterThanOrEqualTo(tester.getRect(summaryFinder).right + 23.9),
      );
    });

    testWidgets('7. Live window resize preserves state without exceptions or duplicate lookups', (tester) async {
      useSurface(tester, const Size(412, 915));
      var lookupCalls = 0;

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async {
            lookupCalls++;
            return makeResponsiveResult(seq: lookupSeq);
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(lookupCalls, 1);
      expect(find.text('1.1.1.1'), findsOneWidget);

      for (final nextSize in const [
        Size(1440, 900),
        Size(900, 1000),
        Size(412, 915),
      ]) {
        tester.view.physicalSize = nextSize;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('1.1.1.1'), findsOneWidget);
        expect(
          find.text('Sydney, New South Wales, Australia (2/2 agree)'),
          findsOneWidget,
        );
        expect(lookupCalls, 1);
      }
    });

    testWidgets('8. Medium IntrinsicHeight renders every LatencyStatusRow state cleanly', (tester) async {
      useSurface(tester, const Size(900, 1000));
      var nextCompleter = Completer<LatencyVerification>();
      final twoClusters = makeResponsiveResult(twoClusters: true);

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              twoClusters.copyWith(lookupSeq: lookupSeq),
          latencyVerifyFn: (ip, groups) => nextCompleter.future,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Verifying by latency…'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 1) Resolve as rateLimited -> shows Retry button inside IntrinsicHeight
      nextCompleter.complete(
        LatencyVerification(
          ip: '1.1.1.1',
          outcome: LatencyOutcome.rateLimited,
          verdictsByGroupIndex: const {},
          ruledOutCount: 0,
          measuredAt: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Latency check unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      final geoFinder = find.ancestor(
        of: find.text('Geo Consensus'),
        matching: find.byType(StatTile),
      );
      final asnFinder = find.ancestor(
        of: find.text('ASN & Owner'),
        matching: find.byType(StatTile),
      );
      expect(
        tester.getRect(geoFinder).height,
        closeTo(tester.getRect(asnFinder).height, 0.1),
      );

      // 2) Tap Retry and resolve as Likely -> amber footer inside IntrinsicHeight
      nextCompleter = Completer<LatencyVerification>();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      nextCompleter.complete(
        LatencyVerification(
          ip: '1.1.1.1',
          outcome: LatencyOutcome.likely,
          verdictsByGroupIndex: const {
            0: ClusterVerdict.likely,
            1: ClusterVerdict.plausible,
          },
          bestEvidence: const ProbeEvidence(
            city: 'Sydney',
            country: 'AU',
            minRttMs: 38.0,
            distanceKm: 120,
          ),
          ruledOutCount: 0,
          measuredAt: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Likely · Sydney probe 38.0 ms'), findsOneWidget);
      expect(
        tester.getRect(geoFinder).height,
        closeTo(tester.getRect(asnFinder).height, 0.1),
      );
    });

    testWidgets('9. Edge-to-edge overlay style and vertical insets (Compact & Expanded)', (tester) async {
      expect(kLightSystemUiOverlayStyle.statusBarColor, const Color(0x00000000));
      expect(
        kLightSystemUiOverlayStyle.systemNavigationBarColor,
        const Color(0x00000000),
      );
      expect(
        kLightSystemUiOverlayStyle.systemNavigationBarDividerColor,
        const Color(0x00000000),
      );
      expect(kLightSystemUiOverlayStyle.systemStatusBarContrastEnforced, isFalse);
      expect(
        kLightSystemUiOverlayStyle.systemNavigationBarContrastEnforced,
        isFalse,
      );

      // Compact phone with notch status bar (44px) and gesture pill (28px)
      useSurface(tester, const Size(412, 915));
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 28);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 28);

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _MemoryTestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async =>
              makeResponsiveResult(seq: lookupSeq),
        ),
      );
      await tester.pumpAndSettle();

      final safeArea = tester.widget<SafeArea>(find.byType(SafeArea));
      expect(safeArea.top, isFalse);
      expect(safeArea.bottom, isFalse);
      expect(safeArea.left, isTrue);
      expect(safeArea.right, isTrue);

      final scrollFinder = find.byType(SingleChildScrollView);
      final scrollRect = tester.getRect(scrollFinder);
      expect(scrollRect.top, 0.0);
      expect(scrollRect.bottom, 915.0);

      final scrollWidget = tester.widget<SingleChildScrollView>(scrollFinder);
      expect(
        scrollWidget.padding,
        const EdgeInsets.fromLTRB(16, 16 + 44, 16, 16 + 28),
      );
      final refresh = tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
      expect(refresh.edgeOffset, 44.0);
      expect(tester.getRect(find.text('IP Geolocation')).top, greaterThanOrEqualTo(60.0));

      // Expanded viewport with vertical bars + landscape cutouts
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 20, left: 40, right: 40);
      tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 20, left: 40, right: 40);
      await tester.pumpAndSettle();

      final expandedContainer = find.descendant(
        of: find.byType(SafeArea),
        matching: find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.maxWidth == 1280.0,
        ),
      );
      final expRect = tester.getRect(expandedContainer);
      expect(expRect.left, greaterThanOrEqualTo(40.0));
      expect(expRect.right, lessThanOrEqualTo(1400.0));
      expect(tester.getRect(find.text('IP Geolocation')).top, greaterThanOrEqualTo(56.0));

      final insightScroll = tester.widget<SingleChildScrollView>(
        find.byKey(const PageStorageKey<String>('pane:insight')),
      );
      final mapScroll = tester.widget<SingleChildScrollView>(
        find.byKey(const PageStorageKey<String>('pane:map')),
      );
      expect(insightScroll.padding, const EdgeInsets.only(bottom: 44.0));
      expect(mapScroll.padding, const EdgeInsets.only(bottom: 44.0));
    });
  });
}


