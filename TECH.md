# IPGeo Technical Documentation

This document covers the technical architecture, data sources, consensus algorithms, build workflow, and CI/CD pipelines for **IPGeo**.

---

## 1. Technology Stack & Dependencies

- **Framework**: Flutter (Material 3) targeting **Web** and **Android** (`io.github.activebook.ipgeo`) from a single Dart codebase.
- **Dart SDK**: `>=3.2.0 <4.0.0`
- **Core Packages** (`pubspec.yaml`):
  - `http: ^1.2.2` — Asynchronous HTTPS requests to IP detection and geolocation APIs.
  - `flutter_map: ^7.0.2` — Interactive tile and marker map rendering (using ArcGIS `World_Street_Map` raster tiles with Esri attribution).
  - `latlong2: ^0.9.1` — Geographic coordinate representation and geodesic Haversine distance calculations.
- **Dev & Quality**: `flutter_test`, `flutter_lints: ^4.0.0`, `http/testing.dart` (`MockClient`).

---

## 2. Repository Layout

```text
.
├── .github/workflows/
│   ├── deploy.yml                   # CI tests + Flutter Web build/deploy to GitHub Pages + Android APK artifact
│   └── release.yml                  # Tag-triggered (v*) Universal + arm64-v8a Android Release APKs -> GitHub Releases
├── android/                         # Android Gradle (Kotlin DSL), R8/ProGuard rules, signing config, adaptive icons
├── assets/images/app_icon.png       # Master app & splash icon asset
├── lib/
│   ├── main.dart                    # Application entry, MaterialApp theme, public exports
│   ├── models/geo_models.dart       # Core models, validation helpers, circular centroid math, constants
│   ├── services/
│   │   ├── ip_geo_service.dart      # IP/CIDR checks, parallel IPv4/IPv6 + 10-provider fetcher, ASN/error normalization
│   │   └── location_consensus.dart  # Unicode location normalization, alias resolution, proximity grouping
│   └── ui/
│       ├── home_page.dart           # Main state, request cancellation, pull/tap refresh, clipboard actions
│       └── widgets/
│           ├── cluster_map_card.dart      # RepaintBoundary-isolated inline & full-screen map views
│           ├── collapsible_section.dart   # Cached-body animated accordion & compact provider rows
│           ├── splash_and_skeleton.dart   # Branded splash view & diagonal shimmer skeleton screen
│           └── summary_cards.dart         # Dual-stack IP switcher card & semantic metric tiles
├── test/ip_geo_test.dart            # Unit tests (10 providers, consensus, antimeridian, private IPs) & widget tests
├── web/                             # Web entrypoint (with boot-splash teardown), PWA manifest, favicons, icons
├── DESIGN.md                        # Product & visual design specification
├── TECH.md                          # Technical architecture & engineering reference (this file)
├── LICENSE                          # MIT License
└── pubspec.yaml                     # Package manifest & version metadata
```

---

## 3. Data Pipeline & Provider Integrations

### Lookup Flow (`IpGeoService.lookupStream` & `IpGeoService.lookup`)

1. **Input validation**:
   - Empty input triggers a local connection lookup.
   - Non-empty input is strictly validated with `IpGeoService.isValidIp` (IPv4/IPv6) and screened with `IpGeoService.isPrivateOrReservedIp` (blocking RFC1918, loopback, CGNAT, link-local, ULA, and multicast addresses before making external requests).
2. **Self IP discovery (local lookup)**:
   - Fires `https://api.ipify.org?format=json` (`3s` timeout) and `https://api6.ipify.org?format=json` (`1200ms` timeout) in parallel without inheriting stale IPs across network changes.
   - As soon as IPv4 resolves, all 10 providers launch immediately against `queryIp` while IPv6 discovery completes concurrently alongside them—avoiding stalls on IPv4-only networks that drop IPv6 packets.
   - All providers query the single active resolved IP (`selfIpv4 ?? selfIpv6 ?? ''`) so dual-stack connections never mix IPv4 and IPv6 coordinates in one lookup.
3. **Parallel provider fan-out & progressive streaming (`5s` cap)**:
   - All 10 provider requests launch concurrently with a per-provider **`5s` timeout** (`_timeout = Duration(seconds: 5)`) and stopwatch latency tracking.
   - `IpGeoService.lookupStream(...)` returns a `Stream<LookupResult>` backed by a `StreamController`, where each snapshot carries `completedProviders`, `totalProviders` (`10`), and `isComplete`.
   - **Emission coalescing**:
     - The **first valid estimate** emits immediately (`0 ms` debounce) so the UI leaves the skeleton state as soon as usable coordinates arrive.
     - Subsequent provider arrivals are coalesced over a **`250 ms` window** (flushing immediately once all 10 providers and any concurrent IPv6 probe finish) to avoid excessive consensus recomputation and UI churn.
   - `IpGeoService.lookup(...)` remains available as a `Future<LookupResult>` wrapper (`lookupStream(...).last`) for callers and tests that only need the final settled result.
4. **Validation & error normalization**:
   - Coordinates are validated by `isValidGeoCoordinatePair` (rejecting `null`, `NaN`, `Infinity`, out-of-range values, and `(0.0, 0.0)` null-island placeholders).
   - Placeholder strings (`-`, `--`, `nil`, `null`, `n/a`, `unknown`) are stripped by `IpGeoService.cleanString`.
   - Nested JSON objects are coerced safely (`_asMap`) so unexpected upstream types never raise `TypeError`.
   - Both network exceptions and upstream JSON errors are sanitized via `IpGeoService.formatError` (mapping `TimeoutException` to `Request timed out` and stripping exception prefixes and raw URIs).
5. **Cancellation & race-condition safety**: Any superseded or disposed lookup cancels the active `StreamSubscription<LookupResult>`, closes the previous `http.Client` immediately, and guards UI state updates with monotonically increasing `_lookupSeq`.

### Geolocation Providers

| Provider | Endpoint (Custom IP) | Coordinate Fields | ASN / Owner Fields |
| :--- | :--- | :--- | :--- |
| **ipwho.is** | `https://ipwho.is/{ip}` | `latitude`, `longitude` | `connection.asn`, `connection.org` / `isp` |
| **GeoJS** | `https://get.geojs.io/v1/ip/geo/{ip}.json` | `latitude`, `longitude` | `asn`, `organization_name` / split `organization` |
| **ipapi.co** | `https://ipapi.co/{ip}/json/` | `latitude`, `longitude` | `asn`, `org` |
| **FreeIPAPI** | `https://freeipapi.com/api/json/{ip}` | `latitude`, `longitude` | `asn`, `asnOrganization` |
| **IP.SB** | `https://api.ip.sb/geoip/{ip}` | `latitude`, `longitude` | `asn`, `asn_organization` / `isp` / `organization` |
| **IPinfo.io** | `https://ipinfo.io/{ip}/json` | `loc` (`"lat,lng"`) | Split `org` (`"AS15169 Google LLC"`) |
| **IP2Location.io** | `https://api.ip2location.io/?ip={ip}` | `latitude`, `longitude` | `asn`, `as` |
| **IPLocate.io** | `https://iplocate.io/api/lookup/{ip}` | `latitude`, `longitude` | `asn.asn`, `company.name` / `asn.name` / `org` |
| **IPQuery.io** | `https://api.ipquery.io/{ip}?format=json` | `location.latitude`, `location.longitude` | `isp.asn`, `isp.org` / `isp.isp` |
| **ip.guide** | `https://ip.guide/{ip}` | `location.latitude`, `location.longitude` | `network.autonomous_system.asn`, `organization` / `name` |

> Note: On Flutter Web, browser CORS policies govern which public endpoints respond directly from the client; providers blocked by CORS or rate limits are cleanly caught and reported under `Unavailable`.

---

## 4. Consensus & Summarization Algorithms

### Location Clustering (`LocationConsensus`)

- **Unicode-safe normalization**: Converts text to lowercase, folds Latin diacritics, preserves non-Latin Unicode scripts (`\p{L}\p{N}`), expands common abbreviations (`Saint` → `st`, `Mount` → `mt`, `Fort` → `ft`), and resolves ISO-2 country codes, country aliases, US state codes, and city aliases (`NYC`, `Washington DC`).
- **Strict equality**: Uses exact normalized equality rather than substring checks to avoid false matches (e.g., `Virginia` vs `West Virginia`, `Niger` vs `Nigeria`).
- **Specificity-first clustering**: Estimates are sorted by metadata specificity (city + region + full country name first) so cluster labels retain the richest canonical display name.
- **Geographic spread & antimeridian handling**: `LocationGroup.anchorLatLng` computes an arithmetic latitude mean and circular vector mean for longitude (`atan2(sum(sin), sum(cos))`) so antimeridian clusters (±180°) stay accurate and respect the `100 km` `maxGroupSpreadKm` gate.
- **Deterministic summary**: Equal-sized clusters and ASNs tie-break alphabetically; clusters are labeled `agree` (unanimous), `majority` (`> 50%`), `plurality` (top cluster without majority), or `tie` (top two clusters equal).

### ASN & Owner Consensus (`IpGeoService.summarizeAsn`)

- Normalizes integer and string ASNs into canonical `AS<digits>` format (rejecting `0` and placeholders) and splits combined strings such as `AS15169 Google LLC`.
- Selects the highest-frequency ASN (alphabetical tie-break) across valid estimates and pairs it with the most frequently reported owner name for that ASN (breaking owner ties in favor of the more descriptive/longer string, then lexicographically).

---

## 5. Rendering & Performance Notes

- **Map Layer Isolation & Streaming Stability**:
  - Inline `FlutterMap` instances are wrapped in `RepaintBoundary` + `ClipRect` instead of `Card(clipBehavior: Clip.antiAlias)`, preventing raster tile re-clipping when adjacent widgets animate.
  - `FlutterMap` is keyed per cluster (`ValueKey('$lookupSeq:$detectedIp:${group.displayLocation}')`) rather than by the full provider coordinate list so streaming marker arrivals update `MarkerLayer` in place without remounting the map or reloading tiles; camera bounds adjust smoothly via `MapController` only when new pins expand bounds.
- **Custom Collapsible Sections (`CollapsibleSection`)**: Replaces Material `ExpansionTile` with a lightweight `SizeTransition` (`150ms`, `Curves.easeOutCubic`) and a `RepaintBoundary`-cached body keyed on list identity, preserving expand/collapse state across streaming updates while refreshing rows cleanly when `items` changes.
- **Web Boot Splash Removal**: A `flutter-first-frame` listener in `web/index.html` removes `#boot-splash` from the DOM once Flutter paints its first frame.
- **Shimmer Skeleton (`SkeletonLoadingView`)**: Driven by a single `AnimationController` (`1350ms` repeat) updating linear gradients across lightweight placeholder containers.

---

## 6. Local Development & Builds

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (stable channel)
- Android SDK & JDK 21 (for Android builds)

### Common Commands

```bash
# 1. Install dependencies
flutter pub get

# 2. Static analysis & automated tests
flutter analyze
flutter test

# 3. Run or build for Web
flutter run -d chrome
flutter build web --release --base-href "/IPGeo/"

# 4. Run or build for Android (R8-minified)
flutter run
flutter build apk --release
flutter build apk --release --split-per-abi --target-platform android-arm64
```

### Android Release Signing

`android/app/build.gradle.kts` reads signing credentials from `ANDROID_KEYSTORE_PATH` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD` environment variables or `android/key.properties` (gitignored), falling back to debug signing when absent so local developer builds work out of the box.

---

## 7. CI/CD Pipelines

### Web Deployment & Build Verification (`.github/workflows/deploy.yml`)
- Triggered on pushes to `main` (ignoring `**.md` and `LICENSE` doc-only commits) and `workflow_dispatch`.
- Uses Node 24-ready actions (`actions/checkout@v7`, `actions/setup-java@v6`, `actions/upload-pages-artifact@v5`, `actions/deploy-pages@v5`, `actions/upload-artifact@v7`, `gradle/actions/setup-gradle@v6`).
- Runs `flutter analyze`, `flutter test`, and `flutter build web --release --base-href "/IPGeo/"`, publishing `build/web` to **GitHub Pages** (`https://activebook.github.io/IPGeo/`).
- Builds an R8-minified Android release APK with Gradle caching and retry resilience.

### Android APK Releases (`.github/workflows/release.yml`)
- Triggered automatically when pushing a version tag matching `v*` (e.g., `v1.0.5`), or manually via `workflow_dispatch`.
- Resolves `build-name` and `build-number`, runs `flutter analyze` and `flutter test`, optionally configures release keystore signing from `ANDROID_KEYSTORE_*` GitHub Secrets, builds universal (`IPGeo-<tag>.apk`) and `arm64-v8a` (`IPGeo-<tag>-arm64-v8a.apk`) APKs with `.sha256` checksums, and publishes them to **GitHub Releases**.
