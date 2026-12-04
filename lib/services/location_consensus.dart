import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/geo_models.dart';
import 'provider_profiles.dart';

enum TextMatch { strong, weak, none }

class PinVote {
  final LatLng? pin;
  final Set<int> pinMemberIdx;

  const PinVote({
    required this.pin,
    required this.pinMemberIdx,
  });
}

class LocationConsensus {
  static const double maxGroupSpreadKm = 100.0;
  static const double kPinClusterRadiusKm = 25.0;
  static const double kConflictDistanceKm = 500.0;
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

  static const Map<String, String> _caProvinceAliases = {
    'ab': 'alberta',
    'bc': 'british columbia',
    'mb': 'manitoba',
    'nb': 'new brunswick',
    'nl': 'newfoundland and labrador',
    'ns': 'nova scotia',
    'nt': 'northwest territories',
    'nu': 'nunavut',
    'on': 'ontario',
    'pe': 'prince edward island',
    'qc': 'quebec',
    'sk': 'saskatchewan',
    'yt': 'yukon',
  };

  static const Map<String, String> _auStateAliases = {
    'act': 'australian capital territory',
    'nsw': 'new south wales',
    'nt': 'northern territory',
    'qld': 'queensland',
    'sa': 'south australia',
    'tas': 'tasmania',
    'vic': 'victoria',
    'wa': 'western australia',
  };

  static const List<String> _leadingRegionWrappers = [
    'autonomous community of ',
    'community of ',
    'province of ',
    'region of ',
    'state of ',
    'city of ',
  ];

  static const List<String> _trailingRegionWrappers = [
    ' special administrative region',
    ' metropolitan city',
    ' autonomous region',
    ' special city',
    ' municipality',
    ' prefecture',
    ' metropolis',
    ' province',
    ' sar',
  ];

  static const Map<String, String> _cityAliases = {
    'new york city': 'new york',
    'nyc': 'new york',
    'washington d c': 'washington',
    'washington dc': 'washington',
    'frankfurt am main': 'frankfurt',
    'taipei city': 'taipei',
    'ciudad de mexico': 'mexico city',
    'cdmx': 'mexico city',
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
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String normalizeCountry(String raw) {
    final n = normalize(raw);
    return _countryAliases[n] ?? n;
  }

  static String normalizeRegion(String raw, {String? country}) {
    var n = normalize(raw);
    if (n.isEmpty) return '';

    for (final prefix in _leadingRegionWrappers) {
      if (n.startsWith(prefix)) {
        final stem = n.substring(prefix.length).trim();
        if (stem.isNotEmpty) {
          n = stem;
          break;
        }
      }
    }
    for (final suffix in _trailingRegionWrappers) {
      if (n.endsWith(suffix)) {
        final stem = n.substring(0, n.length - suffix.length).trim();
        if (stem.isNotEmpty) {
          n = stem;
          break;
        }
      }
    }

    final normCountry = country == null ? '' : normalizeCountry(country);
    if (normCountry.isEmpty || normCountry == 'united states') {
      return _usStateAliases[n] ?? n;
    }
    if (normCountry == 'canada') {
      return _caProvinceAliases[n] ?? n;
    }
    if (normCountry == 'australia') {
      return _auStateAliases[n] ?? n;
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

  static TextMatch textMatch(LocationGroup g, ProviderEstimate e) {
    final gCountry = normalizeCountry(g.country);
    final eCountry = normalizeCountry(e.country ?? '');
    if (gCountry.isNotEmpty &&
        eCountry.isNotEmpty &&
        !areSimilar(gCountry, eCountry)) {
      return TextMatch.none;
    }

    final effectiveCountry = eCountry.isNotEmpty ? eCountry : gCountry;
    final gRegion = normalizeRegion(g.region, country: effectiveCountry);
    final eRegion = normalizeRegion(e.region ?? '', country: effectiveCountry);
    if (gRegion.isNotEmpty &&
        eRegion.isNotEmpty &&
        !areSimilar(gRegion, eRegion)) {
      return TextMatch.none;
    }

    final gCity = normalizeCity(g.city);
    final eCity = normalizeCity(e.city ?? '');
    if (gCity.isNotEmpty && eCity.isNotEmpty && !areSimilar(gCity, eCity)) {
      return TextMatch.none;
    }

    final hasSharedField = (gCity.isNotEmpty && eCity.isNotEmpty) ||
        (gRegion.isNotEmpty && eRegion.isNotEmpty) ||
        (gCountry.isNotEmpty && eCountry.isNotEmpty);
    if (!hasSharedField) {
      return TextMatch.none;
    }

    if (gCity.isNotEmpty &&
        eCity.isNotEmpty &&
        gRegion.isNotEmpty &&
        eRegion.isNotEmpty) {
      return TextMatch.strong;
    }
    return TextMatch.weak;
  }

  static double? _minDistanceToGroupKm(LocationGroup g, LatLng pt) {
    var best = double.infinity;
    var found = false;
    final anchor = g.anchorLatLng;
    if (anchor != null) {
      best = distanceKm(anchor, pt);
      found = true;
    }
    for (final p in g.providers) {
      final memberPt = p.latLng;
      if (memberPt == null) continue;
      final d = distanceKm(memberPt, pt);
      if (d < best) best = d;
      found = true;
    }
    return found ? best : null;
  }

  static bool isCompatible(LocationGroup g, ProviderEstimate est) {
    final match = textMatch(g, est);
    if (match == TextMatch.none) return false;
    if (match == TextMatch.strong) return true;

    final eLatLng = est.latLng;
    if (eLatLng == null) return true;
    final minDist = _minDistanceToGroupKm(g, eLatLng);
    if (minDist == null) return true;
    return minDist <= maxGroupSpreadKm;
  }

  static int _decimalDigits(double value) {
    final s = value.toString();
    if (s.contains('e') || s.contains('E')) {
      final parts = s.toLowerCase().split('e');
      final mantissa = parts[0];
      final exp = int.tryParse(parts[1]) ?? 0;
      final dotIdx = mantissa.indexOf('.');
      final fracLen = dotIdx == -1
          ? 0
          : mantissa
              .substring(dotIdx + 1)
              .replaceFirst(RegExp(r'0+$'), '')
              .length;
      return exp < 0 ? fracLen + (-exp) : math.max(0, fracLen - exp);
    }
    final dot = s.indexOf('.');
    if (dot == -1) return 0;
    final frac = s.substring(dot + 1).replaceFirst(RegExp(r'0+$'), '');
    return frac.length;
  }

  static int _coordPrecision(LatLng pt) {
    return _decimalDigits(pt.latitude) + _decimalDigits(pt.longitude);
  }

  static LatLng? _circularMean(List<LatLng> pts) {
    if (pts.isEmpty) return null;
    if (pts.length == 1) return pts.first;

    var latSum = 0.0;
    var sinLngSum = 0.0;
    var cosLngSum = 0.0;
    for (final p in pts) {
      latSum += p.latitude;
      final rad = p.longitude * math.pi / 180.0;
      sinLngSum += math.sin(rad);
      cosLngSum += math.cos(rad);
    }

    final avgLat = latSum / pts.length;
    final avgLng = (sinLngSum.abs() < 1e-12 && cosLngSum.abs() < 1e-12)
        ? pts.first.longitude
        : math.atan2(sinLngSum, cosLngSum) * 180.0 / math.pi;
    return LatLng(avgLat, avgLng);
  }

  /// Unweighted majority pin within kPinClusterRadiusKm.
  /// Never consults ProviderProfiles.weightOf.
  static PinVote majorityPin(List<ProviderEstimate> members) {
    final voters = <int>[
      for (var i = 0; i < members.length; i++)
        if (members[i].latLng != null && !members[i].isCoarse) i,
    ];
    if (voters.isEmpty) {
      final coarseIndices = <int>[
        for (var i = 0; i < members.length; i++)
          if (members[i].latLng != null) i,
      ];
      if (coarseIndices.isEmpty) {
        return const PinVote(pin: null, pinMemberIdx: {});
      }
      final pts = [for (final i in coarseIndices) members[i].latLng!];
      return PinVote(
        pin: _circularMean(pts),
        pinMemberIdx: coarseIndices.toSet(),
      );
    }

    Set<int>? bestSupport;
    var bestCount = -1;
    var bestPrecision = -1;
    var bestMinName = '';

    for (final seedIdx in voters) {
      final seedPt = members[seedIdx].latLng!;
      final support = <int>{seedIdx};
      for (final otherIdx in voters) {
        if (otherIdx == seedIdx) continue;
        if (distanceKm(seedPt, members[otherIdx].latLng!) <=
            kPinClusterRadiusKm) {
          support.add(otherIdx);
        }
      }

      final count = support.length;
      var maxPrecision = 0;
      var minName = members[seedIdx].providerName;
      for (final idx in support) {
        final prec = _coordPrecision(members[idx].latLng!);
        if (prec > maxPrecision) maxPrecision = prec;
        final name = members[idx].providerName;
        if (name.compareTo(minName) < 0) minName = name;
      }

      final isBetter = bestSupport == null ||
          count > bestCount ||
          (count == bestCount &&
              (maxPrecision > bestPrecision ||
                  (maxPrecision == bestPrecision &&
                      minName.compareTo(bestMinName) < 0)));
      if (isBetter) {
        bestSupport = support;
        bestCount = count;
        bestPrecision = maxPrecision;
        bestMinName = minName;
      }
    }

    final winningSet = bestSupport!;
    final winningPts = [
      for (var i = 0; i < members.length; i++)
        if (winningSet.contains(i)) members[i].latLng!,
    ];
    return PinVote(
      pin: _circularMean(winningPts),
      pinMemberIdx: winningSet,
    );
  }

  static int _specificityScore(ProviderEstimate est) {
    var score = 0;
    final c = normalizeCountry(est.country ?? '');
    if (c.isNotEmpty) score += 2;
    if (normalizeRegion(est.region ?? '', country: c).isNotEmpty) {
      score += 4;
    }
    if (normalizeCity(est.city ?? '').isNotEmpty) score += 8;
    if ((est.country?.trim().length ?? 0) > 3) score += 1;
    return score;
  }

  static double distanceKm(LatLng a, LatLng b) {
    return _distance.as(LengthUnit.Kilometer, a, b);
  }

  static int _verdictPriority(ClusterVerdict verdict) {
    return switch (verdict) {
      ClusterVerdict.verified => 0,
      ClusterVerdict.likely => 1,
      _ => 2,
    };
  }

  static List<LocationGroup> rank(List<LocationGroup> groups) {
    final sorted = [...groups];
    sorted.sort((a, b) {
      final aRuledOut = a.verdict == ClusterVerdict.ruledOut ? 1 : 0;
      final bRuledOut = b.verdict == ClusterVerdict.ruledOut ? 1 : 0;
      if (aRuledOut != bRuledOut) return aRuledOut.compareTo(bRuledOut);

      final verdictCmp =
          _verdictPriority(a.verdict).compareTo(_verdictPriority(b.verdict));
      if (verdictCmp != 0) return verdictCmp;

      final weightDiff = b.totalWeight - a.totalWeight;
      if (weightDiff.abs() > 1e-9) {
        return weightDiff > 0 ? 1 : -1;
      }

      final countCmp = b.providers.length.compareTo(a.providers.length);
      if (countCmp != 0) return countCmp;

      return a.displayLocation
          .toLowerCase()
          .compareTo(b.displayLocation.toLowerCase());
    });
    return sorted;
  }

  static bool hasConflict(List<LocationGroup> groups) {
    final nonRuledOut = groups
        .where((g) => g.verdict != ClusterVerdict.ruledOut)
        .toList();
    if (nonRuledOut.length < 2) return false;
    for (var i = 0; i < nonRuledOut.length; i++) {
      final a = nonRuledOut[i].anchorLatLng;
      if (a == null) continue;
      for (var j = i + 1; j < nonRuledOut.length; j++) {
        final b = nonRuledOut[j].anchorLatLng;
        if (b == null) continue;
        if (distanceKm(a, b) > kConflictDistanceKm) {
          return true;
        }
      }
    }
    return false;
  }

  static ConsensusConfidence confidence(
    List<LocationGroup> groups, {
    required bool verified,
    bool likely = false,
  }) {
    if (groups.isEmpty) return ConsensusConfidence.low;
    if (verified || groups.any((g) => g.verdict == ClusterVerdict.verified)) {
      return ConsensusConfidence.high;
    }
    if (groups.length == 1) return ConsensusConfidence.high;
    if (likely || groups.any((g) => g.verdict == ClusterVerdict.likely)) {
      return ConsensusConfidence.medium;
    }

    final ranked = rank(groups);
    final nonRuledOut = ranked
        .where((g) => g.verdict != ClusterVerdict.ruledOut)
        .toList();
    if (nonRuledOut.isEmpty) return ConsensusConfidence.low;

    final totalWeight =
        nonRuledOut.fold<double>(0.0, (sum, g) => sum + g.totalWeight);
    final share =
        totalWeight > 0 ? nonRuledOut.first.totalWeight / totalWeight : 0.0;

    if (hasConflict(groups) || share < 0.5) {
      return ConsensusConfidence.low;
    }
    if (share >= 0.75) {
      return ConsensusConfidence.high;
    }
    return ConsensusConfidence.medium;
  }

  static String _rebuildDisplay(
    String city,
    String region,
    String country,
    String fallback,
  ) {
    final parts = <String>[
      if (city.isNotEmpty) city,
      if (region.isNotEmpty) region,
      if (country.isNotEmpty) country,
    ];
    return parts.isNotEmpty ? parts.join(', ') : fallback;
  }

  static LocationGroup _appendToGroup(
    LocationGroup group,
    ProviderEstimate est, {
    bool updateLabels = true,
  }) {
    if (!updateLabels) {
      return group.copyWith(providers: [...group.providers, est]);
    }
    final estCity = (est.city ?? '').trim();
    final estRegion = (est.region ?? '').trim();
    final estCountry = (est.country ?? '').trim();

    var nextCity = group.city;
    var nextRegion = group.region;
    var nextCountry = group.country;
    if (nextCity.isEmpty && estCity.isNotEmpty && normalizeCity(estCity).isNotEmpty) {
      nextCity = estCity;
    }
    if ((nextRegion.isEmpty && estRegion.isNotEmpty) ||
        (nextRegion.length <= 3 && estRegion.length > 3)) {
      nextRegion = estRegion;
    }
    if ((nextCountry.isEmpty && estCountry.isNotEmpty) ||
        (nextCountry.length <= 3 && estCountry.length > 3)) {
      nextCountry = estCountry;
    }
    final nextDisplay = _rebuildDisplay(
      nextCity,
      nextRegion,
      nextCountry,
      group.displayLocation,
    );
    return LocationGroup(
      city: nextCity,
      region: nextRegion,
      country: nextCountry,
      displayLocation: nextDisplay,
      providers: [...group.providers, est],
    );
  }

  static int _pickHeaviestCandidate(
    List<LocationGroup> groups,
    List<int> indices,
  ) {
    var bestIdx = indices.first;
    for (final idx in indices.skip(1)) {
      final cand = groups[idx];
      final best = groups[bestIdx];
      final wDiff = cand.totalWeight - best.totalWeight;
      if (wDiff.abs() > 1e-9) {
        if (wDiff > 0) bestIdx = idx;
        continue;
      }
      if (cand.providers.length > best.providers.length) {
        bestIdx = idx;
      }
    }
    return bestIdx;
  }

  static List<LocationGroup> group(List<ProviderEstimate> valid) {
    if (valid.isEmpty) return const [];

    final cityEstimates = <ProviderEstimate>[];
    final coarseEstimates = <ProviderEstimate>[];
    final unnamedEstimates = <ProviderEstimate>[];

    for (final est in valid) {
      final c = normalizeCountry(est.country ?? '');
      final t = normalizeCity(est.city ?? '');
      if (t.isNotEmpty) {
        cityEstimates.add(est);
      } else if (c.isNotEmpty) {
        coarseEstimates.add(est);
      } else {
        unnamedEstimates.add(est);
      }
    }

    cityEstimates.sort((a, b) {
      final specCmp = _specificityScore(b).compareTo(_specificityScore(a));
      if (specCmp != 0) return specCmp;
      final wDiff = ProviderProfiles.weightOf(b.providerName) -
          ProviderProfiles.weightOf(a.providerName);
      if (wDiff.abs() > 1e-9) return wDiff > 0 ? 1 : -1;
      return a.providerName.compareTo(b.providerName);
    });

    // Phase 1: Name Identity Grouping (city-level only)
    var cityGroups = <LocationGroup>[];
    for (final est in cityEstimates) {
      var strongIdx = -1;
      final weakIndices = <int>[];

      for (var i = 0; i < cityGroups.length; i++) {
        final match = textMatch(cityGroups[i], est);
        if (match == TextMatch.strong) {
          strongIdx = i;
          break;
        }
        if (match == TextMatch.weak) {
          weakIndices.add(i);
        }
      }

      if (strongIdx != -1) {
        cityGroups[strongIdx] = _appendToGroup(cityGroups[strongIdx], est);
        continue;
      }

      var weakTargetIdx = -1;
      if (weakIndices.isNotEmpty) {
        final estLatLng = est.latLng;
        if (estLatLng == null) {
          weakTargetIdx = _pickHeaviestCandidate(cityGroups, weakIndices);
        } else {
          var bestDist = double.infinity;
          final nullAnchorWeak = <int>[];
          for (final idx in weakIndices) {
            final d = _minDistanceToGroupKm(cityGroups[idx], estLatLng);
            if (d == null) {
              nullAnchorWeak.add(idx);
              continue;
            }
            if (d <= maxGroupSpreadKm && d < bestDist) {
              bestDist = d;
              weakTargetIdx = idx;
            }
          }
          if (weakTargetIdx == -1 && nullAnchorWeak.isNotEmpty) {
            weakTargetIdx = _pickHeaviestCandidate(cityGroups, nullAnchorWeak);
          }
        }
      }

      if (weakTargetIdx != -1) {
        cityGroups[weakTargetIdx] =
            _appendToGroup(cityGroups[weakTargetIdx], est);
      } else {
        final estCity = (est.city ?? '').trim();
        final estRegion = (est.region ?? '').trim();
        final estCountry = (est.country ?? '').trim();
        cityGroups.add(
          LocationGroup(
            city: estCity,
            region: estRegion,
            country: estCountry,
            displayLocation: _rebuildDisplay(
              estCity,
              estRegion,
              estCountry,
              est.displayLocation,
            ),
            providers: [est],
          ),
        );
      }
    }

    // Phase 2: Naming Variation Merge (repeat until convergence)
    var merged = true;
    while (merged) {
      merged = false;
      cityGroups = rank(cityGroups);
      for (var i = 0; i < cityGroups.length && !merged; i++) {
        final a = cityGroups[i];
        final aCountry = normalizeCountry(a.country);
        final aAnchor = a.anchorLatLng;
        if (aCountry.isEmpty || aAnchor == null) continue;
        final aRegion = normalizeRegion(a.region, country: aCountry);
        final aCity = normalizeCity(a.city);

        for (var j = i + 1; j < cityGroups.length; j++) {
          final b = cityGroups[j];
          final bCountry = normalizeCountry(b.country);
          final bAnchor = b.anchorLatLng;
          if (bCountry.isEmpty || bAnchor == null) continue;
          if (!areSimilar(aCountry, bCountry)) continue;
          if (distanceKm(aAnchor, bAnchor) > kPinClusterRadiusKm) continue;

          final bRegion = normalizeRegion(b.region, country: bCountry);
          final bCity = normalizeCity(b.city);

          final sameCity =
              aCity.isNotEmpty && bCity.isNotEmpty && areSimilar(aCity, bCity);
          final sameRegion = aRegion.isNotEmpty &&
              bRegion.isNotEmpty &&
              areSimilar(aRegion, bRegion);
          if (!sameCity && !sameRegion) continue;

          final pair = rank([a, b]);
          final winner = pair[0];
          final loser = pair[1];
          var nextCountry = winner.country;
          if ((nextCountry.isEmpty && loser.country.isNotEmpty) ||
              (nextCountry.length <= 3 && loser.country.length > 3)) {
            nextCountry = loser.country;
          }
          final nextDisplay = _rebuildDisplay(
            winner.city,
            winner.region,
            nextCountry,
            winner.displayLocation,
          );
          cityGroups[i] = LocationGroup(
            city: winner.city,
            region: winner.region,
            country: nextCountry,
            displayLocation: nextDisplay,
            providers: [...winner.providers, ...loser.providers],
          );
          cityGroups.removeAt(j);
          merged = true;
          break;
        }
      }
    }

    // Phase 3: Unambiguous Coarse Absorption
    final rankedCityGroups = rank(cityGroups);
    final coarseGroups = <LocationGroup>[];
    coarseEstimates.sort((a, b) => a.providerName.compareTo(b.providerName));

    for (final est in coarseEstimates) {
      final eCountry = normalizeCountry(est.country ?? '');
      final eRegion = normalizeRegion(est.region ?? '', country: eCountry);
      final coarseEst = est.copyWith(isCoarse: true);

      final countryMatches = <int>[
        for (var i = 0; i < rankedCityGroups.length; i++)
          if (areSimilar(
            normalizeCountry(rankedCityGroups[i].country),
            eCountry,
          ))
            i,
      ];

      final candidates = eRegion.isNotEmpty
          ? [
              for (final idx in countryMatches)
                if (areSimilar(
                  normalizeRegion(
                    rankedCityGroups[idx].region,
                    country: eCountry,
                  ),
                  eRegion,
                ))
                  idx,
            ]
          : countryMatches;

      var absorbedIdx = -1;
      if (candidates.length == 1) {
        absorbedIdx = candidates.first;
      } else if (candidates.length > 1 && coarseEst.latLng != null) {
        var bestDist = double.infinity;
        for (final idx in candidates) {
          final anchor = rankedCityGroups[idx].anchorLatLng;
          if (anchor == null) continue;
          final d = distanceKm(coarseEst.latLng!, anchor);
          if (d <= maxGroupSpreadKm && d < bestDist) {
            bestDist = d;
            absorbedIdx = idx;
          }
        }
      }

      if (absorbedIdx != -1) {
        rankedCityGroups[absorbedIdx] = _appendToGroup(
          rankedCityGroups[absorbedIdx],
          coarseEst,
          updateLabels: false,
        );
      } else {
        var coarseMatchIdx = -1;
        for (var i = 0; i < coarseGroups.length; i++) {
          final g = coarseGroups[i];
          final gCountry = normalizeCountry(g.country);
          if (!areSimilar(gCountry, eCountry)) continue;
          final gRegion = normalizeRegion(g.region, country: eCountry);
          if (gRegion == eRegion) {
            coarseMatchIdx = i;
            break;
          }
        }
        if (coarseMatchIdx != -1) {
          coarseGroups[coarseMatchIdx] =
              _appendToGroup(coarseGroups[coarseMatchIdx], coarseEst);
        } else {
          final estRegion = (est.region ?? '').trim();
          final estCountry = (est.country ?? '').trim();
          coarseGroups.add(
            LocationGroup(
              city: '',
              region: estRegion,
              country: estCountry,
              displayLocation: _rebuildDisplay(
                '',
                estRegion,
                estCountry,
                est.displayLocation,
              ),
              providers: [coarseEst],
            ),
          );
        }
      }
    }

    // Unnamed estimates: attach to nearest group within <= maxGroupSpreadKm, else own group
    final allGroups = rank([...rankedCityGroups, ...coarseGroups]);
    unnamedEstimates.sort((a, b) => a.providerName.compareTo(b.providerName));

    for (final est in unnamedEstimates) {
      var targetIdx = -1;
      final estLatLng = est.latLng;
      if (estLatLng != null) {
        var bestDist = double.infinity;
        for (var i = 0; i < allGroups.length; i++) {
          final anchor = allGroups[i].anchorLatLng;
          if (anchor == null) continue;
          final d = distanceKm(anchor, estLatLng);
          if (d <= maxGroupSpreadKm && d < bestDist) {
            bestDist = d;
            targetIdx = i;
          }
        }
      }
      if (targetIdx != -1) {
        allGroups[targetIdx] = _appendToGroup(
          allGroups[targetIdx],
          est,
          updateLabels: false,
        );
      } else {
        allGroups.add(
          LocationGroup(
            city: (est.city ?? '').trim(),
            region: (est.region ?? '').trim(),
            country: (est.country ?? '').trim(),
            displayLocation: est.displayLocation,
            providers: [est],
          ),
        );
      }
    }

    final ranked = rank(allGroups);
    return [
      for (var i = 0; i < ranked.length; i++)
        ranked[i].copyWith(originIndex: i),
    ];
  }

  static String summarize(List<LocationGroup> groups, int validCount) {
    if (groups.isEmpty || validCount == 0) return 'Unavailable';
    if (groups.length == 1) {
      final g = groups.first;
      return '${g.displayLocation} (${g.providers.length}/$validCount agree)';
    }

    final ranked = rank(groups);
    final nonRuledOut = ranked
        .where((g) => g.verdict != ClusterVerdict.ruledOut)
        .toList();
    final active = nonRuledOut.isNotEmpty ? nonRuledOut : ranked;

    final top = active.first;
    final totalWeight =
        active.fold<double>(0.0, (sum, g) => sum + g.totalWeight);

    String label;
    if (active.length >= 2 &&
        (top.totalWeight - active[1].totalWeight).abs() < 1e-9) {
      label = 'tie';
    } else {
      final share = totalWeight > 0 ? top.totalWeight / totalWeight : 0.0;
      label = share > 0.5 ? 'weighted majority' : 'weighted plurality';
    }
    return '${top.displayLocation} (${top.providers.length}/$validCount · $label)';
  }
}
