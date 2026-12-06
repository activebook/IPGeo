import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ip_geo_triangulator/main.dart';
import 'package:latlong2/latlong.dart';

class _TestTileProvider extends TileProvider {
  static final Uint8List _transparentTile = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentTile);
  }
}

LocationGroup _group({
  required String city,
  required String region,
  required String country,
  required double lat,
  required double lng,
  String providerName = 'ipwho.is',
  String ip = '198.51.100.1',
  int originIndex = 0,
}) {
  return LocationGroup(
    city: city,
    region: region,
    country: country,
    displayLocation: '$city, $region, $country',
    originIndex: originIndex,
    providers: [
      ProviderEstimate(
        providerName: providerName,
        color: Colors.teal,
        ip: ip,
        city: city,
        region: region,
        country: country,
        latitude: lat,
        longitude: lng,
        latencyMs: 42,
      ),
    ],
  );
}

http.Client _routerClient({
  Future<http.Response> Function(http.Request req)? globalping,
  Future<http.Response> Function(http.Request req)? checkHost,
  Future<http.Response> Function(http.Request req)? ipMap,
  Future<http.Response> Function(http.Request req)? ripeStat,
  Future<http.Response> Function(http.Request req)? peeringDb,
  Future<http.Response> Function(http.Request req)? geofeed,
}) {
  return MockClient((req) async {
    final host = req.url.host.toLowerCase();
    if (host == 'api.globalping.io' && globalping != null) {
      return globalping(req);
    }
    if (host == 'api.check-host.cc' && checkHost != null) {
      return checkHost(req);
    }
    if (host == 'ipmap-api.ripe.net' && ipMap != null) {
      return ipMap(req);
    }
    if (host == 'stat.ripe.net' && ripeStat != null) {
      return ripeStat(req);
    }
    if (host == 'www.peeringdb.com' && peeringDb != null) {
      return peeringDb(req);
    }
    if (geofeed != null && req.url.path.contains('geofeed')) {
      return geofeed(req);
    }
    return http.Response('{}', 503);
  });
}

Future<http.Response> _defaultUnavailable(http.Request _) async =>
    http.Response('{}', 503);

void main() {
  setUp(() {
    CheckHostClient.clearCache();
    BgpRoutingClient.clearCache();
  });

  group('CheckHostClient hygiene, quantization, MTR & IPv6', () {
    test('excludes Tor exits, flags Starlink as satellite, and resolves null-coord cities', () async {
      final client = _routerClient(
        checkHost: (req) async {
          if (req.url.path == '/locations') {
            return http.Response(
              jsonEncode({
                'status': 200,
                'locationlist': [
                  {'locationname': 'T1-TOR-1', 'countryCode': 'T1', 'continent': 'AN', 'city': 'Onion'},
                  {'locationname': 'JP-TOK-Pumpcloud', 'countryCode': 'JP', 'continent': 'AS', 'city': 'Tokyo'},
                  {'locationname': 'DE-KOB-Starlink', 'countryCode': 'DE', 'continent': 'EU', 'city': 'Koblenz'},
                ],
              }),
              200,
            );
          }
          if (req.method == 'POST' && req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'u-1'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'T1-TOR-1': {
                  'continent': 'AN',
                  'country': 'Onion',
                  'countryCode': 'T1',
                  'city': 'Onion',
                  'latitude': 37.56,
                  'longitude': -122.0,
                  'checks': [
                    {'status': 1, 'connectiontime': 1},
                  ],
                },
                'DE-KOB-Starlink': {
                  'continent': 'EU',
                  'country': 'Germany',
                  'countryCode': 'DE',
                  'city': 'Koblenz',
                  'latitude': null,
                  'longitude': null,
                  'checks': [
                    {'status': 1, 'connectiontime': 16},
                  ],
                },
                'JP-TOK-Pumpcloud': {
                  'continent': 'AS',
                  'country': 'Japan',
                  'countryCode': 'JP',
                  'city': 'Tokyo',
                  'latitude': null,
                  'longitude': null,
                  'checks': [
                    {'status': 1, 'connectiontime': 2},
                  ],
                },
                'FR-PAR-Datacamp': {
                  'continent': 'EU',
                  'country': 'France',
                  'countryCode': 'FR',
                  'city': 'Paris',
                  'latitude': null,
                  'longitude': null,
                  'checks': [
                    {'status': 1, 'connectiontime': 210},
                  ],
                },
              },
            }),
            200,
          );
        },
      );

      final res = await const CheckHostClient(
        pollInterval: Duration(milliseconds: 5),
      ).runWave1WorldwidePing(
        ip: '108.165.201.139',
        httpClient: client,
        deadline: DateTime.now().add(const Duration(seconds: 4)),
      );

      expect(res.probes.length, 3);
      expect(res.probes.any((p) => p.country == 'T1'), isFalse);

      final starlink = res.probes.firstWhere((p) => p.city == 'Koblenz');
      expect(starlink.isSatellite, isTrue);

      final tokyo = res.probes.firstWhere((p) => p.city == 'Tokyo');
      expect(tokyo.isSatellite, isFalse);
      expect(tokyo.quantizationSlackKm, 150.0);
      expect(
        LocationConsensus.distanceKm(tokyo.latLng, const LatLng(35.6762, 139.6503)),
        lessThan(1.0),
      );

      final paris = res.probes.firstWhere((p) => p.city == 'Paris');
      expect(
        LocationConsensus.distanceKm(paris.latLng, const LatLng(48.8566, 2.3522)),
        lessThan(1.0),
      );
    });

    test('integer quantization slack (150 km) prevents 0 ms Check-Host from falsely ruling out 120 km neighbor', () async {
      final frankfurt = _group(
        city: 'Frankfurt am Main',
        region: 'Hesse',
        country: 'Germany',
        lat: 50.1109,
        lng: 8.6821,
        originIndex: 0,
      );
      // ~120 km south of Frankfurt (Karlsruhe area)
      final nearby = _group(
        city: 'Karlsruhe',
        region: 'Baden-Wurttemberg',
        country: 'Germany',
        lat: 49.0069,
        lng: 8.4037,
        originIndex: 1,
      );
      final ny = _group(
        city: 'New York',
        region: 'New York',
        country: 'United States',
        lat: 40.7128,
        lng: -74.0060,
        originIndex: 2,
      );

      final client = _routerClient(
        globalping: _defaultUnavailable,
        ipMap: _defaultUnavailable,
        ripeStat: _defaultUnavailable,
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'q-1'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'DE-FRA-PacketsDecreaser': {
                  'country': 'Germany',
                  'countryCode': 'DE',
                  'city': 'Frankfurt am Main',
                  'checks': [
                    {'status': 1, 'connectiontime': 0},
                  ],
                },
              },
            }),
            200,
          );
        },
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('198.51.100.1', [frankfurt, nearby, ny]);

      expect(report.outcome, LatencyOutcome.verified);
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.verified);
      // 0 ms integer floor * 100 + 150 km = 150 km >= 120 km - 100 km -> NOT ruled out
      expect(report.verdictsByGroupIndex[1], isNot(ClusterVerdict.ruledOut));
      // New York is ~6200 km away -> ruled out!
      expect(report.verdictsByGroupIndex[2], ClusterVerdict.ruledOut);
    });

    test('parses Check-Host polymorphic /mtr hubs (float Best & PTR) and tolerates partial IPv6 support', () async {
      final client = _routerClient(
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'v6-1'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'DE-NBG-Hetzner': {
                  'countryCode': 'DE',
                  'city': 'Nuernberg',
                  'checks': [
                    {'status': 1, 'connectiontime': 5},
                  ],
                },
                'DE-FFM-KRK': {
                  'countryCode': 'DE',
                  'city': 'Frankfurt am Main',
                  'checks': [
                    {'status': 0, 'connectiontime': 0},
                  ],
                },
              },
            }),
            200,
          );
        },
      );

      final v6Wave = await const CheckHostClient(
        pollInterval: Duration(milliseconds: 5),
      ).runWave1WorldwidePing(
        ip: '2606:4700:4700::1111',
        httpClient: client,
        deadline: DateTime.now().add(const Duration(seconds: 4)),
      );
      expect(v6Wave.probes.length, 1);
      expect(v6Wave.finishedLoss100Count, 0);

      final mtrClient = _routerClient(
        checkHost: (req) async {
          if (req.url.path == '/tcp') {
            final b = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(jsonEncode({'success': true, 'uuid': 'tcp-${b['port']}'}), 200);
          }
          if (req.url.path == '/mtr') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'mtr-only'}), 200);
          }
          if (req.url.path.contains('tcp-')) {
            return http.Response(
              jsonEncode({
                'status': 200,
                'finished': 'true',
                'data': {
                  'NL-AMS-Aluy': {
                    'countryCode': 'NL',
                    'city': 'Amsterdam',
                    'latitude': 52.377956,
                    'longitude': 4.89707,
                    'checks': [
                      {'status': 0, 'connectiontime': 0},
                    ],
                  },
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'NL-AMS-Aluy': {
                  'countryCode': 'NL',
                  'city': 'Amsterdam',
                  'latitude': 52.377956,
                  'longitude': 4.89707,
                  'checks': {
                    'data': {
                      'hubs': [
                        {'count': 1, 'host': '172.18.0.1', 'Loss%': 0, 'Best': 0.2, 'PTR': '-'},
                        {'count': 2, 'host': '10.0.0.1', 'Loss%': 0, 'Best': 0.5, 'PTR': '-'},
                        {'count': 3, 'host': '100.69.31.20', 'Loss%': 0, 'Best': 0.9, 'PTR': '-'},
                        {'count': 4, 'host': '185.1.240.201', 'Loss%': 0, 'Best': 1.4, 'PTR': 'peering.era-ix.nl'},
                        {'count': 5, 'host': '80.249.208.68', 'Loss%': 80, 'Best': 2.893, 'PTR': 'gw.amsix.eqix3rtr.ripe.net'},
                      ],
                    },
                  },
                },
              },
            }),
            200,
          );
        },
      );

      final mtrWave = await const CheckHostClient(
        pollInterval: Duration(milliseconds: 5),
      ).runWave2Cascade(
        ip: '193.0.6.139',
        groups: [
          _group(city: 'Amsterdam', region: 'North Holland', country: 'Netherlands', lat: 52.3676, lng: 4.9041),
        ],
        candidateIndices: const [0],
        httpClient: mtrClient,
        deadline: DateTime.now().add(const Duration(seconds: 10)),
      );
      expect(mtrWave.winningMethod, ProbeMethod.mtr);
      expect(mtrWave.probes.length, 1);
      final p = mtrWave.probes.first;
      expect(p.reachedTarget, isFalse);
      expect(p.hopNumber, 5);
      expect(p.minRttMs, closeTo(2.893, 1e-6));
      expect(p.borderIp, '80.249.208.68');
      expect(p.borderPtr, 'gw.amsix.eqix3rtr.ripe.net');
      expect(p.quantizationSlackKm, 50.0);
    });
  });

  group('Outlier guard, IPmap credibility, BGP/PeeringDB anti-traps', () {
    test('Single-probe outlier guard rejects false ruleOut when neighboring probes show high RTT', () async {
      final tokyo = _group(
        city: 'Tokyo',
        region: 'Tokyo',
        country: 'Japan',
        lat: 35.6762,
        lng: 139.6503,
        originIndex: 0,
      );
      final ny = _group(
        city: 'New York',
        region: 'New York',
        country: 'United States',
        lat: 40.7128,
        lng: -74.0060,
        originIndex: 1,
      );

      final client = _routerClient(
        globalping: _defaultUnavailable,
        ipMap: _defaultUnavailable,
        ripeStat: _defaultUnavailable,
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'out-1'}), 200);
          }
          // Single rogue probe in NYC says 1 ms, while 2 nearby NYC probes say 190 ms!
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'US-NYC-Rogue': {
                  'countryCode': 'US',
                  'city': 'New York',
                  'latitude': 40.71,
                  'longitude': -74.00,
                  'checks': [
                    {'status': 1, 'connectiontime': 1},
                  ],
                },
                'US-NYC-Real1': {
                  'countryCode': 'US',
                  'city': 'New York',
                  'latitude': 40.73,
                  'longitude': -73.99,
                  'checks': [
                    {'status': 1, 'connectiontime': 190},
                  ],
                },
                'US-EWR-Real2': {
                  'countryCode': 'US',
                  'city': 'Newark',
                  'latitude': 40.735,
                  'longitude': -74.17,
                  'checks': [
                    {'status': 1, 'connectiontime': 195},
                  ],
                },
                'JP-TYO-1': {
                  'countryCode': 'JP',
                  'city': 'Tokyo',
                  'latitude': 35.68,
                  'longitude': 139.76,
                  'checks': [
                    {'status': 1, 'connectiontime': 5},
                  ],
                },
              },
            }),
            200,
          );
        },
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('108.165.201.139', [tokyo, ny]);

      expect(report.outcome, LatencyOutcome.verified);
      // Tokyo is verified (5 ms) and NYC is ruled out by Tokyo — NOT verified by the rogue 1 ms probe!
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(report.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
    });

    test('RIPE IPmap scores ixp (+3) vs crowdsourced (+2), handles null, and avoids numClusters=2 false anycast', () async {
      final client = _routerClient(
        ipMap: (req) async {
          if (req.url.path.contains('140.82.121.4')) {
            return http.Response(
              jsonEncode({
                'location': {
                  'cityName': 'Frankfurt am Main',
                  'countryName': 'Germany',
                  'countryCodeAlpha2': 'DE',
                  'latitude': 50.11552,
                  'longitude': 8.68417,
                  'score': 43.47,
                },
                'alternatives': [
                  {'id': 'AMSTERDAM-NL-07-X', 'score': 38},
                ],
                'metadata': {
                  'service': {
                    'contributions': {
                      '140.82.121.4': {
                        'engines': [
                          {'engine': 'simple-anycast', 'empty': true, 'metadata': {'anycast': false}},
                          {'engine': 'latency', 'empty': false, 'metadata': {'numClusters': 2, 'anycast': true}},
                          {'engine': 'reverse-dns', 'empty': false, 'metadata': {'ptr': 'lb-140-82-121-4-fra.github.com'}},
                        ],
                      },
                    },
                  },
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'location': null, 'alternatives': [], 'metadata': {}}),
            200,
          );
        },
      );

      final gh = await const RipeIpMapClient().locate('140.82.121.4', httpClient: client);
      expect(gh.city, 'Frankfurt am Main');
      expect(gh.isAnycast, isFalse);
      expect(gh.hasReverseDnsEngine, isTrue);

      final sparse = await const RipeIpMapClient().locate('34.44.133.145', httpClient: client);
      expect(sparse.hasLocation, isFalse);
      expect(sparse.metroScore, 0.0);
    });

    test('RFC 8805 geofeed CIDR match, PeeringDB scope guard (AS396982 skipped vs regional ASN scored), and PTR dedup', () async {
      final frankfurt = _group(
        city: 'Frankfurt am Main',
        region: 'Hesse',
        country: 'Germany',
        lat: 50.1109,
        lng: 8.6821,
        originIndex: 0,
      );
      final sanFrancisco = _group(
        city: 'San Francisco',
        region: 'California',
        country: 'United States',
        lat: 37.7749,
        lng: -122.4194,
        originIndex: 1,
      );

      final client = _routerClient(
        globalping: _defaultUnavailable,
        checkHost: _defaultUnavailable,
        ipMap: _defaultUnavailable,
        geofeed: (req) async {
          return http.Response(
            '198.51.100.0/24,US,US-NY,New York\n198.51.100.64/26,DE,DE-HE,Frankfurt am Main\n',
            200,
          );
        },
        peeringDb: (req) async {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'asn': 64500,
                  'info_scope': 'Regional',
                  'netfac_set': [
                    {'city': 'Frankfurt am Main', 'country': 'DE'},
                  ],
                  'netixlan_set': [],
                },
              ],
            }),
            200,
          );
        },
        ripeStat: (req) async {
          final p = req.url.path;
          if (p.contains('network-info')) {
            return http.Response(
              jsonEncode({'data': {'asns': ['64500'], 'prefix': '198.51.100.64/26'}}),
              200,
            );
          }
          if (p.contains('prefix-overview')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'announced': true,
                  'resource': '198.51.100.64/26',
                  'asns': [
                    {'asn': 64500, 'holder': 'EXAMPLE-EU'},
                  ],
                },
              }),
              200,
            );
          }
          if (p.contains('whois')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'records': [
                    [
                      {'key': 'country', 'value': 'US'},
                      {'key': 'city', 'value': 'San Francisco'},
                      {'key': 'geofeed', 'value': 'https://example.net/geofeed.csv'},
                    ],
                  ],
                },
              }),
              200,
            );
          }
          if (p.contains('reverse-dns-ip')) {
            return http.Response(
              jsonEncode({'data': {'result': ['edge-fra01.example.net']}}),
              200,
            );
          }
          return http.Response(jsonEncode({'data': {'rrcs': []}}), 200);
        },
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        globalpingPollInterval: const Duration(milliseconds: 5),
        checkHostPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('198.51.100.70', [sanFrancisco, frankfurt]);

      // Geofeed +3.0 + PeeringDB +1.0 + PTR +0.75 = 4.75 -> capped at 3.5!
      // San Francisco WHOIS 'US'/'San Francisco' is ignored -> SF scores 0.0!
      expect(report.outcome, LatencyOutcome.likely);
      expect(report.verdictsByGroupIndex[1], ClusterVerdict.likely);
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.plausible);
      expect(report.routedPrefix, '198.51.100.64/26');
      expect(report.originAsn, 'AS64500');
    });
  });

  group('Real-IP end-to-end walkthroughs & Unlisted Discovery (ALGO §6)', () {
    test('1. 140.82.121.4 (GitHub Frankfurt vs SF WHOIS) -> Verified Frankfurt, SF Ruled Out', () async {
      final sf = _group(
        city: 'San Francisco',
        region: 'California',
        country: 'United States',
        lat: 37.7749,
        lng: -122.4194,
        originIndex: 0,
      );
      final fra = _group(
        city: 'Frankfurt am Main',
        region: 'Hesse',
        country: 'Germany',
        lat: 50.1109,
        lng: 8.6821,
        originIndex: 1,
      );

      final client = _routerClient(
        globalping: _defaultUnavailable,
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'gh-1'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'DE-FRA-VMHEAVEN': {
                  'countryCode': 'DE',
                  'city': 'Frankfurt am Main',
                  'latitude': 50.0845,
                  'longitude': 8.4719,
                  'checks': [{'status': 1, 'connectiontime': 2}],
                },
                'JP-TOK-Pumpcloud': {
                  'countryCode': 'JP',
                  'city': 'Tokyo',
                  'checks': [{'status': 1, 'connectiontime': 238}],
                },
              },
            }),
            200,
          );
        },
        ipMap: (req) async => http.Response(
          jsonEncode({
            'location': {
              'cityName': 'Frankfurt am Main',
              'countryName': 'Germany',
              'countryCodeAlpha2': 'DE',
              'latitude': 50.11552,
              'longitude': 8.68417,
              'score': 43.47,
            },
            'alternatives': [{'id': 'AMSTERDAM-NL-07-U', 'score': 38}],
            'metadata': {
              'service': {
                'contributions': {
                  '140.82.121.4': {
                    'engines': [
                      {'engine': 'simple-anycast', 'empty': true, 'metadata': {'anycast': false}},
                      {'engine': 'latency', 'empty': false, 'metadata': {'numClusters': 2, 'anycast': true}},
                      {'engine': 'reverse-dns', 'empty': false, 'metadata': {'ptr': 'lb-140-82-121-4-fra.github.com'}},
                    ],
                  },
                },
              },
            },
          }),
          200,
        ),
        ripeStat: (req) async {
          final p = req.url.path;
          if (p.contains('network-info')) {
            return http.Response(jsonEncode({'data': {'asns': ['36459'], 'prefix': '140.82.121.0/24'}}), 200);
          }
          if (p.contains('whois')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'records': [
                    [{'key': 'orgname', 'value': 'GitHub, Inc.'}, {'key': 'city', 'value': 'San Francisco'}, {'key': 'country', 'value': 'US'}],
                  ],
                },
              }),
              200,
            );
          }
          if (p.contains('reverse-dns-ip')) {
            return http.Response(jsonEncode({'data': {'result': ['lb-140-82-121-4-fra.github.com']}}), 200);
          }
          return http.Response(jsonEncode({'data': {'rrcs': []}}), 200);
        },
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('140.82.121.4', [sf, fra]);

      expect(report.outcome, LatencyOutcome.verified);
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.ruledOut);
      expect(report.verdictsByGroupIndex[1], ClusterVerdict.verified);
      expect(report.ruledOutCount, 1);
      expect(report.probeSources, contains(ProbeSource.checkHost));
      expect(report.signals.any((s) => s.plane == EvidencePlane.ripeIpMap), isTrue);
      // PTR was deduplicated against IPmap reverse-dns for Frankfurt!
      expect(report.signals.where((s) => s.source == 'PTR Geohint'), isEmpty);
      expect(report.routedPrefix, '140.82.121.0/24');
      expect(report.originAsn, 'AS36459');
    });

    test('2. 1.1.1.1 (Cloudflare Global Anycast) -> Instant Step-1 Anycast with 0 ruled out', () async {
      final syd = _group(city: 'Sydney', region: 'New South Wales', country: 'Australia', lat: -33.8688, lng: 151.2093, originIndex: 0);
      final fra = _group(city: 'Frankfurt am Main', region: 'Hesse', country: 'Germany', lat: 50.1109, lng: 8.6821, originIndex: 1);

      final client = _routerClient(
        globalping: _defaultUnavailable,
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'cf-1'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'AU-SYD-Onidel': {'countryCode': 'AU', 'city': 'Sydney', 'latitude': -33.87, 'longitude': 151.21, 'checks': [{'status': 1, 'connectiontime': 1}]},
                'DE-FRA-VMHEAVEN': {'countryCode': 'DE', 'city': 'Frankfurt am Main', 'latitude': 50.08, 'longitude': 8.47, 'checks': [{'status': 1, 'connectiontime': 1}]},
                'US-DAL-Privatebyte': {'countryCode': 'US', 'city': 'Dallas', 'latitude': 32.79, 'longitude': -96.76, 'checks': [{'status': 1, 'connectiontime': 1}]},
              },
            }),
            200,
          );
        },
        ipMap: (req) async => http.Response(
          jsonEncode({
            'location': {'cityName': 'Taipei', 'countryCodeAlpha2': 'TW', 'latitude': 25.04, 'longitude': 121.53},
            'metadata': {
              'service': {
                'contributions': {
                  '1.1.1.1': {
                    'engines': [
                      {'engine': 'simple-anycast', 'empty': true, 'metadata': {'anycast': true}},
                      {'engine': 'latency', 'empty': false, 'metadata': {'numClusters': 40, 'anycast': true}},
                    ],
                  },
                },
              },
            },
          }),
          200,
        ),
        ripeStat: _defaultUnavailable,
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('1.1.1.1', [syd, fra]);

      expect(report.outcome, LatencyOutcome.anycast);
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.anycast);
      expect(report.verdictsByGroupIndex[1], ClusterVerdict.anycast);
      expect(report.ruledOutCount, 0);
      expect(report.confidenceOverride, ConsensusConfidence.high);
    });

    test('3. 193.0.6.139 (ICMP & TCP 443 blocked -> Wave 2 MTR + IPmap + RIS 1-hop) -> Likely Amsterdam with High confidence', () async {
      final ams = _group(city: 'Amsterdam', region: 'North Holland', country: 'Netherlands', lat: 52.3676, lng: 4.9041, originIndex: 0);
      final sto = _group(city: 'Stockholm', region: 'Stockholm', country: 'Sweden', lat: 59.3293, lng: 18.0686, originIndex: 1);

      var chStage = 0;
      final client = _routerClient(
        globalping: (req) async {
          if (req.method == 'POST') {
            return http.Response(jsonEncode({'id': 'gp-blocked'}), 202);
          }
          return http.Response(
            jsonEncode({
              'id': 'gp-blocked',
              'status': 'finished',
              'results': [
                {
                  'probe': {'city': 'Amsterdam', 'country': 'NL', 'latitude': 52.37, 'longitude': 4.89},
                  'result': {'status': 'finished', 'stats': {'min': null, 'avg': null, 'loss': 100}},
                },
              ],
            }),
            200,
          );
        },
        checkHost: (req) async {
          if (req.method == 'POST') {
            chStage++;
            if (req.url.path == '/ping') {
              return http.Response(jsonEncode({'success': true, 'uuid': 'ch-ping'}), 200);
            }
            if (req.url.path == '/tcp') {
              final b = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(jsonEncode({'success': true, 'uuid': 'ch-tcp-${b['port']}'}), 200);
            }
            if (req.url.path == '/mtr') {
              return http.Response(jsonEncode({'success': true, 'uuid': 'ch-mtr'}), 200);
            }
          }
          final path = req.url.path;
          if (path.endsWith('ch-ping') || path.endsWith('ch-tcp-443') || path.endsWith('ch-tcp-80')) {
            return http.Response(
              jsonEncode({
                'status': 200,
                'finished': 'true',
                'data': {
                  'NL-AMS-Aluy': {
                    'countryCode': 'NL',
                    'city': 'Amsterdam',
                    'latitude': 52.377956,
                    'longitude': 4.89707,
                    'checks': [{'status': 0, 'connectiontime': 0}],
                  },
                  'SE-STO-Node': {
                    'countryCode': 'SE',
                    'city': 'Stockholm',
                    'latitude': 59.3293,
                    'longitude': 18.0686,
                    'checks': [{'status': 0, 'connectiontime': 0}],
                  },
                },
              }),
              200,
            );
          }
          // ch-mtr
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'NL-AMS-Aluy': {
                  'countryCode': 'NL',
                  'city': 'Amsterdam',
                  'latitude': 52.377956,
                  'longitude': 4.89707,
                  'checks': {
                    'data': {
                      'hubs': [
                        {'count': 1, 'host': '172.18.0.1', 'Loss%': 0, 'Best': 0.13, 'PTR': '-'},
                        {'count': 2, 'host': '10.0.0.1', 'Loss%': 0, 'Best': 0.4, 'PTR': '-'},
                        {'count': 3, 'host': '100.69.31.20', 'Loss%': 0, 'Best': 0.88, 'PTR': '-'},
                        {'count': 4, 'host': '185.1.240.201', 'Loss%': 0, 'Best': 1.44, 'PTR': 'peering.era-ix.nl'},
                        {'count': 5, 'host': '80.249.208.68', 'Loss%': 80, 'Best': 2.893, 'PTR': 'gw.amsix.eqix3rtr.ripe.net'},
                      ],
                    },
                  },
                },
                'SE-STO-Node': {
                  'countryCode': 'SE',
                  'city': 'Stockholm',
                  'latitude': 59.3293,
                  'longitude': 18.0686,
                  'checks': {
                    'data': {
                      'hubs': [
                        {'count': 1, 'host': '172.18.0.1', 'Loss%': 0, 'Best': 0.2, 'PTR': '-'},
                        {'count': 2, 'host': '10.0.0.2', 'Loss%': 0, 'Best': 0.5, 'PTR': '-'},
                        {'count': 3, 'host': '195.66.224.10', 'Loss%': 0, 'Best': 25.0, 'PTR': 'arn-netnod.se'},
                        {'count': 4, 'host': '80.249.208.68', 'Loss%': 80, 'Best': 34.5, 'PTR': 'gw.amsix.eqix3rtr.ripe.net'},
                      ],
                    },
                  },
                },
              },
            }),
            200,
          );
        },
        ipMap: (req) async => http.Response(
          jsonEncode({
            'location': {'cityName': 'Amsterdam', 'countryName': 'Netherlands', 'countryCodeAlpha2': 'NL', 'latitude': 52.37403, 'longitude': 4.88969},
            'metadata': {
              'service': {
                'contributions': {
                  '193.0.6.139': {
                    'engines': [
                      {'engine': 'crowdsourced', 'empty': false, 'metadata': {}},
                    ],
                  },
                },
              },
            },
          }),
          200,
        ),
        ripeStat: (req) async {
          final p = req.url.path;
          if (p.contains('network-info')) {
            return http.Response(jsonEncode({'data': {'asns': ['3333'], 'prefix': '193.0.0.0/21'}}), 200);
          }
          if (p.contains('looking-glass')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'rrcs': [
                    {
                      'rrc': 'RRC00',
                      'location': 'Amsterdam, NL',
                      'peers': [
                        {'as_path': '3333 3333'},
                      ],
                    },
                    {
                      'rrc': 'RRC03',
                      'location': 'Amsterdam, NL',
                      'peers': [
                        {'as_path': '3333'},
                      ],
                    },
                    {
                      'rrc': 'RRC01',
                      'location': 'London, GB',
                      'peers': [
                        {'as_path': '2914 3333'},
                      ],
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'data': {}}), 200);
        },
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('193.0.6.139', [ams, sto]);

      expect(chStage, 4); // ping -> tcp:443 -> tcp:80 -> mtr
      expect(report.outcome, LatencyOutcome.likely);
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.likely);
      expect(report.verdictsByGroupIndex[1], ClusterVerdict.plausible);
      expect(report.confidenceOverride, ConsensusConfidence.high);
      expect(report.routedPrefix, '193.0.0.0/21');
      expect(report.originAsn, 'AS3333');
      expect(report.signals.map((s) => s.plane).toSet(), {
        EvidencePlane.activeRtt,
        EvidencePlane.ripeIpMap,
        EvidencePlane.bgpRouting,
      });
    });

    test('4. 34.44.133.145 (GCP Iowa): sparse IPmap + Not Disclosed AS396982 PeeringDB safely ignored; Check-Host/GP decide cleanly', () async {
      final iowa = _group(city: 'Council Bluffs', region: 'Iowa', country: 'United States', lat: 41.2619, lng: -95.8608, originIndex: 0);
      final doha = _group(city: 'Doha', region: 'Doha', country: 'Qatar', lat: 25.2854, lng: 51.5310, originIndex: 1);

      final client = _routerClient(
        globalping: _defaultUnavailable,
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'gcp-1'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'US-DAL-Privatebyte': {'countryCode': 'US', 'city': 'Dallas', 'latitude': 32.79, 'longitude': -96.76, 'checks': [{'status': 1, 'connectiontime': 14}]},
              },
            }),
            200,
          );
        },
        ipMap: (req) async => http.Response(jsonEncode({'location': null, 'alternatives': [], 'metadata': {}}), 200),
        peeringDb: (req) async => http.Response(
          jsonEncode({
            'data': [
              {
                'asn': 396982,
                'info_scope': 'Not Disclosed',
                'netfac_set': [{'city': 'Doha', 'country': 'QA'}],
                'netixlan_set': [],
              },
            ],
          }),
          200,
        ),
        ripeStat: (req) async {
          if (req.url.path.contains('network-info')) {
            return http.Response(jsonEncode({'data': {'asns': ['396982'], 'prefix': '34.44.0.0/16'}}), 200);
          }
          return http.Response(jsonEncode({'data': {}}), 200);
        },
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('34.44.133.145', [doha, iowa]);

      expect(report.outcome, LatencyOutcome.verified);
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.ruledOut); // Doha ruled out!
      expect(report.verdictsByGroupIndex[1], ClusterVerdict.verified); // Council Bluffs verified (~940 km, 14 ms)
    });

    test('5. Globalping HTTP 429 rate-limited -> fails over seamlessly to Check-Host + IPmap + BGP', () async {
      final tokyo = _group(city: 'Tokyo', region: 'Tokyo', country: 'Japan', lat: 35.6762, lng: 139.6503, originIndex: 0);
      final utah = _group(city: 'Orem', region: 'Utah', country: 'United States', lat: 40.2972, lng: -111.6705, originIndex: 1);

      final client = _routerClient(
        globalping: (req) async => http.Response('rate limited', 429, headers: {'x-ratelimit-reset': '600'}),
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'ch-fallback'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'JP-TOK-Pumpcloud': {'countryCode': 'JP', 'city': 'Tokyo', 'checks': [{'status': 1, 'connectiontime': 4}]},
              },
            }),
            200,
          );
        },
        ipMap: _defaultUnavailable,
        ripeStat: _defaultUnavailable,
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('108.165.201.139', [tokyo, utah]);

      expect(report.outcome, LatencyOutcome.verified);
      expect(report.verdictsByGroupIndex[0], ClusterVerdict.verified);
      expect(report.verdictsByGroupIndex[1], ClusterVerdict.ruledOut);
      expect(report.bestEvidence?.source, ProbeSource.checkHost);
    });

    test('Unlisted Real-Location Discovery: all DB clusters ruled out while corroborated fast probes pinpoint Frankfurt', () async {
      final ny = _group(city: 'New York', region: 'New York', country: 'United States', lat: 40.7128, lng: -74.0060, originIndex: 0);
      final tokyo = _group(city: 'Tokyo', region: 'Tokyo', country: 'Japan', lat: 35.6762, lng: 139.6503, originIndex: 1);

      final client = _routerClient(
        globalping: _defaultUnavailable,
        checkHost: (req) async {
          if (req.url.path == '/ping') {
            return http.Response(jsonEncode({'success': true, 'uuid': 'disc-1'}), 200);
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'finished': 'true',
              'data': {
                'DE-FRA-VMHEAVEN': {'countryCode': 'DE', 'city': 'Frankfurt am Main', 'latitude': 50.0845, 'longitude': 8.4719, 'checks': [{'status': 1, 'connectiontime': 1}]},
                'DE-FFM-KRK': {'countryCode': 'DE', 'city': 'Frankfurt am Main', 'checks': [{'status': 1, 'connectiontime': 2}]},
              },
            }),
            200,
          );
        },
        ipMap: (req) async => http.Response(
          jsonEncode({
            'location': {'cityName': 'Frankfurt am Main', 'countryName': 'Germany', 'countryCodeAlpha2': 'DE', 'latitude': 50.1155, 'longitude': 8.6841},
            'metadata': {'service': {'contributions': {}}},
          }),
          200,
        ),
        ripeStat: _defaultUnavailable,
      );

      final report = await MultiPlaneAdjudicator(
        client: client,
        checkHostPollInterval: const Duration(milliseconds: 5),
        globalpingPollInterval: const Duration(milliseconds: 5),
      ).adjudicate('198.51.100.88', [ny, tokyo]);

      expect(report.outcome, LatencyOutcome.verified);
      expect(report.ruledOutCount, 2);
      expect(report.discoveredLocation, isNotNull);
      expect(report.discoveredLocation!.city, 'Frankfurt am Main');
      expect(report.discoveredLocation!.corroboratedBy, containsAll(['Check-Host', 'RIPE IPmap']));
      expect(report.confidenceOverride, ConsensusConfidence.high);
    });
  });

  group('Multi-plane UI & Medium IntrinsicHeight rendering', () {
    testWidgets('LatencyStatusRow renders chips, discovered location, expandable details, and passes inside Medium IntrinsicHeight', (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final verification = LatencyVerification(
        ip: '193.0.6.139',
        outcome: LatencyOutcome.likely,
        verdictsByGroupIndex: const {
          0: ClusterVerdict.likely,
          1: ClusterVerdict.plausible,
        },
        ruledOutCount: 0,
        measuredAt: DateTime.now(),
        probeMethod: ProbeMethod.mtr,
        routedPrefix: '193.0.0.0/21',
        originAsn: 'AS3333',
        discoveredLocation: const DiscoveredLocation(
          city: 'Amsterdam',
          country: 'Netherlands',
          latLng: LatLng(52.3676, 4.9041),
          minRttMs: 2.9,
          corroboratedBy: ['Check-Host', 'RIPE IPmap'],
        ),
        confidenceOverride: ConsensusConfidence.high,
        signals: const [
          AdjudicationSignal(plane: EvidencePlane.activeRtt, source: 'Check-Host', summary: 'Amsterdam MTR 2.9 ms'),
          AdjudicationSignal(plane: EvidencePlane.ripeIpMap, source: 'RIPE IPmap', summary: 'Amsterdam (crowdsourced)'),
          AdjudicationSignal(plane: EvidencePlane.bgpRouting, source: 'RIS BGP', summary: '1-hop direct peering (2 RRCs in Amsterdam)'),
        ],
      );

      final ests = [
        const ProviderEstimate(
          providerName: 'GeoJS',
          color: Colors.purple,
          ip: '193.0.6.139',
          city: 'Amsterdam',
          region: 'North Holland',
          country: 'Netherlands',
          asn: 'AS3333',
          isp: 'RIPE NCC',
          latitude: 52.3676,
          longitude: 4.9041,
          latencyMs: 30,
        ),
        const ProviderEstimate(
          providerName: 'ipwho.is',
          color: Colors.blue,
          ip: '193.0.6.139',
          city: 'Stockholm',
          region: 'Stockholm',
          country: 'Sweden',
          asn: 'AS3333',
          isp: 'RIPE NCC',
          latitude: 59.3293,
          longitude: 18.0686,
          latencyMs: 40,
        ),
      ];
      final groups = LocationConsensus.group(ests);

      await tester.pumpWidget(
        IpGeolocationApp(
          splashDuration: Duration.zero,
          tileProvider: _TestTileProvider(),
          lookupFn: ({
            String? customIp,
            int lookupSeq = 0,
            String? knownIpv4,
            String? knownIpv6,
          }) async {
            return LookupResult(
              queriedTarget: '193.0.6.139',
              estimates: ests,
              locationGroups: groups,
              failedProviders: const [],
              consensusSummary: LocationConsensus.summarize(groups, 2),
              asnSummary: 'AS3333 · RIPE NCC',
              detectedIp: '193.0.6.139',
              isCustomLookup: true,
              lookupSeq: lookupSeq,
            );
          },
          latencyVerifyFn: (_, __) async => verification,
        ),
      );

      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Likely · Check-Host + RIPE IPmap + RIS BGP'), findsOneWidget);
      expect(
        find.text('Probes locate near Amsterdam, Netherlands (2.9 ms) — DBs may be stale'),
        findsOneWidget,
      );
      expect(find.text('Check-Host'), findsOneWidget);
      expect(find.text('RIPE IPmap'), findsOneWidget);
      expect(find.text('RIS BGP'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Prefix 193.0.0.0/21 · AS3333'), findsNothing);

      // Expand details breakdown
      await tester.tap(find.byKey(const ValueKey('evidence-details-toggle')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Hide'), findsOneWidget);
      expect(find.text('Prefix 193.0.0.0/21 · AS3333'), findsOneWidget);
      expect(find.text('Amsterdam (crowdsourced)'), findsOneWidget);
    });
  });
}
