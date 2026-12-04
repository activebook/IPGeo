import 'package:latlong2/latlong.dart';

import '../models/geo_models.dart';

class LocationConsensus {
  static const double maxGroupSpreadKm = 100.0;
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
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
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

  static double distanceKm(LatLng a, LatLng b) {
    return _distance.as(LengthUnit.Kilometer, a, b);
  }

  static List<LocationGroup> rank(List<LocationGroup> groups) {
    final sorted = [...groups];
    sorted.sort((a, b) {
      final aRuledOut = a.verdict == ClusterVerdict.ruledOut ? 1 : 0;
      final bRuledOut = b.verdict == ClusterVerdict.ruledOut ? 1 : 0;
      if (aRuledOut != bRuledOut) return aRuledOut.compareTo(bRuledOut);

      final aVerified = a.verdict == ClusterVerdict.verified ? 0 : 1;
      final bVerified = b.verdict == ClusterVerdict.verified ? 0 : 1;
      if (aVerified != bVerified) return aVerified.compareTo(bVerified);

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
  }) {
    if (groups.isEmpty) return ConsensusConfidence.low;
    if (verified || groups.any((g) => g.verdict == ClusterVerdict.verified)) {
      return ConsensusConfidence.high;
    }
    if (groups.length == 1) return ConsensusConfidence.high;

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

  static List<LocationGroup> group(List<ProviderEstimate> valid) {
    final sorted = [...valid]
      ..sort((a, b) => _specificityScore(b).compareTo(_specificityScore(a)));
    final groups = <LocationGroup>[];

    for (final est in sorted) {
      var matchIdx = -1;
      for (var i = 0; i < groups.length; i++) {
        if (isCompatible(groups[i], est)) {
          matchIdx = i;
          break;
        }
      }
      if (matchIdx != -1) {
        final match = groups[matchIdx];
        final updatedProviders = [...match.providers, est];
        final estCity = est.city ?? '';
        final estRegion = est.region ?? '';
        final estCountry = est.country ?? '';

        var nextCity = match.city;
        var nextRegion = match.region;
        var nextCountry = match.country;
        if (nextCity.isEmpty && estCity.isNotEmpty) {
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
        final parts = <String>[
          if (nextCity.isNotEmpty) nextCity,
          if (nextRegion.isNotEmpty) nextRegion,
          if (nextCountry.isNotEmpty) nextCountry,
        ];
        final nextDisplay =
            parts.isNotEmpty ? parts.join(', ') : match.displayLocation;

        groups[matchIdx] = LocationGroup(
          city: nextCity,
          region: nextRegion,
          country: nextCountry,
          displayLocation: nextDisplay,
          providers: updatedProviders,
        );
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

    final ranked = rank(groups);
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
