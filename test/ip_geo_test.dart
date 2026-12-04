import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ip_geo_triangulator/main.dart';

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
    test('accepts empty string, IPv4, IPv6, and IPv4-mapped IPv6', () {
      expect(IpGeoService.isValidIp(''), isTrue);
      expect(IpGeoService.isValidIp('8.8.8.8'), isTrue);
      expect(IpGeoService.isValidIp('1.1.1.1'), isTrue);
      expect(IpGeoService.isValidIp('2001:4860:4860::8888'), isTrue);
      expect(IpGeoService.isValidIp('::1'), isTrue);
      expect(IpGeoService.isValidIp('::ffff:8.8.8.8'), isTrue);
    });

    test('rejects invalid IP strings and hostnames', () {
      expect(IpGeoService.isValidIp('999.999.999.999'), isFalse);
      expect(IpGeoService.isValidIp('google.com'), isFalse);
      expect(IpGeoService.isValidIp('1.2.3'), isFalse);
      expect(IpGeoService.isValidIp('2001:::8888'), isFalse);
      expect(IpGeoService.isValidIp('8.8.8.8/24'), isFalse);
    });
  });

  group('LocationConsensus normalization and similarity', () {
    test('normalizes diacritics and abbreviations', () {
      expect(LocationConsensus.normalize('São Paulo'), 'sao paulo');
      expect(LocationConsensus.normalize('Saint-Louis'), 'st louis');
      expect(LocationConsensus.normalize('Mount View'), 'mt view');
      expect(LocationConsensus.normalizeCountry('SE'), 'sweden');
      expect(LocationConsensus.normalizeCountry('CH'), 'switzerland');
      expect(LocationConsensus.normalizeCountry('IT'), 'italy');
      expect(LocationConsensus.normalizeCountry('TW'), 'taiwan');
      expect(LocationConsensus.normalizeCountry('GB'), 'united kingdom');
      expect(LocationConsensus.normalizeRegion('WA', country: 'US'), 'washington');
      expect(LocationConsensus.normalizeRegion('NY', country: 'US'), 'new york');
      expect(LocationConsensus.normalizeRegion('DC', country: 'US'), 'district of columbia');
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
    test('merges ISO-2 country and state codes with full names when geographically close', () {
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

    test('reports tie, majority, and plurality accurately', () {
      final tieGroups = [
        LocationGroup(
          city: 'Ashburn',
          region: 'Virginia',
          country: 'United States',
          displayLocation: 'Ashburn, Virginia, United States',
          providers: [
            _estimate(providerName: 'A', latitude: 39.04, longitude: -77.48),
            _estimate(providerName: 'B', latitude: 39.04, longitude: -77.48),
          ],
        ),
        LocationGroup(
          city: 'New York',
          region: 'New York',
          country: 'United States',
          displayLocation: 'New York, New York, United States',
          providers: [
            _estimate(providerName: 'C', latitude: 40.71, longitude: -74.00),
            _estimate(providerName: 'D', latitude: 40.71, longitude: -74.00),
          ],
        ),
      ];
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

    test('summarizes majority ASN and most common owner name', () {
      final summary = IpGeoService.summarizeAsn([
        _estimate(asn: 'AS15169', isp: 'Google LLC'),
        _estimate(asn: 'AS15169', isp: 'Google LLC'),
        _estimate(asn: 'AS15169', isp: 'Google'),
        _estimate(asn: 'AS13335', isp: 'Cloudflare'),
      ]);
      expect(summary, 'AS15169 · Google LLC');
    });
  });

  group('Error message sanitization', () {
    test('strips URI details and exception prefixes from network errors', () {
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
    });
  });

  group('IpGeoService.lookup with MockClient', () {
    test('handles IPv6-only self lookup without duplication, extracts ASN/owner, and rejects (0,0)/placeholders', () async {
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
        if (url.contains('ipinfo.io')) {
          return http.Response(
            jsonEncode({
              'ip': '2001:db8::1',
              'city': 'Zurich',
              'region': 'Zurich',
              'country': 'CH',
              'org': 'AS15169 Google LLC',
              'loc': '47.3769,8.5417',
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
      expect(res.detectedIpv6, isNull); // Deduplicated when primary is already IPv6
      expect(res.locationGroups.length, 1);
      expect(res.locationGroups.first.providers.length, 2);
      expect(res.consensusSummary, 'Zurich, Zurich, Switzerland (2/2 agree)');
      expect(res.asnSummary, 'AS15169 · Google LLC');
      expect(
        res.locationGroups.first.providers.every(
          (e) => e.asn == 'AS15169' && e.isp == 'Google LLC',
        ),
        isTrue,
      );
      expect(
        res.failedProviders.any(
          (e) =>
              e.providerName == 'GeoJS' &&
              e.error == 'No valid coordinates returned',
        ),
        isTrue,
      );
    });
  });

  group('IpGeolocationApp widget smoke test', () {
    testWidgets('renders detected dual-stack IPs, ASN & Owner, preserves IPv4/IPv6 switching, and validates search input', (tester) async {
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
        failedProviders: const [],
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
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async {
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
      expect(find.text('AS2516 · KDDI CORPORATION'), findsWidgets);

      // Switch to IPv6 and verify IPv4 remains available to switch back
      await tester.tap(find.text('2001:db8::99'));
      await tester.pumpAndSettle();

      expect(find.text('Osaka, Osaka, Japan (1/1 agree)'), findsOneWidget);
      expect(find.text('203.0.113.5'), findsOneWidget);

      // Open search bar and test invalid IP error feedback
      await tester.tap(find.byTooltip('Lookup IP'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'not-an-ip');
      await tester.tap(find.text('Lookup'));
      await tester.pump();

      expect(
        find.text('Invalid IP format. Enter a valid IPv4 or IPv6 address.'),
        findsOneWidget,
      );
    });

    testWidgets('shows centered IPGeo splash screen on open and transitions to home', (tester) async {
      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: const Duration(milliseconds: 250),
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

    testWidgets('shows shimmering skeleton screen while loading and renders equal-width Local & Lookup buttons', (tester) async {
      final completer = Completer<LookupResult>();

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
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

      // Complete lookup and confirm skeleton disappears cleanly
      completer.complete(
        LookupResult(
          queriedTarget: 'My Public IP',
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
          lookupSeq: 1,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('skeleton')), findsNothing);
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
  });
}
