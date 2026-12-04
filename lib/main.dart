import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

void main() {
  runApp(const IpGeolocationApp());
}

typedef LookupFn = Future<LookupResult> Function({
  String? customIp,
  int lookupSeq,
  String? knownIpv4,
  String? knownIpv6,
});

class IpGeolocationApp extends StatelessWidget {
  final LookupFn? lookupFn;
  final Duration splashDuration;

  const IpGeolocationApp({
    super.key,
    this.lookupFn,
    this.splashDuration = const Duration(milliseconds: 1100),
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IPGeo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0D9488),
          brightness: Brightness.light,
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: const Color(0xFFF1F5F9),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
      ),
      home: IpGeolocationHomePage(
        lookupFn: lookupFn,
        splashDuration: splashDuration,
      ),
    );
  }
}

class ProviderEstimate {
  final String providerName;
  final Color color;
  final String? ip;
  final String? city;
  final String? region;
  final String? country;
  final String? asn;
  final String? isp;
  final String? timezone;
  final double? latitude;
  final double? longitude;
  final int latencyMs;
  final String? error;

  const ProviderEstimate({
    required this.providerName,
    required this.color,
    this.ip,
    this.city,
    this.region,
    this.country,
    this.asn,
    this.isp,
    this.timezone,
    this.latitude,
    this.longitude,
    required this.latencyMs,
    this.error,
  });

  bool get hasValidCoords =>
      IpGeoService.isValidCoordinatePair(latitude, longitude);

  bool get isSuccess => error == null && hasValidCoords;

  LatLng? get latLng => hasValidCoords ? LatLng(latitude!, longitude!) : null;

  String? get asnOwnerDisplay {
    final hasAsn = asn != null && asn!.isNotEmpty;
    final hasOwner = isp != null && isp!.isNotEmpty;
    if (hasAsn && hasOwner) return '$asn · $isp';
    if (hasAsn) return asn;
    if (hasOwner) return isp;
    return null;
  }

  String get displayLocation {
    final parts = <String>[
      if (city != null && city!.isNotEmpty) city!,
      if (region != null && region!.isNotEmpty) region!,
      if (country != null && country!.isNotEmpty) country!,
    ];
    return parts.isEmpty ? 'Unknown' : parts.join(', ');
  }
}

class LocationGroup {
  String city;
  String region;
  String country;
  String displayLocation;
  final List<ProviderEstimate> providers;

  LocationGroup({
    required this.city,
    required this.region,
    required this.country,
    required this.displayLocation,
    required this.providers,
  });

  LatLng? get anchorLatLng {
    final pts = providers.map((p) => p.latLng).whereType<LatLng>().toList();
    if (pts.isEmpty) return null;
    double latSum = 0;
    double lngSum = 0;
    for (final p in pts) {
      latSum += p.latitude;
      lngSum += p.longitude;
    }
    return LatLng(latSum / pts.length, lngSum / pts.length);
  }
}

class LookupResult {
  final String queriedTarget;
  final List<ProviderEstimate> estimates;
  final List<LocationGroup> locationGroups;
  final List<ProviderEstimate> failedProviders;
  final String consensusSummary;
  final String? asnSummary;
  final String detectedIp;
  final String? detectedIpv6;
  final String? selfIpv4;
  final String? selfIpv6;
  final bool isCustomLookup;
  final int lookupSeq;

  const LookupResult({
    required this.queriedTarget,
    required this.estimates,
    required this.locationGroups,
    required this.failedProviders,
    required this.consensusSummary,
    this.asnSummary,
    required this.detectedIp,
    this.detectedIpv6,
    this.selfIpv4,
    this.selfIpv6,
    this.isCustomLookup = false,
    this.lookupSeq = 0,
  });
}

class LocationConsensus {
  static const double maxGroupSpreadKm = 100.0;
  static const Distance _distance = Distance();

  static const Map<String, String> _diacriticMap = {
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'ā': 'a',
    'ă': 'a',
    'ą': 'a',
    'ç': 'c',
    'ć': 'c',
    'č': 'c',
    'ď': 'd',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'ē': 'e',
    'ė': 'e',
    'ę': 'e',
    'ě': 'e',
    'ğ': 'g',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ī': 'i',
    'į': 'i',
    'ı': 'i',
    'ł': 'l',
    'ñ': 'n',
    'ń': 'n',
    'ň': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ø': 'o',
    'ō': 'o',
    'ř': 'r',
    'ś': 's',
    'š': 's',
    'ş': 's',
    'ß': 'ss',
    'ť': 't',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ū': 'u',
    'ů': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ź': 'z',
    'ż': 'z',
    'ž': 'z',
  };

  static const Map<String, String> _countryAliases = {
    'ad': 'andorra',
    'ae': 'united arab emirates',
    'af': 'afghanistan',
    'ag': 'antigua and barbuda',
    'ai': 'anguilla',
    'al': 'albania',
    'am': 'armenia',
    'ao': 'angola',
    'aq': 'antarctica',
    'ar': 'argentina',
    'as': 'american samoa',
    'at': 'austria',
    'au': 'australia',
    'aw': 'aruba',
    'ax': 'aland islands',
    'az': 'azerbaijan',
    'ba': 'bosnia and herzegovina',
    'bb': 'barbados',
    'bd': 'bangladesh',
    'be': 'belgium',
    'bf': 'burkina faso',
    'bg': 'bulgaria',
    'bh': 'bahrain',
    'bi': 'burundi',
    'bj': 'benin',
    'bl': 'st barthelemy',
    'bm': 'bermuda',
    'bn': 'brunei darussalam',
    'bo': 'bolivia',
    'bolivia plurinational state of': 'bolivia',
    'bq': 'bonaire sint eustatius and saba',
    'br': 'brazil',
    'bs': 'bahamas',
    'bt': 'bhutan',
    'bv': 'bouvet island',
    'bw': 'botswana',
    'by': 'belarus',
    'bz': 'belize',
    'ca': 'canada',
    'cc': 'cocos keeling islands',
    'cd': 'congo the democratic republic of the',
    'cf': 'central african republic',
    'cg': 'congo',
    'ch': 'switzerland',
    'ci': 'cote d ivoire',
    'ck': 'cook islands',
    'cl': 'chile',
    'cm': 'cameroon',
    'cn': 'china',
    'co': 'colombia',
    'cr': 'costa rica',
    'cu': 'cuba',
    'cv': 'cabo verde',
    'cw': 'curacao',
    'cx': 'christmas island',
    'cy': 'cyprus',
    'cz': 'czechia',
    'czech republic': 'czechia',
    'czechia': 'czechia',
    'de': 'germany',
    'dj': 'djibouti',
    'dk': 'denmark',
    'dm': 'dominica',
    'do': 'dominican republic',
    'dz': 'algeria',
    'ec': 'ecuador',
    'ee': 'estonia',
    'eg': 'egypt',
    'eh': 'western sahara',
    'england': 'united kingdom',
    'er': 'eritrea',
    'es': 'spain',
    'et': 'ethiopia',
    'fi': 'finland',
    'fj': 'fiji',
    'fk': 'falkland islands malvinas',
    'fm': 'micronesia federated states of',
    'fo': 'faroe islands',
    'fr': 'france',
    'ga': 'gabon',
    'gb': 'united kingdom',
    'gd': 'grenada',
    'ge': 'georgia',
    'gf': 'french guiana',
    'gg': 'guernsey',
    'gh': 'ghana',
    'gi': 'gibraltar',
    'gl': 'greenland',
    'gm': 'gambia',
    'gn': 'guinea',
    'gp': 'guadeloupe',
    'gq': 'equatorial guinea',
    'gr': 'greece',
    'great britain': 'united kingdom',
    'gs': 'south georgia and the south sandwich islands',
    'gt': 'guatemala',
    'gu': 'guam',
    'gw': 'guinea bissau',
    'gy': 'guyana',
    'hk': 'hong kong',
    'hm': 'heard island and mcdonald islands',
    'hn': 'honduras',
    'holland': 'netherlands',
    'hong kong sar': 'hong kong',
    'hr': 'croatia',
    'ht': 'haiti',
    'hu': 'hungary',
    'id': 'indonesia',
    'ie': 'ireland',
    'il': 'israel',
    'im': 'isle of man',
    'in': 'india',
    'io': 'british indian ocean territory',
    'iq': 'iraq',
    'ir': 'iran',
    'iran islamic republic of': 'iran',
    'is': 'iceland',
    'it': 'italy',
    'je': 'jersey',
    'jm': 'jamaica',
    'jo': 'jordan',
    'jp': 'japan',
    'ke': 'kenya',
    'kg': 'kyrgyzstan',
    'kh': 'cambodia',
    'ki': 'kiribati',
    'km': 'comoros',
    'kn': 'st kitts and nevis',
    'korea democratic people s republic of': 'north korea',
    'korea republic of': 'south korea',
    'kp': 'north korea',
    'kr': 'south korea',
    'kw': 'kuwait',
    'ky': 'cayman islands',
    'kz': 'kazakhstan',
    'la': 'laos',
    'lao people s democratic republic': 'laos',
    'lb': 'lebanon',
    'lc': 'st lucia',
    'li': 'liechtenstein',
    'lk': 'sri lanka',
    'lr': 'liberia',
    'ls': 'lesotho',
    'lt': 'lithuania',
    'lu': 'luxembourg',
    'lv': 'latvia',
    'ly': 'libya',
    'ma': 'morocco',
    'macao sar': 'macao',
    'macau': 'macao',
    'mc': 'monaco',
    'md': 'moldova',
    'me': 'montenegro',
    'mf': 'st martin french part',
    'mg': 'madagascar',
    'mh': 'marshall islands',
    'mk': 'north macedonia',
    'ml': 'mali',
    'mm': 'myanmar',
    'mn': 'mongolia',
    'mo': 'macao',
    'moldova republic of': 'moldova',
    'mp': 'northern mariana islands',
    'mq': 'martinique',
    'mr': 'mauritania',
    'ms': 'montserrat',
    'mt': 'malta',
    'mu': 'mauritius',
    'mv': 'maldives',
    'mw': 'malawi',
    'mx': 'mexico',
    'my': 'malaysia',
    'mz': 'mozambique',
    'na': 'namibia',
    'nc': 'new caledonia',
    'ne': 'niger',
    'nf': 'norfolk island',
    'ng': 'nigeria',
    'ni': 'nicaragua',
    'nl': 'netherlands',
    'no': 'norway',
    'north korea': 'north korea',
    'np': 'nepal',
    'nr': 'nauru',
    'nu': 'niue',
    'nz': 'new zealand',
    'om': 'oman',
    'pa': 'panama',
    'palestine state of': 'palestine',
    'pe': 'peru',
    'pf': 'french polynesia',
    'pg': 'papua new guinea',
    'ph': 'philippines',
    'pk': 'pakistan',
    'pl': 'poland',
    'pm': 'st pierre and miquelon',
    'pn': 'pitcairn',
    'pr': 'puerto rico',
    'ps': 'palestine',
    'pt': 'portugal',
    'pw': 'palau',
    'py': 'paraguay',
    'qa': 'qatar',
    're': 'reunion',
    'republic of korea': 'south korea',
    'ro': 'romania',
    'rs': 'serbia',
    'ru': 'russia',
    'russia': 'russia',
    'russian federation': 'russia',
    'rw': 'rwanda',
    'sa': 'saudi arabia',
    'sb': 'solomon islands',
    'sc': 'seychelles',
    'sd': 'sudan',
    'se': 'sweden',
    'sg': 'singapore',
    'sh': 'st helena ascension and tristan da cunha',
    'si': 'slovenia',
    'sj': 'svalbard and jan mayen',
    'sk': 'slovakia',
    'sl': 'sierra leone',
    'sm': 'san marino',
    'sn': 'senegal',
    'so': 'somalia',
    'south korea': 'south korea',
    'sr': 'suriname',
    'ss': 'south sudan',
    'st': 'sao tome and principe',
    'sv': 'el salvador',
    'sx': 'sint maarten dutch part',
    'sy': 'syria',
    'syrian arab republic': 'syria',
    'sz': 'eswatini',
    'taiwan province of china': 'taiwan',
    'tanzania united republic of': 'tanzania',
    'tc': 'turks and caicos islands',
    'td': 'chad',
    'tf': 'french southern territories',
    'tg': 'togo',
    'th': 'thailand',
    'the netherlands': 'netherlands',
    'tj': 'tajikistan',
    'tk': 'tokelau',
    'tl': 'timor leste',
    'tm': 'turkmenistan',
    'tn': 'tunisia',
    'to': 'tonga',
    'tr': 'turkey',
    'tt': 'trinidad and tobago',
    'turkey': 'turkey',
    'turkiye': 'turkey',
    'tv': 'tuvalu',
    'tw': 'taiwan',
    'tz': 'tanzania',
    'ua': 'ukraine',
    'uae': 'united arab emirates',
    'ug': 'uganda',
    'uk': 'united kingdom',
    'um': 'united states minor outlying islands',
    'united states of america': 'united states',
    'us': 'united states',
    'usa': 'united states',
    'uy': 'uruguay',
    'uz': 'uzbekistan',
    'va': 'holy see vatican city state',
    'vc': 'st vincent and the grenadines',
    've': 'venezuela',
    'venezuela bolivarian republic of': 'venezuela',
    'vg': 'virgin islands british',
    'vi': 'virgin islands u s',
    'viet nam': 'vietnam',
    'vietnam': 'vietnam',
    'vn': 'vietnam',
    'vu': 'vanuatu',
    'wf': 'wallis and futuna',
    'ws': 'samoa',
    'ye': 'yemen',
    'yt': 'mayotte',
    'za': 'south africa',
    'zm': 'zambia',
    'zw': 'zimbabwe',
  };

  static const Map<String, String> _usStateAliases = {
    'al': 'alabama',
    'ak': 'alaska',
    'az': 'arizona',
    'ar': 'arkansas',
    'ca': 'california',
    'co': 'colorado',
    'ct': 'connecticut',
    'de': 'delaware',
    'dc': 'district of columbia',
    'd c': 'district of columbia',
    'washington d c': 'district of columbia',
    'washington dc': 'district of columbia',
    'fl': 'florida',
    'ga': 'georgia',
    'hi': 'hawaii',
    'id': 'idaho',
    'il': 'illinois',
    'in': 'indiana',
    'ia': 'iowa',
    'ks': 'kansas',
    'ky': 'kentucky',
    'la': 'louisiana',
    'me': 'maine',
    'md': 'maryland',
    'ma': 'massachusetts',
    'mi': 'michigan',
    'mn': 'minnesota',
    'ms': 'mississippi',
    'mo': 'missouri',
    'mt': 'montana',
    'ne': 'nebraska',
    'nv': 'nevada',
    'nh': 'new hampshire',
    'nj': 'new jersey',
    'nm': 'new mexico',
    'ny': 'new york',
    'nc': 'north carolina',
    'nd': 'north dakota',
    'oh': 'ohio',
    'ok': 'oklahoma',
    'or': 'oregon',
    'pa': 'pennsylvania',
    'ri': 'rhode island',
    'sc': 'south carolina',
    'sd': 'south dakota',
    'tn': 'tennessee',
    'tx': 'texas',
    'ut': 'utah',
    'vt': 'vermont',
    'va': 'virginia',
    'wa': 'washington',
    'wv': 'west virginia',
    'wi': 'wisconsin',
    'wy': 'wyoming',
  };

  static const Map<String, String> _cityAliases = {
    'new york city': 'new york',
    'nyc': 'new york',
    'washington d c': 'washington',
    'washington dc': 'washington',
  };

  static String normalize(String raw) {
    final lower = raw.toLowerCase();
    final buffer = StringBuffer();
    for (final rune in lower.runes) {
      final ch = String.fromCharCode(rune);
      buffer.write(_diacriticMap[ch] ?? ch);
    }
    return buffer
        .toString()
        .replaceAll(RegExp(r'\bsaint\b'), 'st')
        .replaceAll(RegExp(r'\bmount\b'), 'mt')
        .replaceAll(RegExp(r'\bfort\b'), 'ft')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String normalizeCountry(String raw) {
    final n = normalize(raw);
    return _countryAliases[n] ?? n;
  }

  static String normalizeRegion(String raw, {String? country}) {
    final n = normalize(raw);
    if (n.isEmpty) return '';
    if (country == null ||
        country.isEmpty ||
        normalizeCountry(country) == 'united states') {
      return _usStateAliases[n] ?? n;
    }
    return n;
  }

  static String normalizeCity(String raw) {
    final n = normalize(raw);
    return _cityAliases[n] ?? n;
  }

  static bool areSimilar(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    return a == b;
  }

  static bool isCompatible(LocationGroup g, ProviderEstimate est) {
    final gCountry = normalizeCountry(g.country);
    final eCountry = normalizeCountry(est.country ?? '');
    if (gCountry.isNotEmpty &&
        eCountry.isNotEmpty &&
        !areSimilar(gCountry, eCountry)) {
      return false;
    }

    final effectiveCountry = eCountry.isNotEmpty ? eCountry : gCountry;
    final gRegion = normalizeRegion(g.region, country: effectiveCountry);
    final eRegion =
        normalizeRegion(est.region ?? '', country: effectiveCountry);
    if (gRegion.isNotEmpty &&
        eRegion.isNotEmpty &&
        !areSimilar(gRegion, eRegion)) {
      return false;
    }

    final gCity = normalizeCity(g.city);
    final eCity = normalizeCity(est.city ?? '');
    if (gCity.isNotEmpty && eCity.isNotEmpty && !areSimilar(gCity, eCity)) {
      return false;
    }

    final hasSharedField = (gCity.isNotEmpty && eCity.isNotEmpty) ||
        (gRegion.isNotEmpty && eRegion.isNotEmpty) ||
        (gCountry.isNotEmpty && eCountry.isNotEmpty);
    if (!hasSharedField) {
      return false;
    }

    final gAnchor = g.anchorLatLng;
    final eLatLng = est.latLng;
    if (gAnchor != null && eLatLng != null) {
      final km = _distance.as(LengthUnit.Kilometer, gAnchor, eLatLng);
      if (km > maxGroupSpreadKm) {
        return false;
      }
    }

    return true;
  }

  static int _specificityScore(ProviderEstimate est) {
    var score = 0;
    if (normalizeCountry(est.country ?? '').isNotEmpty) score += 1;
    if (normalizeRegion(est.region ?? '', country: est.country).isNotEmpty) {
      score += 2;
    }
    if (normalizeCity(est.city ?? '').isNotEmpty) score += 4;
    if ((est.country?.trim().length ?? 0) > 3) score += 1;
    return score;
  }

  static List<LocationGroup> group(List<ProviderEstimate> valid) {
    final sorted = [...valid]
      ..sort((a, b) => _specificityScore(b).compareTo(_specificityScore(a)));
    final groups = <LocationGroup>[];

    for (final est in sorted) {
      LocationGroup? match;
      for (final g in groups) {
        if (isCompatible(g, est)) {
          match = g;
          break;
        }
      }
      if (match != null) {
        match.providers.add(est);
        final estCity = est.city ?? '';
        final estRegion = est.region ?? '';
        final estCountry = est.country ?? '';
        if (match.city.isEmpty && estCity.isNotEmpty) {
          match.city = estCity;
        }
        if ((match.region.isEmpty && estRegion.isNotEmpty) ||
            (match.region.length <= 3 && estRegion.length > 3)) {
          match.region = estRegion;
        }
        if ((match.country.isEmpty && estCountry.isNotEmpty) ||
            (match.country.length <= 3 && estCountry.length > 3)) {
          match.country = estCountry;
        }
        final parts = <String>[
          if (match.city.isNotEmpty) match.city,
          if (match.region.isNotEmpty) match.region,
          if (match.country.isNotEmpty) match.country,
        ];
        if (parts.isNotEmpty) {
          match.displayLocation = parts.join(', ');
        }
      } else {
        groups.add(
          LocationGroup(
            city: est.city ?? '',
            region: est.region ?? '',
            country: est.country ?? '',
            displayLocation: est.displayLocation,
            providers: [est],
          ),
        );
      }
    }

    groups.sort((a, b) => b.providers.length.compareTo(a.providers.length));
    return groups;
  }

  static String summarize(List<LocationGroup> groups, int validCount) {
    if (groups.isEmpty || validCount == 0) return 'Unavailable';
    if (groups.length == 1) {
      final g = groups.first;
      return '${g.displayLocation} (${g.providers.length}/$validCount agree)';
    }
    final top = groups.first;
    final second = groups[1];
    final label = top.providers.length == second.providers.length
        ? 'tie'
        : (top.providers.length * 2 > validCount ? 'majority' : 'plurality');
    return '${top.displayLocation} (${top.providers.length}/$validCount $label)';
  }
}

class IpGeoService {
  static const _timeout = Duration(seconds: 7);

  static Map<String, String> get _requestHeaders => {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'IpGeoTriangulator/1.0 (Flutter)',
      };

  static bool isValidIp(String raw) {
    final ip = raw.trim();
    if (ip.isEmpty) return true;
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
    final asnCounts = <String, int>{};
    final ownerCountsByAsn = <String, Map<String, ({int count, String raw})>>{};
    final fallbackOwnerCounts = <String, ({int count, String raw})>{};

    for (final est in estimates) {
      final asn = est.asn;
      final owner = est.isp;
      if (asn != null && asn.isNotEmpty) {
        asnCounts[asn] = (asnCounts[asn] ?? 0) + 1;
        if (owner != null && owner.isNotEmpty) {
          final key = owner.toLowerCase();
          final map = ownerCountsByAsn.putIfAbsent(asn, () => {});
          final prev = map[key];
          map[key] = prev == null
              ? (count: 1, raw: owner)
              : (count: prev.count + 1, raw: prev.raw);
        }
      } else if (owner != null && owner.isNotEmpty) {
        final key = owner.toLowerCase();
        final prev = fallbackOwnerCounts[key];
        fallbackOwnerCounts[key] = prev == null
            ? (count: 1, raw: owner)
            : (count: prev.count + 1, raw: prev.raw);
      }
    }

    if (asnCounts.isNotEmpty) {
      final topAsn = (asnCounts.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .first
          .key;
      final owners = ownerCountsByAsn[topAsn];
      if (owners != null && owners.isNotEmpty) {
        final topOwner = (owners.values.toList()
              ..sort((a, b) {
                final cmp = b.count.compareTo(a.count);
                return cmp != 0 ? cmp : b.raw.length.compareTo(a.raw.length);
              }))
            .first
            .raw;
        return '$topAsn · $topOwner';
      }
      return topAsn;
    }

    if (fallbackOwnerCounts.isNotEmpty) {
      return (fallbackOwnerCounts.values.toList()
            ..sort((a, b) => b.count.compareTo(a.count)))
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
    if (msg.endsWith(',')) {
      msg = msg.substring(0, msg.length - 1).trim();
    }
    return msg.isEmpty ? 'Failed to fetch' : msg;
  }

  static bool isValidCoordinatePair(double? lat, double? lng) {
    if (lat == null || lng == null) return false;
    if (!lat.isFinite || !lng.isFinite) return false;
    if (lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0) {
      return false;
    }
    if (lat == 0.0 && lng == 0.0) return false;
    return true;
  }

  static Map<String, dynamic>? _decodeJsonMap(String body) {
    final decoded = jsonDecode(body);
    return decoded is Map<String, dynamic> ? decoded : null;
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
    final coordError = (error == null && !isValidCoordinatePair(latitude, longitude))
        ? 'No valid coordinates returned'
        : null;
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
      error: error ?? coordError,
    );
  }

  static Future<String?> _detectIp(http.Client client, String url) async {
    try {
      final res = await client
          .get(Uri.parse(url), headers: _requestHeaders)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final data = _decodeJsonMap(res.body);
      return cleanString(data?['ip']);
    } catch (_) {
      return null;
    }
  }

  static Future<LookupResult> lookup({
    String? customIp,
    http.Client? client,
    int lookupSeq = 0,
    String? knownIpv4,
    String? knownIpv6,
  }) async {
    final target = (customIp ?? '').trim();
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();

    try {
      String? selfIpv4 = knownIpv4;
      String? selfIpv6 = knownIpv6;
      if (target.isEmpty) {
        final ips = await Future.wait([
          _detectIp(httpClient, 'https://api.ipify.org?format=json'),
          _detectIp(httpClient, 'https://api6.ipify.org?format=json'),
        ]);
        selfIpv4 = ips[0] ?? selfIpv4;
        selfIpv6 = ips[1] ?? selfIpv6;
      }

      final estimates = await Future.wait([
        _fetchIpWhoIs(httpClient, target),
        _fetchGeoJs(httpClient, target),
        _fetchIpApiCo(httpClient, target),
        _fetchFreeIpApi(httpClient, target),
        _fetchIpSb(httpClient, target),
        _fetchIpInfo(httpClient, target),
        _fetchIp2Location(httpClient, target),
        _fetchIpLocate(httpClient, target),
        _fetchIpQuery(httpClient, target),
        _fetchIpGuide(httpClient, target),
      ]);

      final valid = estimates.where((e) => e.isSuccess).toList();
      final failed = estimates.where((e) => !e.isSuccess).toList();
      final locationGroups = LocationConsensus.group(valid);
      final firstValid = valid.isNotEmpty ? valid.first : null;

      if (target.isEmpty) {
        final inferredIp = firstValid?.ip;
        if (inferredIp != null && inferredIp.isNotEmpty) {
          if (inferredIp.contains(':')) {
            selfIpv6 ??= inferredIp;
          } else {
            selfIpv4 ??= inferredIp;
          }
        }
      }

      final detectedIp = target.isNotEmpty
          ? target
          : (selfIpv4 ?? firstValid?.ip ?? selfIpv6 ?? 'Unavailable');

      final dedupedIpv6 =
          (selfIpv6 != null && selfIpv6.isNotEmpty && selfIpv6 != detectedIp)
              ? selfIpv6
              : null;

      final isExternalCustom = target.isNotEmpty &&
          target != selfIpv4 &&
          target != selfIpv6;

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
        selfIpv4: selfIpv4,
        selfIpv6: selfIpv6,
        isCustomLookup: isExternalCustom,
        lookupSeq: lookupSeq,
      );
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['success'] == false) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: (data['message'] ?? 'Lookup failed').toString(),
        );
      }
      final conn = data['connection'] as Map<String, dynamic>?;
      final tz = data['timezone'] as Map<String, dynamic>?;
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] == true) {
        return ProviderEstimate(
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['code'] != null && data['message'] != null) {
        return ProviderEstimate(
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['bogon'] == true) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Bogon IP',
        );
      }
      if (data['error'] != null) {
        final err = data['error'];
        final msg = err is Map
            ? (err['message'] ?? err['title'] ?? 'Lookup failed')
            : err;
        return ProviderEstimate(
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null) {
        final err = data['error'];
        final msg = err is Map ? (err['error_message'] ?? 'Lookup failed') : err;
        return ProviderEstimate(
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: data['error'].toString(),
        );
      }
      final asnMap = data['asn'] as Map<String, dynamic>?;
      final company = data['company'] as Map<String, dynamic>?;
      return _validatedEstimate(
        providerName: name,
        color: color,
        ip: cleanString(data['ip']),
        city: cleanString(data['city']),
        region: cleanString(data['subdivision']),
        country: cleanString(data['country']),
        asn: normalizeAsn(asnMap?['asn']),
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: data['error'].toString(),
        );
      }
      final loc = data['location'] as Map<String, dynamic>?;
      final isp = data['isp'] as Map<String, dynamic>?;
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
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
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = _decodeJsonMap(res.body);
      if (data == null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: 'Invalid JSON response',
        );
      }
      if (data['error'] != null || data['message'] != null) {
        return ProviderEstimate(
          providerName: name,
          color: color,
          latencyMs: sw.elapsedMilliseconds,
          error: (data['error'] ?? data['message']).toString(),
        );
      }
      final loc = data['location'] as Map<String, dynamic>?;
      final net = data['network'] as Map<String, dynamic>?;
      final asnMap = net?['autonomous_system'] as Map<String, dynamic>?;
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
      return ProviderEstimate(
        providerName: name,
        color: color,
        latencyMs: sw.elapsedMilliseconds,
        error: formatError(e),
      );
    }
  }
}

class IpGeolocationHomePage extends StatefulWidget {
  final LookupFn? lookupFn;
  final Duration splashDuration;

  const IpGeolocationHomePage({
    super.key,
    this.lookupFn,
    this.splashDuration = const Duration(milliseconds: 1100),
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
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _runLookup({String? customIp}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final ip = (customIp ?? '').trim();
    if (ip.isNotEmpty && !IpGeoService.isValidIp(ip)) {
      setState(() {
        _inputError = 'Invalid IP format. Enter a valid IPv4 or IPv6 address.';
      });
      return;
    }

    final reqSeq = ++_lookupSeq;
    setState(() {
      _inputError = null;
      _loading = true;
    });

    final fn = widget.lookupFn ??
        ({
          String? customIp,
          int lookupSeq = 0,
          String? knownIpv4,
          String? knownIpv6,
        }) =>
            IpGeoService.lookup(
              customIp: customIp,
              lookupSeq: lookupSeq,
              knownIpv4: knownIpv4,
              knownIpv6: knownIpv6,
            );

    final res = await fn(
      customIp: ip,
      lookupSeq: reqSeq,
      knownIpv4: _selfIpv4,
      knownIpv6: _selfIpv6,
    );
    if (!mounted || reqSeq != _lookupSeq) return;

    setState(() {
      if (ip.isEmpty) {
        _selfIpv4 = res.selfIpv4 ?? _selfIpv4;
        _selfIpv6 = res.selfIpv6 ?? _selfIpv6;
      }
      _result = res;
      _loading = false;
    });
  }

  MapOptions _buildMapOptions(
    List<ProviderEstimate> providers, {
    bool interactive = true,
  }) {
    final points = providers.map((p) => p.latLng!).toList();
    final flags = interactive
        ? (InteractiveFlag.all & ~InteractiveFlag.rotate)
        : (InteractiveFlag.pinchZoom | InteractiveFlag.doubleTapZoom);
    final interactionOptions = InteractionOptions(flags: flags);

    if (points.length <= 1) {
      return MapOptions(
        initialCenter: points.first,
        initialZoom: 11,
        interactionOptions: interactionOptions,
      );
    }

    final bounds = LatLngBounds.fromPoints(points);
    final hasSpan = (bounds.north - bounds.south).abs() > 1e-6 ||
        (bounds.east - bounds.west).abs() > 1e-6;
    if (!hasSpan) {
      return MapOptions(
        initialCenter: points.first,
        initialZoom: 11,
        interactionOptions: interactionOptions,
      );
    }

    return MapOptions(
      initialCameraFit: CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.all(36),
        maxZoom: 12,
      ),
      interactionOptions: interactionOptions,
    );
  }

  void _openFullScreenMap(LocationGroup group) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => _FullScreenMapPage(
          group: group,
          mapOptions: _buildMapOptions(group.providers, interactive: true),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;

    return Scaffold(
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: _showSplash
            ? _SplashView(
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
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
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
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                    IconButton(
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
                                  const _SkeletonLoadingView(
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
                    );
                  },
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
                            onPressed: _loading
                                ? null
                                : () {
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
                  onSubmitted: _loading ? null : (v) => _runLookup(customIp: v),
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
                      disabledBackgroundColor:
                          const Color(0xFF064E3B).withValues(alpha: 0.45),
                      disabledForegroundColor: Colors.white70,
                    ),
                    onPressed: _loading
                        ? null
                        : () {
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
                    onPressed: _loading
                        ? null
                        : () => _runLookup(customIp: _ipController.text),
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
        _DetectedIpCard(
          primaryIp: result.detectedIp,
          selfIpv4: result.isCustomLookup ? null : effectiveSelfIpv4,
          selfIpv6: result.isCustomLookup ? null : effectiveSelfIpv6,
          isCustomLookup: result.isCustomLookup,
          onSelectIp: _loading ? null : (ip) => _runLookup(customIp: ip),
          onResetToSelf:
              (_loading || !result.isCustomLookup) ? null : () => _runLookup(),
        ),
        const SizedBox(height: 10),
        _StatTile(
          label: 'Geo Consensus',
          value: result.consensusSummary,
          icon: Icons.verified_user_outlined,
          iconColor: const Color(0xFF059669),
          iconBgColor: const Color(0xFFECFDF5),
          iconBorderColor: const Color(0xFFD1FAE5),
        ),
        if (result.asnSummary != null) ...[
          const SizedBox(height: 10),
          _StatTile(
            label: 'ASN & Owner',
            value: result.asnSummary!,
            icon: Icons.router_outlined,
            iconColor: const Color(0xFFD97706),
            iconBgColor: const Color(0xFFFFFBEB),
            iconBorderColor: const Color(0xFFFEF3C7),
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
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: group.providers.first.color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            group.displayLocation,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: mapHeight,
                    child: RepaintBoundary(
                      child: ClipRect(
                        child: Stack(
                          children: [
                            FlutterMap(
                              key: ValueKey(
                                '${result.lookupSeq}:${result.detectedIp}:${group.displayLocation}:${group.providers.map((p) => '${p.latitude!.toStringAsFixed(4)},${p.longitude!.toStringAsFixed(4)}').join('|')}',
                              ),
                              options: _buildMapOptions(
                                group.providers,
                                interactive: false,
                              ),
                              children: [
                                TileLayer(
                                  urlTemplate:
                                      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
                                  userAgentPackageName:
                                      'com.example.ip_geo_triangulator',
                                ),
                                MarkerLayer(
                                  markers: [
                                    for (final p in group.providers)
                                      Marker(
                                        point: p.latLng!,
                                        width: 30,
                                        height: 30,
                                        child: Icon(
                                          Icons.location_on,
                                          color: p.color,
                                          size: 26,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            Positioned(
                              top: 8,
                              right: 8,
                              child: Material(
                                color: const Color(0xEBFFFFFF),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  side: const BorderSide(
                                    color: Color(0xFFE2E8F0),
                                  ),
                                ),
                                elevation: 1,
                                shadowColor: Colors.black26,
                                child: IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(
                                    Icons.fullscreen,
                                    size: 20,
                                    color: Color(0xFF0F172A),
                                  ),
                                  tooltip: 'Open interactive map',
                                  onPressed: () => _openFullScreenMap(group),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  _CollapsibleSection(
                    key: ValueKey(
                      'providers:${result.lookupSeq}:${group.displayLocation}',
                    ),
                    initiallyExpanded: true,
                    title: 'Providers (${group.providers.length})',
                    children: [
                      for (final est in group.providers)
                        _ProviderRow(
                          icon: Icons.check_circle,
                          iconColor: est.color,
                          title: est.providerName,
                          subtitle:
                              '${est.latitude!.toStringAsFixed(4)}, ${est.longitude!.toStringAsFixed(4)}'
                              '${est.asnOwnerDisplay != null ? ' · ${est.asnOwnerDisplay}' : ''}',
                          subtitleColor: const Color(0xFF64748B),
                          latencyMs: est.latencyMs,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        if (result.failedProviders.isNotEmpty)
          Card(
            child: _CollapsibleSection(
              key: ValueKey('unavailable:${result.lookupSeq}'),
              initiallyExpanded: locationGroups.isEmpty,
              leadingIcon: Icons.error_outline,
              leadingColor: const Color(0xFFDC2626),
              title: 'Unavailable (${result.failedProviders.length})',
              children: [
                for (final est in result.failedProviders)
                  _ProviderRow(
                    icon: Icons.cancel_outlined,
                    iconColor: const Color(0xFFEF4444),
                    title: est.providerName,
                    subtitle: est.error ?? 'Unavailable',
                    subtitleColor: const Color(0xFFDC2626),
                    latencyMs: est.latencyMs,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _CollapsibleSection extends StatefulWidget {
  final bool initiallyExpanded;
  final IconData? leadingIcon;
  final Color? leadingColor;
  final String title;
  final List<Widget> children;

  const _CollapsibleSection({
    super.key,
    required this.initiallyExpanded,
    this.leadingIcon,
    this.leadingColor,
    required this.title,
    required this.children,
  });

  @override
  State<_CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<_CollapsibleSection>
    with SingleTickerProviderStateMixin {
  late bool _expanded;
  late final AnimationController _controller;
  late final Animation<double> _sizeFactor;
  late final Animation<double> _chevronTurns;
  late Widget _cachedBody;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
      value: _expanded ? 1.0 : 0.0,
    );
    _sizeFactor = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _chevronTurns = Tween<double>(begin: 0.0, end: 0.5).animate(_sizeFactor);
    _cachedBody = _buildCachedBody();
  }

  Widget _buildCachedBody() {
    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: widget.children,
        ),
      ),
    );
  }

  @override
  void didUpdateWidget(covariant _CollapsibleSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.children, widget.children)) {
      _cachedBody = _buildCachedBody();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
      if (_expanded) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: _toggle,
          borderRadius: const BorderRadius.vertical(
            bottom: Radius.circular(16),
          ),
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  if (widget.leadingIcon != null) ...[
                    Icon(
                      widget.leadingIcon,
                      size: 16,
                      color: widget.leadingColor ?? const Color(0xFF475569),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                  RotationTransition(
                    turns: _chevronTurns,
                    child: const Icon(
                      Icons.expand_more,
                      size: 18,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SizeTransition(
          sizeFactor: _sizeFactor,
          alignment: Alignment.topCenter,
          child: _cachedBody,
        ),
      ],
    );
  }
}

class _ProviderRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final Color subtitleColor;
  final int latencyMs;

  const _ProviderRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.subtitleColor,
    required this.latencyMs,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        children: [
          Icon(icon, color: iconColor, size: 15),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: subtitleColor,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$latencyMs ms',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullScreenMapPage extends StatelessWidget {
  final LocationGroup group;
  final MapOptions mapOptions;

  const _FullScreenMapPage({
    required this.group,
    required this.mapOptions,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        surfaceTintColor: Colors.transparent,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
        title: Text(
          group.displayLocation,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Color(0xFF0F172A),
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: FlutterMap(
              options: mapOptions,
              children: [
                TileLayer(
                  urlTemplate:
                      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
                  userAgentPackageName: 'com.example.ip_geo_triangulator',
                ),
                MarkerLayer(
                  markers: [
                    for (final p in group.providers)
                      Marker(
                        point: p.latLng!,
                        width: 34,
                        height: 34,
                        child: Tooltip(
                          message:
                              '${p.providerName}\n${p.latitude!.toStringAsFixed(4)}, ${p.longitude!.toStringAsFixed(4)}',
                          child: Icon(
                            Icons.location_on,
                            color: p.color,
                            size: 30,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: SafeArea(
              top: false,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final p in group.providers)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: const Color(0xFFF8FAFC),
                      side: const BorderSide(color: Color(0xFFE2E8F0)),
                      avatar: CircleAvatar(backgroundColor: p.color, radius: 5),
                      label: Text(
                        p.providerName,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetectedIpCard extends StatelessWidget {
  final String primaryIp;
  final String? selfIpv4;
  final String? selfIpv6;
  final bool isCustomLookup;
  final ValueChanged<String>? onSelectIp;
  final VoidCallback? onResetToSelf;

  const _DetectedIpCard({
    required this.primaryIp,
    required this.selfIpv4,
    required this.selfIpv6,
    required this.isCustomLookup,
    required this.onSelectIp,
    this.onResetToSelf,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <({String tag, String value, bool active, VoidCallback? onTap})>[];

    if (isCustomLookup) {
      rows.add((
        tag: primaryIp.contains(':') ? 'IPv6' : 'IPv4',
        value: primaryIp,
        active: true,
        onTap: null,
      ));
    } else {
      final hasDualStack = selfIpv4 != null &&
          selfIpv4!.isNotEmpty &&
          selfIpv6 != null &&
          selfIpv6!.isNotEmpty &&
          selfIpv4 != selfIpv6;

      if (selfIpv4 != null && selfIpv4!.isNotEmpty) {
        rows.add((
          tag: 'IPv4',
          value: selfIpv4!,
          active: primaryIp == selfIpv4,
          onTap: (hasDualStack && primaryIp != selfIpv4 && onSelectIp != null)
              ? () => onSelectIp!(selfIpv4!)
              : null,
        ));
      }

      if (selfIpv6 != null &&
          selfIpv6!.isNotEmpty &&
          selfIpv6 != selfIpv4) {
        rows.add((
          tag: 'IPv6',
          value: selfIpv6!,
          active: primaryIp == selfIpv6,
          onTap: (hasDualStack && primaryIp != selfIpv6 && onSelectIp != null)
              ? () => onSelectIp!(selfIpv6!)
              : null,
        ));
      }

      if (rows.isEmpty) {
        rows.add((
          tag: primaryIp.contains(':') ? 'IPv6' : 'IPv4',
          value: primaryIp,
          active: true,
          onTap: null,
        ));
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDFA),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: const Color(0xFFCCFBF1)),
                ),
                child: const Icon(
                  Icons.dns_outlined,
                  size: 14,
                  color: Color(0xFF0F766E),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCustomLookup ? 'Target IP' : 'Detected IP',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
              if (isCustomLookup && onResetToSelf != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF065F46),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onResetToSelf,
                  icon: const Icon(Icons.my_location, size: 14),
                  label: const Text('Local', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _ipRow(
              rows[i].tag,
              rows[i].value,
              rows[i].active,
              rows[i].onTap,
            ),
          ],
        ],
      ),
    );
  }

  Widget _ipRow(
    String tag,
    String value,
    bool active,
    VoidCallback? onTap,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFF8FAFC) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: active ? Border.all(color: const Color(0xFFE2E8F0)) : null,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: active
                    ? const Color(0xFFF0FDFA)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(6),
                border: active
                    ? Border.all(color: const Color(0xFFCCFBF1))
                    : null,
              ),
              child: Text(
                tag,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? const Color(0xFF0F766E)
                      : const Color(0xFF64748B),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? const Color(0xFF0F172A)
                      : const Color(0xFF64748B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color iconColor;
  final Color iconBgColor;
  final Color iconBorderColor;

  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.iconBorderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: iconBgColor,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: iconBorderColor),
            ),
            child: Icon(icon, size: 16, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SplashView extends StatelessWidget {
  final bool iconReady;

  const _SplashView({super.key, this.iconReady = true});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: double.infinity,
      color: const Color(0xFFF8FAFC),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: iconReady ? 1.0 : 0.0,
              child: Container(
                width: 112,
                height: 112,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.07),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(25),
                  child: Image.asset(
                    'assets/images/app_icon.png',
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const ColoredBox(
                      color: Colors.white,
                      child: Icon(
                        Icons.radar,
                        size: 56,
                        color: Color(0xFF0D9488),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              'IPGeo',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 20),
            const SizedBox(
              width: 120,
              child: ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(4)),
                child: LinearProgressIndicator(
                  minHeight: 2.5,
                  color: Color(0xFF0D9488),
                  backgroundColor: Color(0xFFE2E8F0),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SkeletonLoadingView extends StatefulWidget {
  const _SkeletonLoadingView({super.key});

  @override
  State<_SkeletonLoadingView> createState() => _SkeletonLoadingViewState();
}

class _SkeletonLoadingViewState extends State<_SkeletonLoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildDetectedIpSkeleton(t),
            const SizedBox(height: 10),
            _buildStatTileSkeleton(t, labelWidth: 92, valueWidth: 220),
            const SizedBox(height: 10),
            _buildStatTileSkeleton(t, labelWidth: 84, valueWidth: 180),
            const SizedBox(height: 14),
            _buildLocationCardSkeleton(t),
          ],
        );
      },
    );
  }

  Widget _buildDetectedIpSkeleton(double t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ShimmerBox(t: t, width: 24, height: 24, radius: 7),
              const SizedBox(width: 8),
              _ShimmerBox(t: t, width: 72, height: 10, radius: 5),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                _ShimmerBox(t: t, width: 34, height: 18, radius: 6),
                const Spacer(),
                _ShimmerBox(t: t, width: 128, height: 14, radius: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatTileSkeleton(
    double t, {
    required double labelWidth,
    required double valueWidth,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          _ShimmerBox(t: t, width: 30, height: 30, radius: 9),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ShimmerBox(t: t, width: labelWidth, height: 10, radius: 5),
                const SizedBox(height: 6),
                _ShimmerBox(t: t, width: valueWidth, height: 14, radius: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationCardSkeleton(double t) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                _ShimmerBox(t: t, width: 10, height: 10, radius: 5),
                const SizedBox(width: 8),
                _ShimmerBox(t: t, width: 190, height: 13, radius: 6),
              ],
            ),
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              _ShimmerBox(
                t: t,
                width: double.infinity,
                height: 240,
                radius: 0,
                baseColor: const Color(0xFFF1F5F9),
                highlightColor: const Color(0xFFF8FAFC),
              ),
              Icon(
                Icons.map_outlined,
                size: 44,
                color: const Color(0xFF94A3B8).withValues(alpha: 0.35),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: _ShimmerBox(t: t, width: 96, height: 11, radius: 5),
          ),
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
              child: Row(
                children: [
                  _ShimmerBox(t: t, width: 15, height: 15, radius: 8),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ShimmerBox(
                          t: t,
                          width: 85 + (i % 3) * 20,
                          height: 12,
                          radius: 6,
                        ),
                        const SizedBox(height: 5),
                        _ShimmerBox(t: t, width: 195, height: 10, radius: 5),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _ShimmerBox(t: t, width: 40, height: 10, radius: 5),
                ],
              ),
            ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _ShimmerBox extends StatelessWidget {
  final double t;
  final double width;
  final double height;
  final double radius;
  final Color baseColor;
  final Color highlightColor;

  const _ShimmerBox({
    required this.t,
    required this.width,
    required this.height,
    this.radius = 6,
    this.baseColor = const Color(0xFFE2E8F0),
    this.highlightColor = const Color(0xFFF1F5F9),
  });

  @override
  Widget build(BuildContext context) {
    final slide = (t * 3.0) - 1.5;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment(slide - 1.0, -0.2),
          end: Alignment(slide + 1.0, 0.2),
          colors: [
            baseColor,
            highlightColor,
            baseColor,
          ],
          stops: const [0.1, 0.5, 0.9],
        ),
      ),
    );
  }
}


