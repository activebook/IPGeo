// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import 'models/geo_models.dart';
import 'ui/home_page.dart';

export 'models/geo_models.dart';
export 'services/ip_geo_service.dart';
export 'services/latency_verifier.dart';
export 'services/location_consensus.dart';
export 'services/provider_profiles.dart';
export 'ui/home_page.dart';
export 'ui/responsive.dart';
export 'ui/widgets/cluster_map_card.dart';
export 'ui/widgets/collapsible_section.dart';
export 'ui/widgets/splash_and_skeleton.dart';
export 'ui/widgets/summary_cards.dart';

void main() {
  runApp(const IpGeolocationApp());
}

class IpGeolocationApp extends StatelessWidget {
  final LookupFn? lookupFn;
  final LookupStreamFn? lookupStreamFn;
  final LatencyVerifyFn? latencyVerifyFn;
  final Duration splashDuration;
  final TileProvider? tileProvider;

  const IpGeolocationApp({
    super.key,
    this.lookupFn,
    this.lookupStreamFn,
    this.latencyVerifyFn,
    this.splashDuration = const Duration(milliseconds: 1100),
    this.tileProvider,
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
        lookupStreamFn: lookupStreamFn,
        latencyVerifyFn: latencyVerifyFn,
        splashDuration: splashDuration,
        tileProvider: tileProvider,
      ),
    );
  }
}
