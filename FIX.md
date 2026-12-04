# Bug & Fix Guide (`ip_geo_triangulator`)

Comprehensive audit of compile errors, analyzer warnings, runtime/logic bugs, and Android mobile issues found in the project. Items are ordered by priority so a coding agent can resolve them systematically and verify with `flutter analyze`, `flutter test`, `flutter build apk --debug`, and `flutter build web`.

---

## 1. Blocking Compile Errors (Must Fix First)

### 1.1 Four `IpGeoService` static methods are misplaced inside `main()`
- **Location**: `lib/main.dart:9-186` and `lib/main.dart:452-802` (call sites at `485-488`, cascading errors at `493`, `509`, `511`).
- **Problem**: `main()` is missing its closing `}` after `runApp(const IpGeolocationApp());` (line 10). The four static provider methods `_fetchIp2Location` (lines 11–52), `_fetchIpLocate` (lines 54–96), `_fetchIpQuery` (lines 98–141), and `_fetchIpGuide` (lines 143–185) are nested directly inside `main()` instead of inside `class IpGeoService`.
- **Analyzer errors caused** (23 of 26 diagnostics):
  - `extraneous_modifier` (`static` not allowed on local functions) at lines `11`, `54`, `98`, `143`
  - `no_leading_underscores_for_local_identifiers` & `unused_element` at lines `11`, `54`, `98`, `143`
  - `undefined_identifier` (`_timeout`) at lines `19`, `62`, `106`, `149`
  - `undefined_method` (`_fetchIp2Location`, `_fetchIpLocate`, `_fetchIpQuery`, `_fetchIpGuide` on `IpGeoService`) at lines `485-488`
  - Cascading `argument_type_not_assignable` (`List<dynamic>` to `List<ProviderEstimate>`) at lines `493`, `509`, `511` because `Future.wait([...])` loses its element type when 4 elements fail to resolve.
- **How to fix**:
  1. Close `main()` immediately after line 10:
     ```dart
     void main() {
       runApp(const IpGeolocationApp());
     }
     ```
  2. Move `_fetchIp2Location`, `_fetchIpLocate`, `_fetchIpQuery`, and `_fetchIpGuide` verbatim into `class IpGeoService` (e.g., right after `_fetchIpInfo` before the closing `}` at line 802).

### 1.2 `CardTheme` passed where `CardThemeData?` is required
- **Location**: `lib/main.dart:205-211`
- **Problem**: On Flutter 3.27+ / 3.50.0, `ThemeData.cardTheme` expects `CardThemeData?`, not `CardTheme`.
  - Error: `The argument type 'CardTheme' can't be assigned to the parameter type 'CardThemeData?'.`
- **How to fix**:
  Change `cardTheme: CardTheme(` on line 205 to `cardTheme: CardThemeData(`.

---

## 2. Deprecation Warnings & Analyzer Cleanliness (Flutter 3.50.0)

### 2.1 Deprecated `Color.withOpacity(...)`
- **Location**: `lib/main.dart:1243`
- **Problem**: `const Color(0xFF38BDF8).withOpacity(0.15)` triggers `deprecated_member_use`.
- **How to fix**:
  Replace `.withOpacity(0.15)` with `.withValues(alpha: 0.15)`.

### 2.2 `package:flutter/material.dart` deprecation notice (Flutter 3.47+)
- **Location**: `lib/main.dart:4` (and `pubspec.yaml`)
- **Problem**: Flutter 3.50.0 emits an `info` diagnostic: `'package:flutter/material.dart' is deprecated and shouldn't be used. Use package:material_ui/material_ui.dart instead.`
- **How to fix** (choose one):
  - **Option A (Recommended for clean `flutter analyze` on Flutter 3.50.0)**: Add `material_ui: ^1.1.0` under `dependencies:` in `pubspec.yaml`, run `flutter pub get`, and replace `import 'package:flutter/material.dart';` with `import 'package:material_ui/material_ui.dart';` in `lib/main.dart` (verify compatibility with `flutter_map: ^7.0.2`).
  - **Option B (If keeping backward compatibility with Flutter < 3.47)**: Keep `package:flutter/material.dart` and add `// ignore: deprecated_member_use` on line 4.

---

## 3. Critical Runtime & UI Bugs (Web & Android)

### 3.1 `FlutterMap` does not update camera position on subsequent lookups
- **Location**: `lib/main.dart:1017-1083` (specifically `FlutterMap` at lines `1054-1082`)
- **Problem**: `MapOptions.initialCenter` and `initialZoom` are only read once when `FlutterMap`'s `State` is created. Because neither the `Card` nor `FlutterMap` has a `Key` (and there is no `MapController`), searching a new IP or switching between IPv4 and IPv6 reuses the old `FlutterMap` state. The map stays frozen on the previous IP's location while the markers move off-screen to the new coordinates.
- **How to fix**:
  - Give each `FlutterMap` (or its parent `Card`) a deterministic `ValueKey` tied to the lookup target and group coordinates (e.g., `ValueKey('${result.detectedIp}:${group.displayLocation}:${center.latitude}:${center.longitude}')`), **or** manage `MapController`s and move/fit the camera when `_result` changes.

### 3.2 `FlutterMap` ignores all providers except `group.providers.first` when centering/zooming
- **Location**: `lib/main.dart:1055-1058`
- **Problem**: `initialCenter: group.providers.first.latLng!` with hardcoded `initialZoom: 11` only centers on the first provider in the group. Other providers in the same group can sit outside the map viewport if coordinates differ by 20–100 km.
- **How to fix**:
  - If `group.providers.length == 1`, use `initialCenter: group.providers.first.latLng!` and `initialZoom: 11`.
  - If `group.providers.length > 1`, compute `LatLngBounds.fromPoints(group.providers.map((p) => p.latLng!).toList())` and use `initialCameraFit: CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(36), maxZoom: 12)` (handling the identical-points edge case where bounds have zero area by falling back to `initialCenter`/`initialZoom: 11`).

### 3.3 Invalid / out-of-range coordinates can throw `ArgumentError` in `LatLng`, and `(0, 0)` ("Null Island") is treated as valid
- **Location**: `lib/main.dart:247-249` (`ProviderEstimate.isSuccess`, `latLng`) and all 10 provider fetchers (`lib/main.dart:11-185`, `520-801`).
- **Problem**:
  - `LatLng(latitude!, longitude!)` in `latlong2` throws an `ArgumentError` if `latitude` is outside `[-90, 90]`, `longitude` is outside `[-180, 180]`, or either is `NaN`/`Infinity`. That crashes `build()` at line 1056 / 1070.
  - Several providers (`IP2Location.io`, `FreeIPAPI`, `GeoJS`) return `(0.0, 0.0)` or placeholder strings (`"-"`, `"nil"`) for bogon/private/unlocated IPs with HTTP 200. Currently `(0.0, 0.0)` is plotted in the Gulf of Guinea and `"-"` renders as `"-, -, -"`.
  - Providers returning HTTP 200 with missing coordinates leave `error == null`, so `failedProviders` displays a generic `'Unavailable'` with no explanation.
  - Several fetchers cast `(data['latitude'] as num?)?.toDouble()`, which silently drops coordinates if an API returns them as numeric strings.
- **How to fix**:
  1. Add shared parsing helpers in `IpGeoService`:
     - `_parseCoord(dynamic value)` that handles both `num` and `String` via `double.tryParse`.
     - `_cleanString(dynamic value)` that trims strings and converts empty strings, `'-'`, `'nil'`, `'null'`, and `'unknown'` (case-insensitive) to `null`.
  2. Validate coordinates in `ProviderEstimate.isSuccess` (and in fetchers):
     ```dart
     bool get hasValidCoords =>
         latitude != null &&
         longitude != null &&
         latitude!.isFinite &&
         longitude!.isFinite &&
         latitude! >= -90 &&
         latitude! <= 90 &&
         longitude! >= -180 &&
         longitude! <= 180 &&
         !(latitude == 0.0 && longitude == 0.0);

     bool get isSuccess => error == null && hasValidCoords;
     ```
  3. Check provider-specific error payloads (`data['error']` on `IP2Location.io`, `IPLocate.io`, `IPinfo.io`, `ip.guide`) and return an explicit `error` string (e.g., `'No valid coordinates returned'`) whenever coordinates are missing or invalid.

### 3.4 Race condition and missing loading indicator in `_runLookup`
- **Location**: `lib/main.dart:843-861`, `935`, `976`
- **Problem**:
  - `TextField.onSubmitted` (line 935) and `_DetectedIpCard.onSelectIp` (line 976) invoke `_runLookup(...)` without checking `_loading`.
  - There is no request sequence counter (`_lookupSeq`). If two lookups overlap, an earlier slow lookup (up to 7s timeout) can resolve *after* a newer lookup and overwrite `_result` with stale data.
  - When `_showSearch` is `false` and the user taps an IP row in `_DetectedIpCard`, there is no visible loading indicator anywhere on screen while the lookup runs.
- **How to fix**:
  1. Add an incrementing `int _lookupId = 0;` field in `_IpGeolocationHomePageState`; capture `final reqId = ++_lookupId;` before `await IpGeoService.lookup(...)`, and ignore results if `!mounted || reqId != _lookupId`.
  2. Guard `onSubmitted` and `onSelectIp` (or cancel/supersede cleanly via `_lookupId`), and display a subtle `LinearProgressIndicator` under the header whenever `_loading && _result != null`.

### 3.5 `_DetectedIpCard` duplicates IPv6 on IPv6-only networks and loses IPv4 when selecting IPv6
- **Location**: `lib/main.dart:513-516` and `lib/main.dart:1166-1219`
- **Problem**:
  - On IPv6-only Android mobile carrier networks (very common on 5G/LTE), `selfIpv4` is `null`, so `detectedIp` falls back to `firstValid?.ip` (which is the user's IPv6 address), while `detectedIpv6` is ALSO set to `selfIpv6`. `_DetectedIpCard` then renders the **same IPv6 address twice**, both marked active.
  - When the user taps the IPv6 row (`onSelectIp(ipv6!)`), `target` is non-empty, so `lookup()` sets `detectedIpv6: null` and loses the user's detected IPv4 address. The user cannot switch back to IPv4 from the card.
- **How to fix**:
  1. Deduplicate: only show the second row when `ipv6 != null && ipv6!.isNotEmpty && ipv6 != primaryIp`.
  2. Preserve the device's detected `(selfIpv4, selfIpv6)` in `_IpGeolocationHomePageState` so tapping IPv4 vs IPv6 switches the active lookup target without erasing the other detected address from `_DetectedIpCard`.

### 3.6 `LocationConsensus` grouping bugs (false merges, empty-field merges, missing country/state codes, misleading tie label)
- **Location**: `lib/main.dart:297-450` and `lib/main.dart:496-505`
- **Problem**:
  1. **Substring false positives (`areSimilar`, lines 359–366)**: `a.contains(b) || b.contains(a)` falsely equates distinct places like `"virginia"` & `"west virginia"`, `"kansas"` & `"arkansas"`, `"niger"` & `"nigeria"`, `"oman"` & `"romania"`, `"india"` & `"indiana"`, and `"york"` & `"new york"`.
  2. **Empty-field vacuous merges (`isCompatible`, lines 368–392)**: Because `isCompatible` only checks fields that are non-empty on *both* sides, an estimate with missing `city`/`region`/`country` (or `ip.guide`, which hardcodes `region: null` at line 168) can merge into an unrelated group thousands of kilometers away (e.g., Springfield, MO merged into Springfield, IL).
  3. **Incomplete alias tables (`_countryAliases` & `_usStateAliases`, lines 298–338)**: Only 14 countries and 20 US states are mapped. Because `IPinfo.io` returns ISO-2 country codes (`"SE"`, `"CH"`, `"IT"`, `"TW"`, etc.) while other providers return full names (`"Sweden"`, `"Switzerland"`, `"Italy"`, `"Taiwan"`), identical cities outside those 14 countries split into separate groups.
  4. **Misleading `"majority"` label on ties (lines 496–505)**: If two groups tie (e.g., 2/4 and 2/4, or 2/6, 2/6, 2/6), line 504 prints `(2/4 majority)` even though it is not > 50%.
- **How to fix**:
  1. Replace substring `.contains()` in `areSimilar` with exact normalized match (after stripping diacritics/punctuation and normalizing common abbreviations like `saint` -> `st`) plus geographic proximity check using `latlong2`'s `const Distance().as(LengthUnit.Kilometer, a, b)`.
  2. In `isCompatible`, reject merges when geographic distance exceeds a sensible threshold (e.g., `> 100 km`) or when neither side shares at least one non-empty normalized location field.
  3. Expand `_countryAliases` to cover standard ISO 3166-1 alpha-2 country codes and `_usStateAliases` to cover all 50 US states + DC.
  4. In `consensusSummary`, use `'majority'` only when `top.providers.length * 2 > valid.length`; use `'tie'` if `locationGroups[0].providers.length == locationGroups[1].providers.length`, otherwise `'plurality'`.

### 3.7 Custom IPv6 regex rejects valid IPv4-mapped IPv6 addresses & URLs lack encoding
- **Location**: `lib/main.dart:831-841` and provider URL builders (`lib/main.dart:18`, `61`, `105`, `148`, `525`, `578`, `620`, `671`, `714`, `756`).
- **Problem**: The hand-written IPv6 regex rejects valid IPv4-mapped IPv6 addresses (e.g., `::ffff:8.8.8.8`). Dart's standard library already provides `Uri.parseIPv4Address` and `Uri.parseIPv6Address` (platform-independent, works on both Web and Android).
- **How to fix**:
  Replace `_isValidIp` with `try { Uri.parseIPv4Address(ip); return true; } catch (_) {}` followed by `try { Uri.parseIPv6Address(ip); return true; } catch (_) { return false; }`, and use `Uri.encodeComponent(ip)` when interpolating `ip` into provider URLs.

### 3.8 Per-request `http.get` creates 12 separate HTTP clients per lookup and lacks mobile-friendly headers
- **Location**: `lib/main.dart:452-802`
- **Problem**: Each `http.get(...)` opens and closes a new `http.Client`. On Android (`dart:io`), `package:http` sends a `Dart/3.x` `User-Agent`, which some free geolocation APIs (`ipapi.co`, `api.ip.sb`, `ipinfo.io`) rate-limit or block with 403/429 (unlike browser `fetch` on Flutter Web).
- **How to fix**:
  Create one `http.Client()` per `IpGeoService.lookup()` call (closed in a `finally` block), pass it to each fetcher, and include standard headers (e.g., `'Accept': 'application/json'` and a clean app `'User-Agent'` on non-web platforms — note: browsers forbid setting `User-Agent` on Flutter Web, so guard custom `User-Agent` with `if (!kIsWeb)`).

---

## 4. Android Phone–Specific Bugs & UX Fixes

### 4.1 Touch-scroll gesture conflict between `SingleChildScrollView` and `FlutterMap`
- **Location**: `lib/main.dart:874` and `lib/main.dart:1052-1083`
- **Problem**: On Android touchscreens, embedding interactive `FlutterMap` cards inside a vertical `SingleChildScrollView` causes gesture arena conflicts: users trying to scroll the page get stuck panning the map, or users trying to pan the map vertically scroll the page instead.
- **How to fix**:
  - Either disable drag on inline preview cards (`interactionOptions: const InteractionOptions(flags: InteractiveFlag.pinchZoom | InteractiveFlag.doubleTapZoom)` or `InteractiveFlag.none`) with an "Expand Map" button opening a fullscreen interactive map dialog/page, **or** wrap the map with an interactive toggle / gesture handling so vertical scrolling works smoothly on phones.

### 4.2 Vertical centering & background mismatch on Android phone screens
- **Location**: `lib/main.dart:869-875`
- **Problem**: `Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Container(color: const Color(0xFF0B1120), child: SingleChildScrollView(...))))` vertically centers the entire scroll view whenever content is shorter than the screen height (e.g., initial loading spinner or a single card), leaving dark-black (`#060A14`) empty bands above and below the `#0B1120` container.
- **How to fix**:
  Replace `Center` with `Align(alignment: Alignment.topCenter, ...)` and ensure the constrained container fills available height (`constraints: const BoxConstraints(maxWidth: 460, minHeight: double.infinity)` or `SizedBox(height: double.infinity)` inside `LayoutBuilder`).

### 4.3 Search bar is cramped on narrow Android phones & soft keyboard UX issues
- **Location**: `lib/main.dart:919-967`
- **Problem**:
  - Putting `TextField`, `FilledButton('Lookup')`, and `IconButton(refresh)` in a single `Row` squeezes the `TextField` to ~160–180dp on 360dp-wide Android phones, clipping IPv6 addresses, hint text, and multi-line error messages.
  - `TextField` does not disable autocorrect/suggestions (`autocorrect: false`, `enableSuggestions: false`), causing Android keyboards to autocorrect IP addresses or auto-capitalize hex digits.
  - Tapping **Lookup** or submitting does not dismiss the soft keyboard (`FocusScope.of(context).unfocus()`), leaving the keyboard covering half the results.
- **How to fix**:
  - Set `autocorrect: false`, `enableSuggestions: false`, `textInputAction: TextInputAction.search`, and `keyboardType: TextInputType.visiblePassword` (or `TextInputType.url`) on the `TextField`.
  - Call `FocusScope.of(context).unfocus();` inside `_runLookup`.
  - Use a responsive layout (e.g., `TextField` on the first row and action buttons neatly aligned below, or compact icon/button widths) so IPv4 and IPv6 addresses remain readable on small phones.

### 4.4 Android app launcher label is snake_case (`ip_geo_triangulator`)
- **Location**: `android/app/src/main/AndroidManifest.xml:4`
- **Problem**: `android:label="ip_geo_triangulator"` displays the raw package name under the app icon on Android phones instead of `"IP Geo Triangulator"`.
- **How to fix**:
  Change `android:label="ip_geo_triangulator"` to `android:label="IP Geo Triangulator"`.

### 4.5 White launch splash flash before dark Flutter UI loads on Android
- **Location**:
  - `android/app/src/main/res/drawable/launch_background.xml:4`
  - `android/app/src/main/res/values/styles.xml:4,15`
  - `android/app/src/main/res/values-night/styles.xml:4,15`
- **Problem**: In Android Light Mode, `LaunchTheme` inherits `@android:style/Theme.Light.NoTitleBar` and `launch_background.xml` uses `@android:color/white`, causing a jarring white flash before the `#060A14` dark theme renders.
- **How to fix**:
  Define a `#060A14` color resource (e.g., in `android/app/src/main/res/values/colors.xml`) and use it as the background in `drawable/launch_background.xml`, `drawable-v21/launch_background.xml`, and `NormalTheme` (`styles.xml`).

### 4.6 Android manifest permissions & release configuration notes
- **Location**:
  - `android/app/src/main/AndroidManifest.xml:2`
  - `android/app/build.gradle.kts:8,19,32-38`
- **Notes**:
  - **Keep `<uses-permission android:name="android.permission.INTERNET"/>`** in `android/app/src/main/AndroidManifest.xml` (already added during env setup; without it, Android release builds cannot access the network).
  - Consider adding `android:enableOnBackInvokedCallback="true"` on `<application>` for Android 14+ predictive back gesture support.
  - Before publishing to Google Play (not required for local phone testing), replace placeholder `applicationId = "com.example.ip_geo_triangulator"` (and matching `userAgentPackageName` at `lib/main.dart:1064`) and replace `signingConfig = signingConfigs.getByName("debug")` in `buildTypes.release` with a release keystore config.

---

## 5. Missing Tests & Outdated Metadata/Docs

### 5.1 No automated tests exist
- **Location**: `test/` (currently absent)
- **How to fix**:
  Create `test/ip_geo_test.dart` covering:
  - `LocationConsensus.normalize`, `normalizeCountry`, `normalizeRegion`, `areSimilar` (including non-merge regression tests like Virginia vs West Virginia, Kansas vs Arkansas, Niger vs Nigeria, and empty-field distant coordinates).
  - `LocationConsensus.group` (agreement, majority, tie, plurality, ISO-2 country codes matching full names).
  - `ProviderEstimate.isSuccess` / coordinate bounds validation (rejecting `(0, 0)`, `NaN`, out-of-range lat/lng).
  - IPv4 and IPv6 validation (including IPv4-mapped IPv6 and invalid inputs).
  - Basic widget smoke test for `IpGeolocationApp`.

### 5.2 Outdated `pubspec.yaml` description and `README.md`
- **Location**: `pubspec.yaml:2` and `README.md:1-20`
- **Problem**:
  - `pubspec.yaml` describes the app as "A Flutter Web application...".
  - `README.md` says "(Flutter Web)", lists only 4 providers instead of 10, describes a 3D spherical centroid & spread radius that is not implemented in `lib/main.dart`, and lacks Android build/install instructions.
- **How to fix**:
  Update `pubspec.yaml` and `README.md` to reflect Flutter Web + Android support, document the actual 10 providers and consensus behavior (or implement spherical centroid/spread radius if desired), and add Android commands (`flutter run`, `flutter build apk --debug`, `flutter build apk --release`, `adb install`).

---

## 6. Verification Checklist for Coding Subagent

After applying the fixes, run all commands from `/home/antigravity/ip_geo_triangulator`:

```bash
flutter pub get
flutter analyze            # Expect: No issues found!
flutter test               # Expect: All tests passed!
flutter build apk --debug  # Expect: Built build/app/outputs/flutter-apk/app-debug.apk
flutter build apk --release # Expect: Built build/app/outputs/flutter-apk/app-release.apk
flutter build web          # Expect: Built build/web (ensure web target still works)
```
