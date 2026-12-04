import 'package:flutter/foundation.dart' show kIsWeb;

enum TrustTier { high, standard }

class ProviderProfile {
  final String name;
  final TrustTier tier;
  final bool webSupported;

  const ProviderProfile(
    this.name,
    this.tier, {
    this.webSupported = true,
  });

  double get weight => tier == TrustTier.high
      ? ProviderProfiles.highTrustWeight
      : ProviderProfiles.standardWeight;
}

class ProviderProfiles {
  static const double highTrustWeight = 3.0;
  static const double standardWeight = 1.0;

  /// Test hook to simulate Web vs Android provider sets in VM unit tests.
  static bool? debugOverridePlatformIsWeb;

  static const List<ProviderProfile> all = [
    ProviderProfile('ipwho.is', TrustTier.standard),
    ProviderProfile('GeoJS', TrustTier.high),
    ProviderProfile('ipapi.co', TrustTier.standard),
    ProviderProfile('FreeIPAPI', TrustTier.standard),
    ProviderProfile('IP.SB', TrustTier.high),
    ProviderProfile('IPinfo.io', TrustTier.standard),
    ProviderProfile('IP2Location.io', TrustTier.standard),
    ProviderProfile('IPLocate.io', TrustTier.standard),
    ProviderProfile('IPQuery.io', TrustTier.standard),
    ProviderProfile('ip.guide', TrustTier.high),
    ProviderProfile('ip-api.com', TrustTier.high, webSupported: false),
  ];

  static final Map<String, ProviderProfile> _byName = {
    for (final profile in all) profile.name: profile,
  };

  static List<ProviderProfile> get active {
    final isWeb = debugOverridePlatformIsWeb ?? kIsWeb;
    if (!isWeb) return all;
    return all.where((p) => p.webSupported).toList(growable: false);
  }

  static double weightOf(String providerName) {
    return _byName[providerName]?.weight ?? standardWeight;
  }

  static bool isHighTrust(String providerName) {
    return _byName[providerName]?.tier == TrustTier.high;
  }
}
