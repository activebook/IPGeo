import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart'
    show SystemChrome, SystemUiMode, rootBundle;
import 'package:flutter_map/flutter_map.dart';

import 'models/geo_models.dart';
import 'ui/home_page.dart';

export 'models/geo_models.dart';
export 'services/adjudication/active_probe_models.dart';
export 'services/adjudication/bgp_routing_client.dart';
export 'services/adjudication/check_host_client.dart';
export 'services/adjudication/globalping_probe_client.dart';
export 'services/adjudication/multi_plane_adjudicator.dart';
export 'services/adjudication/ripe_ipmap_client.dart';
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

Future<void> _precacheAppIcon() async {
  final completer = Completer<void>();
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  final config = ImageConfiguration(
    bundle: rootBundle,
    devicePixelRatio: view?.devicePixelRatio ?? 1.0,
    platform: defaultTargetPlatform,
  );
  final stream = const AssetImage('assets/images/app_icon.png').resolve(config);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo image, bool synchronousCall) {
      if (!completer.isCompleted) {
        completer.complete();
      }
      SchedulerBinding.instance.addPostFrameCallback((_) {
        image.dispose();
        stream.removeListener(listener);
      });
    },
    onError: (_, __) {
      if (!completer.isCompleted) {
        completer.complete();
      }
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  await completer.future.timeout(
    const Duration(milliseconds: 2500),
    onTimeout: () {
      stream.removeListener(listener);
    },
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(kLightSystemUiOverlayStyle);
  await _precacheAppIcon();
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
