# IPGeo Technical Documentation

This document covers the technical architecture, data sources, consensus algorithms, build workflow, and CI/CD pipelines for **IPGeo**.

---

## 1. Technology Stack & Dependencies

- **Framework**: Flutter (Material 3) targeting **Web** and **Android** from a single Dart codebase.
- **Dart SDK**: `>=3.2.0 <4.0.0`
- **Core Packages** (`pubspec.yaml`):
  - `http: ^1.2.2` — Asynchronous HTTPS requests to IP detection and geolocation APIs.
  - `flutter_map: ^7.0.2` — Interactive tile and marker map rendering (using ArcGIS `World_Street_Map` raster tiles).
  - `latlong2: ^0.9.1` — Geographic coordinate representation and geodesic Haversine distance calculations.
- **Dev & Quality**: `flutter_test`, `flutter_lints: ^4.0.0`, `http/testing.dart` (`MockClient`).

---

## 2. Repository Layout

```text
.
├── .github/workflows/
│   ├── deploy.yml             # CI tests + Flutter Web build/deploy to GitHub Pages + Android APK artifact
│   └── release.yml            # Tag-triggered (v*) Android Release APK + SHA-256 -> GitHub Releases
├── android/                   # Android Gradle (Kotlin DSL), manifest, adaptive icons, launch themes
├── assets/images/app_icon.png # Master app & splash icon asset
├── lib/main.dart              # Application entry, models, consensus engine, HTTP service, UI widgets
├── test/ip_geo_test.dart      # Unit tests (validation, consensus, ASN, error sanitization, MockClient) & widget tests
├── web/                       # Web entrypoint (index.html), PWA manifest, favicons, icons
├── DESIGN.md                  # Product & visual design specification
├── TECH.md                    # Technical architecture & engineering reference (this file)
├── LICENSE                    # MIT License
└── pubspec.yaml               # Package manifest & version metadata
```

---

## 3. Data Pipeline & Provider Integrations

### Lookup Flow (`IpGeoService.lookup`)

1. **Input validation**: `IpGeoService.isValidIp` validates empty input (local lookup) or parses IPv4/IPv6 addresses via `Uri.parseIPv4Address` / `Uri.parseIPv6Address`.
2. **Self IP discovery (local lookup)**: Queries `https://api.ipify.org?format=json` and `https://api6.ipify.org?format=json` in parallel (`4s` timeout) to detect dual-stack IPv4 and IPv6 addresses.
3. **Parallel provider fan-out**: Fires all 10 provider requests concurrently via `Future.wait` with a per-provider `7s` timeout and stopwatch latency tracking.
4. **Validation & error normalization**:
   - Coordinates are validated by `IpGeoService.isValidCoordinatePair` (rejecting `null`, `NaN`, `Infinity`, out-of-range coordinates, and `(0.0, 0.0)` null-island placeholders).
   - Placeholder strings (`-`, `--`, `nil`, `null`, `n/a`, `unknown`) are stripped by `IpGeoService.cleanString`.
   - Network exceptions are sanitized via `IpGeoService.formatError` (mapping `TimeoutException` to `Request timed out` and stripping exception prefixes and raw URIs).
5. **Race-condition safety**: Monotonically increasing `_lookupSeq` ensures stale in-flight lookups cannot overwrite newer results.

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

- **Normalization**: Converts text to lowercase, folds Latin diacritics, expands common abbreviations (`Saint` → `st`, `Mount` → `mt`, `Fort` → `ft`), and resolves ISO-2 country codes, country aliases, US state codes, and city aliases (`NYC`, `Washington DC`).
- **Strict equality**: Uses exact normalized equality rather than substring checks to avoid false matches (e.g., `Virginia` vs `West Virginia`, `Niger` vs `Nigeria`).
- **Specificity-first clustering**: Estimates are sorted by metadata specificity (city + region + full country name first) so cluster labels retain the richest canonical display name.
- **Geographic spread gate**: Even when text fields are compatible, an estimate is only merged into an existing `LocationGroup` if its Haversine distance from the group's anchor coordinate is `<= 100 km` (`maxGroupSpreadKm`), preventing same-name distant cities (e.g., Springfield, IL vs. Springfield, MO) from colliding.
- **Summary classification**: Clusters are ranked by provider count and labeled `agree` (unanimous), `majority` (`> 50%`), `plurality` (top cluster without majority), or `tie` (top two clusters equal).

### ASN & Owner Consensus (`IpGeoService.summarizeAsn`)

- Normalizes integer and string ASNs into canonical `AS<digits>` format (rejecting `0` and placeholders) and splits combined strings such as `AS15169 Google LLC`.
- Selects the highest-frequency ASN across valid estimates and pairs it with the most frequently reported owner name for that ASN (breaking owner ties in favor of the more descriptive/longer string).

---

## 5. Rendering & Performance Notes

- **Map Layer Isolation**: Inline `FlutterMap` instances are wrapped in `RepaintBoundary` + `ClipRect` instead of `Card(clipBehavior: Clip.antiAlias)`, preventing raster tile re-clipping when adjacent widgets animate.
- **Custom Collapsible Sections (`_CollapsibleSection`)**: Replaces Material `ExpansionTile` with a lightweight `SizeTransition` (`150ms`, `Curves.easeOutCubic`) and a `RepaintBoundary`-cached body column, keeping accordion expand/collapse responsive on both mobile and web.
- **Shimmer Skeleton (`_SkeletonLoadingView`)**: Driven by a single `AnimationController` (`1350ms` repeat) updating linear gradients across lightweight placeholder containers.

---

## 6. Local Development & Builds

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (stable channel)
- Android SDK & JDK 17/21 (for Android builds)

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

# 4. Run or build for Android
flutter run
flutter build apk --debug
flutter build apk --release
```

---

## 7. CI/CD Pipelines

### Web Deployment & Build Verification (`.github/workflows/deploy.yml`)
- Triggered on every push to `main` (and `workflow_dispatch`).
- Runs `flutter analyze`, `flutter test`, and `flutter build web --release --base-href "/IPGeo/"`.
- Publishes `build/web` to **GitHub Pages** (`https://activebook.github.io/IPGeo/`) via `actions/upload-pages-artifact` + `actions/deploy-pages`.
- Builds an Android release APK and uploads it as a 30-day workflow artifact.

### Android APK Releases (`.github/workflows/release.yml`)
- Triggered automatically when pushing a version tag matching `v*` (e.g., `v1.0.4`), or manually via `workflow_dispatch`.
- Resolves `build-name` and `build-number` from the tag and `pubspec.yaml`, runs `flutter analyze` and `flutter test`, builds `IPGeo-<tag>.apk`, computes `IPGeo-<tag>.apk.sha256`, and creates or updates the corresponding **GitHub Release** with both assets attached.
