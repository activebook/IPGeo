import 'dart:convert';
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../../models/geo_models.dart';
import '../location_consensus.dart';

class ActiveProbe {
  final ProbeSource source;
  final ProbeMethod method;
  final String city;
  final String country;
  final LatLng latLng;
  final double minRttMs;
  final double quantizationSlackKm;
  final bool reachedTarget;
  final int hopNumber;
  final String? borderIp;
  final String? borderPtr;
  final bool isSatellite;

  const ActiveProbe({
    required this.source,
    required this.method,
    required this.city,
    required this.country,
    required this.latLng,
    required this.minRttMs,
    this.quantizationSlackKm = 50.0,
    this.reachedTarget = true,
    this.hopNumber = 0,
    this.borderIp,
    this.borderPtr,
    this.isSatellite = false,
  });
}

class ActiveEngineWaveResult {
  final ProbeSource source;
  final List<ActiveProbe> probes;
  final ProbeMethod? winningMethod;
  final int finishedLoss100Count;
  final bool rateLimited;
  final DateTime? rateLimitResetAt;
  final bool noProbesFound;
  final bool httpFailed;

  const ActiveEngineWaveResult({
    required this.source,
    this.probes = const [],
    this.winningMethod,
    this.finishedLoss100Count = 0,
    this.rateLimited = false,
    this.rateLimitResetAt,
    this.noProbesFound = false,
    this.httpFailed = false,
  });
}

class GeoHub {
  final String city;
  final String country;
  final LatLng latLng;
  final String continent;

  const GeoHub({
    required this.city,
    required this.country,
    required this.latLng,
    required this.continent,
  });
}

class PtrGeohint {
  final String token;
  final String hostname;
  final GeoHub hub;

  const PtrGeohint({
    required this.token,
    required this.hostname,
    required this.hub,
  });
}

class AdjudicationUtils {
  static List<int>? parseIpBytes(String raw) {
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

  static bool sameIp(String a, String b) {
    final aBytes = parseIpBytes(a);
    final bBytes = parseIpBytes(b);
    if (aBytes == null || bBytes == null || aBytes.length != bBytes.length) {
      return false;
    }
    for (var i = 0; i < aBytes.length; i++) {
      if (aBytes[i] != bBytes[i]) return false;
    }
    return true;
  }

  static bool sameBorderSubnet(String a, String b) {
    final aBytes = parseIpBytes(a);
    final bBytes = parseIpBytes(b);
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

  static int? ipMatchesCidr(String ipRaw, String cidrRaw) {
    final ipBytes = parseIpBytes(ipRaw);
    if (ipBytes == null) return null;
    final parts = cidrRaw.trim().split('/');
    final netBytes = parseIpBytes(parts[0]);
    if (netBytes == null || netBytes.length != ipBytes.length) return null;
    final maxBits = ipBytes.length * 8;
    final prefixLen = parts.length > 1
        ? int.tryParse(parts[1].trim())
        : maxBits;
    if (prefixLen == null || prefixLen < 0 || prefixLen > maxBits) {
      return null;
    }
    final fullBytes = prefixLen ~/ 8;
    final remBits = prefixLen % 8;
    for (var i = 0; i < fullBytes; i++) {
      if (ipBytes[i] != netBytes[i]) return null;
    }
    if (remBits > 0) {
      final mask = (0xFF << (8 - remBits)) & 0xFF;
      if ((ipBytes[fullBytes] & mask) != (netBytes[fullBytes] & mask)) {
        return null;
      }
    }
    return prefixLen;
  }

  static Map<String, dynamic>? asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  static Map<String, dynamic>? decodeMap(String body) {
    try {
      return asMap(jsonDecode(body));
    } on FormatException {
      return null;
    }
  }

  static double? parseNum(dynamic value) {
    if (value == null) return null;
    if (value is num) {
      final d = value.toDouble();
      return d.isFinite ? d : null;
    }
    final d = double.tryParse(value.toString().trim());
    return (d != null && d.isFinite) ? d : null;
  }

  static DateTime? parseRateLimitReset(
    Map<String, String> headers,
    DateTime now,
  ) {
    final raw = headers.entries
        .where((e) => e.key.toLowerCase() == 'x-ratelimit-reset')
        .map((e) => e.value)
        .firstOrNull;
    if (raw == null) return null;
    final val = int.tryParse(raw.trim());
    if (val == null || val <= 0) return null;
    if (val > 1000000000) {
      return DateTime.fromMillisecondsSinceEpoch(val * 1000);
    }
    return now.add(Duration(seconds: math.max(1, val)));
  }

  static String? normalizeCountryCode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length == 2 && RegExp(r'^[A-Za-z]{2}$').hasMatch(trimmed)) {
      final upper = trimmed.toUpperCase();
      if (upper == 'UK') return 'GB';
      return upper;
    }
    final norm = LocationConsensus.normalizeCountry(trimmed);
    return _countryNameToIso2[norm];
  }

  static String? countryToContinent(String raw) {
    final code = normalizeCountryCode(raw);
    if (code == null) return null;
    return _iso2ToContinent[code];
  }

  static LatLng? lookupCheckHostCityCoord(
    String? countryCodeOrName,
    String? city,
  ) {
    final normCity = LocationConsensus.normalizeCity(city ?? '');
    final code = normalizeCountryCode(countryCodeOrName ?? '') ?? '';
    if (normCity.isNotEmpty && code.isNotEmpty) {
      final exact = _checkHostCityCoords['$code|$normCity'];
      if (exact != null) return exact;
    }
    if (normCity.isNotEmpty) {
      final byCity = _checkHostCityOnlyCoords[normCity];
      if (byCity != null) return byCity;
    }
    return null;
  }

  static GeoHub? hubForCityCountry(String? city, String? country) {
    final coord = lookupCheckHostCityCoord(country, city);
    if (coord == null) return null;
    final normCity = (city ?? '').trim();
    final normCountry = LocationConsensus.normalizeCountry(country ?? '');
    final cont = countryToContinent(country ?? '') ?? '';
    return GeoHub(
      city: normCity,
      country: normCountry.isNotEmpty ? normCountry : (country ?? '').trim(),
      latLng: coord,
      continent: cont,
    );
  }

  static List<PtrGeohint> extractPtrGeohints(String hostname) {
    final cleaned = hostname.trim().toLowerCase();
    if (cleaned.isEmpty) return const [];
    final rawTokens = cleaned.split(RegExp(r'[.\-_]+'));
    final hints = <PtrGeohint>[];
    final seenCities = <String>{};

    for (final raw in rawTokens) {
      if (raw.isEmpty) continue;
      if (_ptrStoplist.contains(raw)) continue;
      final stripped = raw.replaceFirst(RegExp(r'\d+$'), '');
      if (stripped.length < 3 || _ptrStoplist.contains(stripped)) continue;
      final hub = _ptrTokenHubs[stripped];
      if (hub != null && seenCities.add('${hub.country}|${hub.city}')) {
        hints.add(PtrGeohint(token: stripped, hostname: hostname, hub: hub));
      }
    }
    return hints;
  }

  static bool allPointsWithinRadiusKm(
    List<LatLng> points, {
    double maxRadiusKm = 500.0,
  }) {
    if (points.length <= 1) return points.isNotEmpty;
    for (var i = 0; i < points.length; i++) {
      for (var j = i + 1; j < points.length; j++) {
        if (LocationConsensus.distanceKm(points[i], points[j]) > maxRadiusKm) {
          return false;
        }
      }
    }
    return true;
  }

  static LatLng centroid(List<LatLng> points) {
    if (points.length == 1) return points.first;
    var latSum = 0.0;
    var sinLng = 0.0;
    var cosLng = 0.0;
    for (final p in points) {
      latSum += p.latitude;
      final rad = p.longitude * math.pi / 180.0;
      sinLng += math.sin(rad);
      cosLng += math.cos(rad);
    }
    final avgLng = (sinLng.abs() < 1e-12 && cosLng.abs() < 1e-12)
        ? points.first.longitude
        : math.atan2(sinLng, cosLng) * 180.0 / math.pi;
    return LatLng(latSum / points.length, avgLng);
  }
}

const Map<String, GeoHub> kRisCollectorLocations = {
  'RRC00': GeoHub(
    city: 'Amsterdam',
    country: 'Netherlands',
    latLng: LatLng(52.3676, 4.9041),
    continent: 'EU',
  ),
  'RRC01': GeoHub(
    city: 'London',
    country: 'United Kingdom',
    latLng: LatLng(51.5074, -0.1278),
    continent: 'EU',
  ),
  'RRC03': GeoHub(
    city: 'Amsterdam',
    country: 'Netherlands',
    latLng: LatLng(52.3676, 4.9041),
    continent: 'EU',
  ),
  'RRC04': GeoHub(
    city: 'Geneva',
    country: 'Switzerland',
    latLng: LatLng(46.2044, 6.1432),
    continent: 'EU',
  ),
  'RRC05': GeoHub(
    city: 'Vienna',
    country: 'Austria',
    latLng: LatLng(48.2082, 16.3738),
    continent: 'EU',
  ),
  'RRC06': GeoHub(
    city: 'Tokyo',
    country: 'Japan',
    latLng: LatLng(35.6762, 139.6503),
    continent: 'AS',
  ),
  'RRC07': GeoHub(
    city: 'Stockholm',
    country: 'Sweden',
    latLng: LatLng(59.3293, 18.0686),
    continent: 'EU',
  ),
  'RRC10': GeoHub(
    city: 'Milan',
    country: 'Italy',
    latLng: LatLng(45.4642, 9.1900),
    continent: 'EU',
  ),
  'RRC11': GeoHub(
    city: 'New York',
    country: 'United States',
    latLng: LatLng(40.7128, -74.0060),
    continent: 'NA',
  ),
  'RRC12': GeoHub(
    city: 'Frankfurt am Main',
    country: 'Germany',
    latLng: LatLng(50.1109, 8.6821),
    continent: 'EU',
  ),
  'RRC13': GeoHub(
    city: 'Moscow',
    country: 'Russia',
    latLng: LatLng(55.7558, 37.6173),
    continent: 'EU',
  ),
  'RRC14': GeoHub(
    city: 'Palo Alto',
    country: 'United States',
    latLng: LatLng(37.4419, -122.1430),
    continent: 'NA',
  ),
  'RRC15': GeoHub(
    city: 'Sao Paulo',
    country: 'Brazil',
    latLng: LatLng(-23.5505, -46.6333),
    continent: 'SA',
  ),
  'RRC16': GeoHub(
    city: 'Miami',
    country: 'United States',
    latLng: LatLng(25.7617, -80.1918),
    continent: 'NA',
  ),
  'RRC18': GeoHub(
    city: 'Barcelona',
    country: 'Spain',
    latLng: LatLng(41.3874, 2.1686),
    continent: 'EU',
  ),
  'RRC19': GeoHub(
    city: 'Johannesburg',
    country: 'South Africa',
    latLng: LatLng(-26.2041, 28.0473),
    continent: 'AF',
  ),
  'RRC20': GeoHub(
    city: 'Zurich',
    country: 'Switzerland',
    latLng: LatLng(47.3769, 8.5417),
    continent: 'EU',
  ),
  'RRC21': GeoHub(
    city: 'Paris',
    country: 'France',
    latLng: LatLng(48.8566, 2.3522),
    continent: 'EU',
  ),
  'RRC22': GeoHub(
    city: 'Bucharest',
    country: 'Romania',
    latLng: LatLng(44.4268, 26.1025),
    continent: 'EU',
  ),
  'RRC23': GeoHub(
    city: 'Singapore',
    country: 'Singapore',
    latLng: LatLng(1.3521, 103.8198),
    continent: 'AS',
  ),
  'RRC24': GeoHub(
    city: 'Montevideo',
    country: 'Uruguay',
    latLng: LatLng(-34.9011, -56.1645),
    continent: 'SA',
  ),
  'RRC25': GeoHub(
    city: 'Amsterdam',
    country: 'Netherlands',
    latLng: LatLng(52.3676, 4.9041),
    continent: 'EU',
  ),
  'RRC26': GeoHub(
    city: 'Dubai',
    country: 'United Arab Emirates',
    latLng: LatLng(25.2048, 55.2708),
    continent: 'AS',
  ),
};

const Map<String, LatLng> _checkHostCityCoords = {
  'AL|tirana': LatLng(41.3275, 19.8187),
  'AU|sydney': LatLng(-33.8688, 151.2093),
  'AU|melbourne': LatLng(-37.8136, 144.9631),
  'BA|novi travnik': LatLng(44.1714, 17.6581),
  'BG|sofia': LatLng(42.6977, 23.3219),
  'BR|sao paulo': LatLng(-23.5505, -46.6333),
  'CA|montreal': LatLng(45.5017, -73.5673),
  'CA|toronto': LatLng(43.6532, -79.3832),
  'CH|bern': LatLng(46.9480, 7.4474),
  'CH|zurich': LatLng(47.3769, 8.5417),
  'CH|geneva': LatLng(46.2044, 6.1432),
  'CN|hohhot': LatLng(40.8424, 111.7492),
  'CN|beijing': LatLng(39.9042, 116.4074),
  'CN|shanghai': LatLng(31.2304, 121.4737),
  'DE|frankfurt': LatLng(50.1109, 8.6821),
  'DE|nuernberg': LatLng(49.4521, 11.0767),
  'DE|nuremberg': LatLng(49.4521, 11.0767),
  'DE|limburg': LatLng(50.3885, 8.0652),
  'DE|langen': LatLng(49.9896, 8.6806),
  'DE|koblenz': LatLng(50.3569, 7.5890),
  'DE|duesseldorf': LatLng(51.2277, 6.7735),
  'DE|dusseldorf': LatLng(51.2277, 6.7735),
  'DE|berlin': LatLng(52.5200, 13.4050),
  'DE|munich': LatLng(48.1351, 11.5820),
  'DK|glostrup municipality': LatLng(55.6667, 12.4000),
  'DK|copenhagen': LatLng(55.6761, 12.5683),
  'ES|madrid': LatLng(40.4168, -3.7038),
  'ES|barcelona': LatLng(41.3874, 2.1686),
  'FI|helsinki': LatLng(60.1699, 24.9384),
  'FR|paris': LatLng(48.8566, 2.3522),
  'FR|roubaix': LatLng(50.6927, 3.1778),
  'GB|london': LatLng(51.5074, -0.1278),
  'HK|hong kong': LatLng(22.3193, 114.1694),
  'HU|budapest': LatLng(47.4979, 19.0402),
  'IL|petach tikwa': LatLng(32.0840, 34.8878),
  'IL|petah tikva': LatLng(32.0840, 34.8878),
  'IL|netanja': LatLng(32.3215, 34.8532),
  'IL|netanya': LatLng(32.3215, 34.8532),
  'IL|tel aviv': LatLng(32.0853, 34.7818),
  'IN|bangalore': LatLng(12.9716, 77.5946),
  'IN|bengaluru': LatLng(12.9716, 77.5946),
  'IN|mumbai': LatLng(19.0760, 72.8777),
  'IR|tehran': LatLng(35.6892, 51.3890),
  'IS|reykjavik': LatLng(64.1466, -21.9426),
  'IT|milan': LatLng(45.4642, 9.1900),
  'JP|tokyo': LatLng(35.6762, 139.6503),
  'JP|osaka': LatLng(34.6937, 135.5023),
  'KR|seoul': LatLng(37.5665, 126.9780),
  'KZ|almaty': LatLng(43.2220, 76.8512),
  'LT|pilaite': LatLng(54.7069, 25.1836),
  'LT|vilnius': LatLng(54.6872, 25.2797),
  'LV|riga': LatLng(56.9496, 24.1052),
  'MD|chisinau': LatLng(47.0105, 28.8638),
  'NL|amsterdam': LatLng(52.3676, 4.9041),
  'NL|eygelshoven': LatLng(50.8927, 6.0604),
  'NO|oslo': LatLng(59.9139, 10.7522),
  'RO|bucharest': LatLng(44.4268, 26.1025),
  'RS|belgrade': LatLng(44.7866, 20.4489),
  'SG|singapore': LatLng(1.3521, 103.8198),
  'TR|istanbul': LatLng(41.0082, 28.9784),
  'TW|taipei': LatLng(25.0330, 121.5654),
  'UA|kyiv': LatLng(50.4501, 30.5234),
  'US|dallas': LatLng(32.7767, -96.7970),
  'US|los angeles': LatLng(34.0522, -118.2437),
  'US|houston': LatLng(29.7604, -95.3698),
  'US|miami': LatLng(25.7617, -80.1918),
  'US|new york': LatLng(40.7128, -74.0060),
  'US|ashburn': LatLng(39.0438, -77.4874),
  'US|chicago': LatLng(41.8781, -87.6298),
  'US|san jose': LatLng(37.3382, -121.8863),
  'US|phoenix': LatLng(33.4484, -112.0740),
  'US|seattle': LatLng(47.6062, -122.3321),
  'US|council bluffs': LatLng(41.2619, -95.8608),
  'ZA|johannesburg': LatLng(-26.2041, 28.0473),
};

final Map<String, LatLng> _checkHostCityOnlyCoords = {
  for (final entry in _checkHostCityCoords.entries)
    entry.key.split('|')[1]: entry.value,
};

const Set<String> _ptrStoplist = {
  'net', 'com', 'org', 'io', 'co', 'uk', 'de', 'nl', 'fr', 'jp', 'us', 'au',
  'ca', 'br', 'sg', 'kr', 'ru', 'ch', 'in', 'eu', 'na', 'ap', 'sa', 'af',
  'ip', 'bc', 'googleusercontent', 'amazonaws', 'compute', 'ec2', 'static',
  'dynamic', 'host', 'node', 'edge', 'core', 'gw', 'rtr', 'router', 'sw',
  'switch', 'peering', 'peer', 'mail', 'smtp', 'mx', 'vpn', 'proxy', 'cdn',
  'www', 'dns', 'ns', 'srv', 'server', 'vps', 'lb', 'anycast', 'one', 'cloud',
  'fiber', 'bb', 'ae', 'et', 'xe', 'ge', 'te', 'be', 'lo', 'vlan', 'port',
  'customer', 'cust', 'client', 'broadband', 'dsl', 'cable', 'mobile',
  'unknown', 'arpa', 'in-addr', 'ip6', 'rev', 'ptr', 'ripe', 'arin', 'apnic',
  'lacnic', 'afrinic', 'github', 'cloudflare', 'google', 'microsoft', 'azure',
  'amazon', 'oracle', 'digitalocean', 'hetzner', 'ovh', 'linode', 'akamai',
};

const Map<String, GeoHub> _ptrTokenHubs = {
  'fra': GeoHub(city: 'Frankfurt am Main', country: 'Germany', latLng: LatLng(50.1109, 8.6821), continent: 'EU'),
  'ffm': GeoHub(city: 'Frankfurt am Main', country: 'Germany', latLng: LatLng(50.1109, 8.6821), continent: 'EU'),
  'ams': GeoHub(city: 'Amsterdam', country: 'Netherlands', latLng: LatLng(52.3676, 4.9041), continent: 'EU'),
  'amsix': GeoHub(city: 'Amsterdam', country: 'Netherlands', latLng: LatLng(52.3676, 4.9041), continent: 'EU'),
  'lhr': GeoHub(city: 'London', country: 'United Kingdom', latLng: LatLng(51.5074, -0.1278), continent: 'EU'),
  'lon': GeoHub(city: 'London', country: 'United Kingdom', latLng: LatLng(51.5074, -0.1278), continent: 'EU'),
  'cdg': GeoHub(city: 'Paris', country: 'France', latLng: LatLng(48.8566, 2.3522), continent: 'EU'),
  'par': GeoHub(city: 'Paris', country: 'France', latLng: LatLng(48.8566, 2.3522), continent: 'EU'),
  'iad': GeoHub(city: 'Ashburn', country: 'United States', latLng: LatLng(39.0438, -77.4874), continent: 'NA'),
  'ash': GeoHub(city: 'Ashburn', country: 'United States', latLng: LatLng(39.0438, -77.4874), continent: 'NA'),
  'ewr': GeoHub(city: 'New York', country: 'United States', latLng: LatLng(40.7128, -74.0060), continent: 'NA'),
  'jfk': GeoHub(city: 'New York', country: 'United States', latLng: LatLng(40.7128, -74.0060), continent: 'NA'),
  'lga': GeoHub(city: 'New York', country: 'United States', latLng: LatLng(40.7128, -74.0060), continent: 'NA'),
  'nyc': GeoHub(city: 'New York', country: 'United States', latLng: LatLng(40.7128, -74.0060), continent: 'NA'),
  'ord': GeoHub(city: 'Chicago', country: 'United States', latLng: LatLng(41.8781, -87.6298), continent: 'NA'),
  'chi': GeoHub(city: 'Chicago', country: 'United States', latLng: LatLng(41.8781, -87.6298), continent: 'NA'),
  'dfw': GeoHub(city: 'Dallas', country: 'United States', latLng: LatLng(32.7767, -96.7970), continent: 'NA'),
  'dal': GeoHub(city: 'Dallas', country: 'United States', latLng: LatLng(32.7767, -96.7970), continent: 'NA'),
  'hou': GeoHub(city: 'Houston', country: 'United States', latLng: LatLng(29.7604, -95.3698), continent: 'NA'),
  'iah': GeoHub(city: 'Houston', country: 'United States', latLng: LatLng(29.7604, -95.3698), continent: 'NA'),
  'mia': GeoHub(city: 'Miami', country: 'United States', latLng: LatLng(25.7617, -80.1918), continent: 'NA'),
  'lax': GeoHub(city: 'Los Angeles', country: 'United States', latLng: LatLng(34.0522, -118.2437), continent: 'NA'),
  'sjc': GeoHub(city: 'San Jose', country: 'United States', latLng: LatLng(37.3382, -121.8863), continent: 'NA'),
  'sfo': GeoHub(city: 'San Francisco', country: 'United States', latLng: LatLng(37.7749, -122.4194), continent: 'NA'),
  'sea': GeoHub(city: 'Seattle', country: 'United States', latLng: LatLng(47.6062, -122.3321), continent: 'NA'),
  'phx': GeoHub(city: 'Phoenix', country: 'United States', latLng: LatLng(33.4484, -112.0740), continent: 'NA'),
  'den': GeoHub(city: 'Denver', country: 'United States', latLng: LatLng(39.7392, -104.9903), continent: 'NA'),
  'atl': GeoHub(city: 'Atlanta', country: 'United States', latLng: LatLng(33.7490, -84.3880), continent: 'NA'),
  'yul': GeoHub(city: 'Montreal', country: 'Canada', latLng: LatLng(45.5017, -73.5673), continent: 'NA'),
  'yyz': GeoHub(city: 'Toronto', country: 'Canada', latLng: LatLng(43.6532, -79.3832), continent: 'NA'),
  'nrt': GeoHub(city: 'Tokyo', country: 'Japan', latLng: LatLng(35.6762, 139.6503), continent: 'AS'),
  'hnd': GeoHub(city: 'Tokyo', country: 'Japan', latLng: LatLng(35.6762, 139.6503), continent: 'AS'),
  'tyo': GeoHub(city: 'Tokyo', country: 'Japan', latLng: LatLng(35.6762, 139.6503), continent: 'AS'),
  'tok': GeoHub(city: 'Tokyo', country: 'Japan', latLng: LatLng(35.6762, 139.6503), continent: 'AS'),
  'kix': GeoHub(city: 'Osaka', country: 'Japan', latLng: LatLng(34.6937, 135.5023), continent: 'AS'),
  'icn': GeoHub(city: 'Seoul', country: 'South Korea', latLng: LatLng(37.5665, 126.9780), continent: 'AS'),
  'sel': GeoHub(city: 'Seoul', country: 'South Korea', latLng: LatLng(37.5665, 126.9780), continent: 'AS'),
  'sin': GeoHub(city: 'Singapore', country: 'Singapore', latLng: LatLng(1.3521, 103.8198), continent: 'AS'),
  'hkg': GeoHub(city: 'Hong Kong', country: 'Hong Kong', latLng: LatLng(22.3193, 114.1694), continent: 'AS'),
  'tpe': GeoHub(city: 'Taipei', country: 'Taiwan', latLng: LatLng(25.0330, 121.5654), continent: 'AS'),
  'syd': GeoHub(city: 'Sydney', country: 'Australia', latLng: LatLng(-33.8688, 151.2093), continent: 'OC'),
  'mel': GeoHub(city: 'Melbourne', country: 'Australia', latLng: LatLng(-37.8136, 144.9631), continent: 'OC'),
  'gru': GeoHub(city: 'Sao Paulo', country: 'Brazil', latLng: LatLng(-23.5505, -46.6333), continent: 'SA'),
  'sao': GeoHub(city: 'Sao Paulo', country: 'Brazil', latLng: LatLng(-23.5505, -46.6333), continent: 'SA'),
  'jnb': GeoHub(city: 'Johannesburg', country: 'South Africa', latLng: LatLng(-26.2041, 28.0473), continent: 'AF'),
  'joh': GeoHub(city: 'Johannesburg', country: 'South Africa', latLng: LatLng(-26.2041, 28.0473), continent: 'AF'),
  'dxb': GeoHub(city: 'Dubai', country: 'United Arab Emirates', latLng: LatLng(25.2048, 55.2708), continent: 'AS'),
  'bom': GeoHub(city: 'Mumbai', country: 'India', latLng: LatLng(19.0760, 72.8777), continent: 'AS'),
  'blr': GeoHub(city: 'Bangalore', country: 'India', latLng: LatLng(12.9716, 77.5946), continent: 'AS'),
  'mad': GeoHub(city: 'Madrid', country: 'Spain', latLng: LatLng(40.4168, -3.7038), continent: 'EU'),
  'bcn': GeoHub(city: 'Barcelona', country: 'Spain', latLng: LatLng(41.3874, 2.1686), continent: 'EU'),
  'mil': GeoHub(city: 'Milan', country: 'Italy', latLng: LatLng(45.4642, 9.1900), continent: 'EU'),
  'mxp': GeoHub(city: 'Milan', country: 'Italy', latLng: LatLng(45.4642, 9.1900), continent: 'EU'),
  'zrh': GeoHub(city: 'Zurich', country: 'Switzerland', latLng: LatLng(47.3769, 8.5417), continent: 'EU'),
  'gva': GeoHub(city: 'Geneva', country: 'Switzerland', latLng: LatLng(46.2044, 6.1432), continent: 'EU'),
  'vie': GeoHub(city: 'Vienna', country: 'Austria', latLng: LatLng(48.2082, 16.3738), continent: 'EU'),
  'waw': GeoHub(city: 'Warsaw', country: 'Poland', latLng: LatLng(52.2297, 21.0122), continent: 'EU'),
  'prg': GeoHub(city: 'Prague', country: 'Czechia', latLng: LatLng(50.0755, 14.4378), continent: 'EU'),
  'bud': GeoHub(city: 'Budapest', country: 'Hungary', latLng: LatLng(47.4979, 19.0402), continent: 'EU'),
  'arn': GeoHub(city: 'Stockholm', country: 'Sweden', latLng: LatLng(59.3293, 18.0686), continent: 'EU'),
  'hel': GeoHub(city: 'Helsinki', country: 'Finland', latLng: LatLng(60.1699, 24.9384), continent: 'EU'),
  'cph': GeoHub(city: 'Copenhagen', country: 'Denmark', latLng: LatLng(55.6761, 12.5683), continent: 'EU'),
  'osl': GeoHub(city: 'Oslo', country: 'Norway', latLng: LatLng(59.9139, 10.7522), continent: 'EU'),
  'dub': GeoHub(city: 'Dublin', country: 'Ireland', latLng: LatLng(53.3498, -6.2603), continent: 'EU'),
  'lis': GeoHub(city: 'Lisbon', country: 'Portugal', latLng: LatLng(38.7223, -9.1393), continent: 'EU'),
  'ist': GeoHub(city: 'Istanbul', country: 'Turkey', latLng: LatLng(41.0082, 28.9784), continent: 'EU'),
  'sof': GeoHub(city: 'Sofia', country: 'Bulgaria', latLng: LatLng(42.6977, 23.3219), continent: 'EU'),
  'otp': GeoHub(city: 'Bucharest', country: 'Romania', latLng: LatLng(44.4268, 26.1025), continent: 'EU'),
  'rix': GeoHub(city: 'Riga', country: 'Latvia', latLng: LatLng(56.9496, 24.1052), continent: 'EU'),
  'vno': GeoHub(city: 'Vilnius', country: 'Lithuania', latLng: LatLng(54.6872, 25.2797), continent: 'EU'),
};

const Map<String, String> _countryNameToIso2 = {
  'albania': 'AL',
  'argentina': 'AR',
  'australia': 'AU',
  'austria': 'AT',
  'belgium': 'BE',
  'bosnia and herzegovina': 'BA',
  'brazil': 'BR',
  'bulgaria': 'BG',
  'canada': 'CA',
  'chile': 'CL',
  'china': 'CN',
  'colombia': 'CO',
  'croatia': 'HR',
  'cyprus': 'CY',
  'czechia': 'CZ',
  'denmark': 'DK',
  'egypt': 'EG',
  'estonia': 'EE',
  'finland': 'FI',
  'france': 'FR',
  'germany': 'DE',
  'greece': 'GR',
  'hong kong': 'HK',
  'hungary': 'HU',
  'iceland': 'IS',
  'india': 'IN',
  'indonesia': 'ID',
  'iran': 'IR',
  'ireland': 'IE',
  'israel': 'IL',
  'italy': 'IT',
  'japan': 'JP',
  'kazakhstan': 'KZ',
  'kenya': 'KE',
  'latvia': 'LV',
  'lithuania': 'LT',
  'luxembourg': 'LU',
  'malaysia': 'MY',
  'mexico': 'MX',
  'moldova': 'MD',
  'netherlands': 'NL',
  'new zealand': 'NZ',
  'nigeria': 'NG',
  'norway': 'NO',
  'pakistan': 'PK',
  'philippines': 'PH',
  'poland': 'PL',
  'portugal': 'PT',
  'romania': 'RO',
  'russia': 'RU',
  'saudi arabia': 'SA',
  'serbia': 'RS',
  'singapore': 'SG',
  'slovakia': 'SK',
  'slovenia': 'SI',
  'south africa': 'ZA',
  'south korea': 'KR',
  'spain': 'ES',
  'sweden': 'SE',
  'switzerland': 'CH',
  'taiwan': 'TW',
  'thailand': 'TH',
  'turkey': 'TR',
  'ukraine': 'UA',
  'united arab emirates': 'AE',
  'united kingdom': 'GB',
  'united states': 'US',
  'uruguay': 'UY',
  'vietnam': 'VN',
};

const Map<String, String> _iso2ToContinent = {
  'AL': 'EU', 'AT': 'EU', 'BA': 'EU', 'BE': 'EU', 'BG': 'EU', 'CH': 'EU',
  'CY': 'EU', 'CZ': 'EU', 'DE': 'EU', 'DK': 'EU', 'EE': 'EU', 'ES': 'EU',
  'FI': 'EU', 'FR': 'EU', 'GB': 'EU', 'GR': 'EU', 'HR': 'EU', 'HU': 'EU',
  'IE': 'EU', 'IS': 'EU', 'IT': 'EU', 'LT': 'EU', 'LU': 'EU', 'LV': 'EU',
  'MD': 'EU', 'NL': 'EU', 'NO': 'EU', 'PL': 'EU', 'PT': 'EU', 'RO': 'EU',
  'RS': 'EU', 'RU': 'EU', 'SE': 'EU', 'SI': 'EU', 'SK': 'EU', 'TR': 'EU',
  'UA': 'EU',
  'CA': 'NA', 'MX': 'NA', 'US': 'NA',
  'AR': 'SA', 'BR': 'SA', 'CL': 'SA', 'CO': 'SA', 'UY': 'SA',
  'AE': 'AS', 'CN': 'AS', 'HK': 'AS', 'ID': 'AS', 'IL': 'AS', 'IN': 'AS',
  'IR': 'AS', 'JP': 'AS', 'KR': 'AS', 'KZ': 'AS', 'MY': 'AS', 'PH': 'AS',
  'PK': 'AS', 'SA': 'AS', 'SG': 'AS', 'TH': 'AS', 'TW': 'AS', 'VN': 'AS',
  'EG': 'AF', 'KE': 'AF', 'NG': 'AF', 'ZA': 'AF',
  'AU': 'OC', 'NZ': 'OC',
};
