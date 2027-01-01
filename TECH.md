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
│   ├── deploy.yml                   # CI tests + Flutter Web build/deploy to GitHub Pages
│   └── release.yml                  # Tag-triggered (v*) Universal + arm64-v8a Android Release APKs -> GitHub Releases
├── android/                         # Android Gradle (Kotlin DSL), R8/ProGuard rules, signing config, adaptive icons
├── assets/images/app_icon.png       # Master app & splash icon asset
├── lib/
│   ├── main.dart                    # Application entry, MaterialApp theme, public exports
│   ├── models/geo_models.dart       # Core models, validation helpers, circular centroid math, constants
│   ├── services/
│   │   ├── adjudication/            # v1.0.14 4-plane parallel adjudication (Globalping + Check-Host + IPmap + BGP)
│   │   │   ├── active_probe_models.dart
│   │   │   ├── bgp_routing_client.dart
│   │   │   ├── check_host_client.dart
│   │   │   ├── globalping_probe_client.dart
│   │   │   ├── multi_plane_adjudicator.dart
│   │   │   └── ripe_ipmap_client.dart
│   │   ├── ip_geo_service.dart      # IP/CIDR checks, parallel IPv4/IPv6 + 10/11-provider fetcher, ASN/error normalization
│   │   ├── location_consensus.dart  # Unicode location normalization, alias resolution, proximity grouping, weighted ranking
│   │   ├── provider_profiles.dart   # Provider trust tiers, weights, platform availability (single source of truth)
│   │   └── latency_verifier.dart    # Legacy single-engine Globalping verifier (preserved for backward-compatible tests)
│   └── ui/
│       ├── home_page.dart           # Main state, request cancellation, pull/tap refresh, clipboard actions, tier-aware layout
│       ├── responsive.dart          # LayoutTier enum, breakpoints, per-tier container/map metrics (pure, unit-tested)
│       └── widgets/
│           ├── cluster_map_card.dart      # RepaintBoundary-isolated inline & full-screen map views
│           ├── collapsible_section.dart   # Cached-body animated accordion & compact provider rows
│           ├── splash_and_skeleton.dart   # Branded splash view & diagonal shimmer skeleton screen
│           └── summary_cards.dart         # Dual-stack IP switcher card, metric tiles, multi-plane evidence footer
├── test/
│   ├── ip_geo_test.dart             # Core unit & responsive/streaming/consensus widget tests
│   └── adjudication_test.dart       # Check-Host, RIPE IPmap, BGP/Geofeed/PeeringDB, 5 real-IP walkthrough & UI tests
├── web/                             # Web entrypoint (with boot-splash teardown), PWA manifest, favicons, icons
├── ALGO.md                          # Multi-plane 4-plane parallel adjudication algorithm specification (v1.0.14)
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
   - As soon as IPv4 resolves, all active providers launch immediately against `queryIp` while IPv6 discovery completes concurrently alongside them—avoiding stalls on IPv4-only networks that drop IPv6 packets.
   - All providers query the single active resolved IP (`selfIpv4 ?? selfIpv6 ?? ''`) so dual-stack connections never mix IPv4 and IPv6 coordinates in one lookup.
3. **Parallel provider fan-out & progressive streaming (`5s` cap)**:
   - All provider requests (`ProviderProfiles.active`: 10 on Web, 11 on Android including `ip-api.com`) launch concurrently with a per-provider **`5s` timeout** (`_timeout = Duration(seconds: 5)`) and stopwatch latency tracking.
   - `IpGeoService.lookupStream(...)` returns a `Stream<LookupResult>` backed by a `StreamController`, where each snapshot carries `completedProviders`, `totalProviders` (`ProviderProfiles.active.length`), and `isComplete`.
   - **Emission coalescing**:
     - The **first valid estimate** emits immediately (`0 ms` debounce) so the UI leaves the skeleton state as soon as usable coordinates arrive.
     - Subsequent provider arrivals are coalesced over a **`250 ms` window** (flushing immediately once all active providers and any concurrent IPv6 probe finish) to avoid excessive consensus recomputation and UI churn.
   - `IpGeoService.lookup(...)` remains available as a `Future<LookupResult>` wrapper (`lookupStream(...).last`) for callers and tests that only need the final settled result.
4. **Validation & error normalization**:
   - Coordinates are validated by `isValidGeoCoordinatePair` (rejecting `null`, `NaN`, `Infinity`, out-of-range values, and `(0.0, 0.0)` null-island placeholders).
   - Placeholder strings (`-`, `--`, `nil`, `null`, `n/a`, `unknown`) are stripped by `IpGeoService.cleanString`.
   - Nested JSON objects are coerced safely (`_asMap`) so unexpected upstream types never raise `TypeError`.
   - Both network exceptions and upstream JSON errors are sanitized via `IpGeoService.formatError` (mapping `TimeoutException` to `Request timed out` and stripping exception prefixes and raw URIs).
5. **Cancellation & race-condition safety**: Any superseded or disposed lookup cancels the active `StreamSubscription<LookupResult>`, closes the previous `http.Client` immediately, and guards UI state updates with monotonically increasing `_lookupSeq`.

### Geolocation Providers

| Provider | Endpoint (Custom IP) | Coordinate Fields | ASN / Owner Fields | Trust weight | Platforms |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **ipwho.is** | `https://ipwho.is/{ip}` | `latitude`, `longitude` | `connection.asn`, `connection.org` / `isp` | `1.0` | Web, Android |
| **GeoJS** | `https://get.geojs.io/v1/ip/geo/{ip}.json` | `latitude`, `longitude` | `asn`, `organization_name` / split `organization` | **`3.0`** | Web, Android |
| **ipapi.co** | `https://ipapi.co/{ip}/json/` | `latitude`, `longitude` | `asn`, `org` | `1.0` | Web, Android |
| **FreeIPAPI** | `https://freeipapi.com/api/json/{ip}` | `latitude`, `longitude` | `asn`, `asnOrganization` | `1.0` | Web, Android |
| **IP.SB** | `https://api.ip.sb/geoip/{ip}` | `latitude`, `longitude` | `asn`, `asn_organization` / `isp` / `organization` | **`3.0`** | Web, Android |
| **IPinfo.io** | `https://ipinfo.io/{ip}/json` | `loc` (`"lat,lng"`) | Split `org` (`"AS15169 Google LLC"`) | `1.0` | Web, Android |
| **IP2Location.io** | `https://api.ip2location.io/?ip={ip}` | `latitude`, `longitude` | `asn`, `as` | `1.0` | Web, Android |
| **IPLocate.io** | `https://iplocate.io/api/lookup/{ip}` | `latitude`, `longitude` | `asn.asn`, `company.name` / `asn.name` / `org` | `1.0` | Web, Android |
| **IPQuery.io** | `https://api.ipquery.io/{ip}?format=json` | `location.latitude`, `location.longitude` | `isp.asn`, `isp.org` / `isp.isp` | `1.0` | Web, Android |
| **ip.guide** | `https://ip.guide/{ip}` | `location.latitude`, `location.longitude` | `network.autonomous_system.asn`, `organization` / `name` | **`3.0`** | Web, Android |
| **ip-api.com** *(new)* | `http://ip-api.com/json/{ip}?fields=status,message,country,regionName,city,lat,lon,timezone,isp,org,as,query` (self: `http://ip-api.com/json/?fields=…`) | `lat`, `lon` | Split `as` (`"AS206264 Amarutu Technology Ltd"`), owner from `as` remainder → `org` → `isp` | **`3.0`** | **Android only** |

> Note: On Flutter Web, browser CORS policies govern which public endpoints respond directly from the client; providers blocked by CORS or rate limits are cleanly caught and reported under `Unavailable`.

#### `ip-api.com` integration notes (new provider)
- **Free tier is HTTP-only**: `https://ip-api.com/...` returns `403` (Pro only). `http://ip-api.com` returns `200` with `Access-Control-Allow-Origin: *`, rate limit `45 req/min` per client IP (`X-Rl`, `X-Ttl` headers; `429` when exceeded).
- **Web**: HTTPS pages (GitHub Pages) cannot call HTTP endpoints (mixed-content block). Therefore the provider is **excluded from the Web provider list entirely** (gate with `kIsWeb` from `package:flutter/foundation.dart`), not reported as a failure.
- **Android**: Android 9+ blocks cleartext by default. Add `android/app/src/main/res/xml/network_security_config.xml` permitting cleartext **only** for `ip-api.com` and reference it via `android:networkSecurityConfig="@xml/network_security_config"` on `<application>` in `AndroidManifest.xml`. Never enable global `usesCleartextTraffic`.
  ```xml
  <?xml version="1.0" encoding="utf-8"?>
  <network-security-config>
      <domain-config cleartextTrafficPermitted="true">
          <domain includeSubdomains="false">ip-api.com</domain>
      </domain-config>
  </network-security-config>
  ```
- **Parsing**: `status == "fail"` → error from `message` (sanitized via `formatError`, e.g. `invalid query`, `reserved range`). Map `regionName` → region, `city`, `country`, `timezone`, `lat`/`lon` (validated with `isValidGeoCoordinatePair`).
- **Provider color**: add one distinct marker color to the provider palette (DESIGN §2) that does not collide with existing ones (suggest `#BE185D`, pink-700).
- **Provider count**: replace the constant `kProviderCount = 10` with `ProviderProfiles.active.length` (10 on Web, 11 on Android). All UI copy, the header progress pill (`n/11`), tests, and `LookupResult.totalProviders` must derive from it — no hard-coded `10`.

---

## 4. Consensus & Summarization Algorithms

### Location Clustering v2: Text-First Grouping & Majority Pin (`LocationConsensus`, v1.0.9)

> Replaces the v1.0.8 rule "all non-empty fields equal **and** within `100 km` of the group's mean". Motivation and UX: DESIGN §8. **Do not** introduce any list of known placeholder coordinates.

#### Normalization upgrades
- **Unicode-safe `normalize(raw)`** (unchanged): lowercase, Latin diacritic folding, non-Latin scripts preserved (`\p{L}\p{N}`), `Saint→st`, `Mount→mt`, `Fort→ft`.
- **`normalizeCountry(raw)`** (unchanged): ISO-2 codes & country aliases.
- **`normalizeRegion(raw, {String? country})`**:
  1. Run `normalize(raw)`.
  2. Strip unambiguous administrative wrappers **only when a non-empty stem remains**:
     - Leading: `state of `, `province of `, `region of `, `community of `, `autonomous community of `, `city of `.
     - Trailing: ` prefecture`, ` province`, ` municipality`, ` metropolis`, ` metropolitan city`, ` special city`, ` special administrative region`, ` sar`, ` autonomous region`.
     (Examples: `Tokyo Prefecture` → `tokyo`, `Tokyo Metropolis` → `tokyo`, `Guangdong Province` → `guangdong`, `Beijing Municipality` → `beijing`, `State of California` → `california`.)
  3. Expand country-scoped ISO-3166-2 region codes:
     - `united states` (or empty country): existing `_usStateAliases`.
     - `canada`: `_caProvinceAliases` (`ab`, `bc`, `mb`, `nb`, `nl`, `ns`, `nt`, `nu`, `on`, `pe`, `qc`, `sk`, `yt`).
     - `australia`: `_auStateAliases` (`act`, `nsw`, `nt`, `qld`, `sa`, `tas`, `vic`, `wa`).
- **`normalizeCity(raw)`**: existing `_cityAliases`, expanded with high-frequency canonical forms (`frankfurt am main` → `frankfurt`, `taipei city` → `taipei`, `ciudad de mexico` / `cdmx` → `mexico city`).
- **Strict equality** (`areSimilar`): exact normalized equality, never substring (`Virginia`≠`West Virginia`, `Niger`≠`Nigeria`).
- **Antimeridian-safe mean**: latitude arithmetic mean, longitude circular mean (`atan2(Σsin, Σcos)`).
- `rank`, `summarize`, `confidence`, `hasConflict` keep their contracts and consume the new `anchorLatLng` (= majority pin) transparently.

#### Constants (`LocationConsensus`)
```dart
static const double maxGroupSpreadKm = 100.0;   // weak-match & coarse proximity gate + latency slack (latency_verifier.dart:394)
static const double kPinClusterRadiusKm = 25.0; // majority-pin vote radius AND Phase-2 variation merge radius
static const double kConflictDistanceKm = 500.0; // unchanged
```

#### Estimate classes
Let `c = normalizeCountry(country)`, `r = normalizeRegion(region, country: c)`, `t = normalizeCity(city)`.
- **City-level**: `t` non-empty (`c` usually non-empty; if `c` is empty, it matches any country).
- **Coarse**: `t` empty, `c` non-empty (region-only or country-only).
- **Unnamed**: `c` empty and `t` empty. Attach to the nearest group whose pin is `≤ maxGroupSpreadKm`, else its own group (labelled with `displayLocation`).

#### Text match (`static TextMatch textMatch(LocationGroup g, ProviderEstimate e)`, `enum TextMatch { strong, weak, none }`)
For city-level `e` vs group `g` (using normalized fields):
1. Countries both non-empty and different → `none`.
2. Cities both non-empty and different → `none`.
3. Regions both non-empty and different → `none`.
4. Regions both non-empty and equal → **`strong`** (never distance-checked).
5. Otherwise (at least one region empty, cities equal) → **`weak`**.

Keep `isCompatible(g, e)` as a public wrapper (`strong` → `true`; `weak` → `true` if `e.latLng` or group coordinates are null, or nearest of `g.anchorLatLng` / any member's `p.latLng` is `≤ maxGroupSpreadKm`; else `false`).

#### `group(valid)` 3-phase algorithm (pure, deterministic, re-run on every streaming snapshot)
1. **Partition** `valid` into city-level, coarse, and unnamed estimates.
2. **Sort city-level** by `_specificityScore` desc (region-bearing estimates first so region-less estimates arrive after the regions they could match), then `ProviderProfiles.weightOf` desc, then `providerName` A–Z.
3. **Phase 1 — Name Identity Grouping** (city-level only). For each estimate `e`:
   - If any existing group has `textMatch == strong` → join the first matching group (no distance check).
   - Else collect groups with `textMatch == weak`:
     - If `e.latLng == null` → join the heaviest candidate (`totalWeight` desc, provider count desc, creation order).
     - Else join the candidate whose **current majority pin or any existing member coordinate** is nearest **and** `≤ maxGroupSpreadKm` (or null). If none qualifies → new group. (Preserves the `Springfield, IL` vs region-less `Springfield (MO coords)` split test while still merging region-less schemas like `ip.guide` when they share fallback coordinates with another member.)
   - Else → new group.
   - On join, fill empty `city/region/country` from `e` and prefer longer (> 3 chars) region/country display strings. Rebuild `displayLocation` from non-empty parts.
4. **Phase 2 — Naming Variation Merge** (city-level groups). Repeat until convergence: merge two groups `A`, `B` when:
   - Normalized `country` is non-empty and equal, **and**
   - Both have non-null `anchorLatLng` (their Phase-1 majority pin) with `distanceKm(A.anchorLatLng!, B.anchorLatLng!) ≤ kPinClusterRadiusKm`, **and**
   - **Either**:
     - **Same city, different region naming**: normalized `city` is non-empty and equal (handles `London, England` ↔ `London, Greater London`, `Paris, Ile-de-France` ↔ `Paris, Paris`, `Frankfurt, Hesse` ↔ `Frankfurt, Hessen`, `Amsterdam, North Holland` ↔ `Amsterdam, Noord-Holland`), **or**
     - **District vs city**: normalized `region` is non-empty and equal (handles `Shinjuku, Tokyo` ↔ `Tokyo, Tokyo`, `Manhattan, New York` ↔ `New York, New York`).
   - Display label (`city/region/country/displayLocation`) comes from the higher-ranked group (`rank([A, B]).first`); providers are concatenated (higher-ranked first).
   - Because Phase 2 runs *after* Phase 1, each group already has a clean majority pin free of fallback outliers.
5. **Phase 3 — Unambiguous Coarse Absorption**. Rank Phase-2 groups with `rank`. For each coarse estimate `e` (sorted by `providerName` A–Z):
   - Candidate city groups = ranked Phase-2 groups with equal `c`, filtered further to equal `r` when `e` has a non-empty `r` (if no city group matches `(c, r)`, fall back to all city groups with equal `c` only when `r` was empty — never absorb a region-specific coarse estimate into a different region!).
   - If **exactly 1** candidate matches → absorb into it (no distance check; coarse coordinates are country/region centroids).
   - Else if `> 1` candidates match and `e.latLng != null` → absorb into the nearest candidate **only if** `distanceKm(e.latLng!, candidate.anchorLatLng!) ≤ maxGroupSpreadKm`.
   - Else (0 candidates, or multiple competing cities with no region/proximity match) → join an existing coarse group with equal `(c, r)`, or create a new coarse group.
   - Absorbed coarse members are stored with `isCoarse: true`. They count toward `providers.length` and `totalWeight`, and **never vote** in the majority pin.
6. **Unnamed** estimates per the class rule above.
7. `rank(groups)` then assign `originIndex = i` (unchanged).

#### Unweighted Majority Pin (`LocationGroup.anchorLatLng`, replaces the plain mean in `geo_models.dart`)
Backed by a pure testable static helper on `LocationConsensus`:
```dart
class PinVote {
  final LatLng? pin;
  final Set<int> pinMemberIdx;
  const PinVote({required this.pin, required this.pinMemberIdx});
}

static PinVote majorityPin(List<ProviderEstimate> members);
```
1. **Voters**: indices of `members` with `latLng != null && !isCoarse`. If empty, fall back to coarse members with `latLng != null` (return their antimeridian-safe mean and their indices). If none → `PinVote(pin: null, pinMemberIdx: {})`.
2. For each voter `i`, compute neighborhood `support(i)` = all voters `j` with `distanceKm(latLng[i], latLng[j]) ≤ kPinClusterRadiusKm` (includes `i`).
3. **Choose winning seed `i`** — **NEVER use `ProviderProfiles.weightOf`** (high-trust providers frequently carry placeholder coordinates). Maximize in strict order:
   1. **Raw voter count**: `support(i).length` (higher wins).
   2. **Coordinate precision**: max across `j ∈ support(i)` of `_coordPrecision(members[j].latLng!)`, where `_coordPrecision` counts significant fractional decimal digits of `lat` + `lng` (strip trailing `'0'` after `'.'` on `double.toString()`, so `38.0, -97.0` → `0`, `37.7510, -97.8220` → `3 + 3 = 6`, `33.4484, -112.0740` → `4 + 3 = 7`).
   3. **Deterministic tie-break**: lexicographically smallest `providerName` among `j ∈ support(i)` (lower string wins).
4. `pinMemberIdx` = `support(winningSeed)`. `pin` = antimeridian-safe mean of `{members[j].latLng! | j ∈ pinMemberIdx}`.
5. Expose on `LocationGroup`:
   - `LatLng? get anchorLatLng` → `majorityPin(providers).pin`.
   - `List<ProviderEstimate> get pinMembers` → `[for (final i in vote.pinMemberIdx) providers[i]]` (preserving original provider order).

#### Model changes (`lib/models/geo_models.dart`)
- `ProviderEstimate` gains `final bool isCoarse` (default `false`) plus `copyWith({bool? isCoarse})`. Set **only** by `LocationConsensus.group` in Phase 3 (on the copy stored in the group). Parsers never set it.
- `LocationGroup` keeps its `const` constructor (used by existing tests like the empty-group `buildClusterMapOptions` test) and computes `anchorLatLng` / `pinMembers` on demand via `LocationConsensus.majorityPin(providers)` (provider count is `≤ 11`, so $O(n^2)$ is at most 121 Haversine calls — microseconds).

#### UI changes (`lib/ui/widgets/cluster_map_card.dart`)
- `buildClusterMapOptions` and `_fitCamera`: use `group.pinMembers.map((p) => p.latLng!)` instead of all providers' points (fall back to `group.anchorLatLng` if empty).
- Inline and fullscreen `MarkerLayer`: plot markers **only for `group.pinMembers`**. The fullscreen legend still lists all `group.providers`.
- **Provider rows: no visual changes.** Do **not** add any outlier or coarse hint text to provider rows.
- Latency verification (`latency_verifier.dart`) is unchanged—it already reads `group.anchorLatLng`, which is now the unweighted majority pin.

#### Deterministic summary (unchanged)
Clusters are labelled `agree` (single cluster), `weighted majority`, `weighted plurality`, or `tie` (TECH "Trust-Weighted Location Consensus" §4).

### ASN & Owner Consensus (`IpGeoService.summarizeAsn`)

- Normalizes integer and string ASNs into canonical `AS<digits>` format (rejecting `0` and placeholders) and splits combined strings such as `AS15169 Google LLC`.
- Selects the highest-frequency ASN (alphabetical tie-break) across valid estimates and pairs it with the most frequently reported owner name for that ASN (breaking owner ties in favor of the more descriptive/longer string, then lexicographically).
- **Weighted owner selection (new)**: ASN and owner frequencies are counted as **sums of provider trust weights** (`ProviderProfiles.weightOf`) instead of raw counts; tie-breaks unchanged.

### Trust-Weighted Location Consensus (new)

Motivation and UX: see DESIGN §7. Implementation contract:

1. **`lib/services/provider_profiles.dart`** — single source of truth:
   ```dart
   enum TrustTier { high, standard }

   class ProviderProfile {
     final String name;          // must equal ProviderEstimate.providerName exactly
     final TrustTier tier;
     final bool webSupported;    // false for ip-api.com
     const ProviderProfile(this.name, this.tier, {this.webSupported = true});
     double get weight => tier == TrustTier.high ? 3.0 : 1.0;
   }

   class ProviderProfiles {
     static const double highTrustWeight = 3.0;
     static const double standardWeight = 1.0;
     static const List<ProviderProfile> all = [ /* 11 entries, order = UI order */ ];
     static List<ProviderProfile> get active =>
         kIsWeb ? all.where((p) => p.webSupported).toList() : all;
     static double weightOf(String providerName); // unknown names → standardWeight
     static bool isHighTrust(String providerName);
   }
   ```
   - High tier: `ip-api.com`, `IP.SB`, `GeoJS`, `ip.guide`. All others standard.
   - Make `active` overridable for tests (e.g., `ProviderProfiles.debugOverridePlatformIsWeb`, reset in `tearDown`) so both Web (10) and Android (11) sets are testable from the VM.
2. **`LocationGroup`** (`geo_models.dart`) gains:
   - `double get totalWeight` — sum of `ProviderProfiles.weightOf(p.providerName)`.
   - `ClusterVerdict verdict` (`unknown | verified | likely | plausible | ruledOut | anycast`, default `unknown`) and `ProbeEvidence? evidence` (best probe city/country, `minRttMs`, distance km). Keep the class immutable — add `copyWith`.
3. **`LocationConsensus.group(...)`**: clustering follows **Location Clustering v2** (text-first + majority pin, above). The final sort is `rank(groups)`:
   1. non-`ruledOut` before `ruledOut`;
   2. verdict priority: `verified` (`0`) before `likely` (`1`) before others (`2`);
   3. higher `totalWeight`;
   4. higher provider count;
   5. `displayLocation` alphabetical (deterministic).
4. **`LocationConsensus.summarize(groups, validCount)`**:
   - `totalWeight` = sum over **non-ruled-out** groups.
   - Single cluster (`groups.length == 1`) → `'<loc> (<n>/<valid> agree)'` (unchanged string for single cluster to keep existing tests stable).
   - Else `share = top.totalWeight / totalWeight`; label = `tie` if `top.totalWeight == second.totalWeight` (compare with `1e-9` epsilon), `weighted majority` if `share > 0.5`, else `weighted plurality` → `'<loc> (<n>/<valid> · <label>)'`.
5. **Confidence** — `LocationConsensus.confidence(groups, {required bool verified, bool likely = false}) → ConsensusConfidence { high, medium, low }` per DESIGN §7.2 table:
   - `verified || groups.any((g) => g.verdict == ClusterVerdict.verified)` → `high`.
   - `groups.length == 1` → `high`.
   - `likely || groups.any((g) => g.verdict == ClusterVerdict.likely)` → `medium`.
   - Otherwise `hasConflict(groups) || share < 0.5` → `low`; `share >= 0.75` → `high`; else `medium`.
   - "Conflict" = two non-ruled-out groups with anchors `> 500 km` apart (`kConflictDistanceKm = 500`).
6. The streaming pipeline (`lookupStream`) keeps calling `group` + `summarize` per snapshot, so weighting applies progressively at no extra cost.

### Latency Verification v2: 4-Stage Probe Cascade & Two-Tier Thresholds (`LatencyVerifier`, v1.0.11)

**Service**: `lib/services/latency_verifier.dart` → `class LatencyVerifier` with an injectable `http.Client` and `Duration` knobs (for tests).

**Globalping OpenAPI v1 facts (verified from `api.globalping.io/v1/spec.yaml`)**:
- `POST https://api.globalping.io/v1/measurements` → `202` + `{ "id": "…" }`; CORS `Access-Control-Allow-Origin: *` (works on Web and Android, HTTPS).
- `GET https://api.globalping.io/v1/measurements/{id}` → `status: "in-progress" | "finished"`; `results[].probe.{city,country,latitude,longitude}`.
- `type: "ping"` supports `measurementOptions: { packets, protocol: "ICMP" | "TCP", port }`, returning `results[].result.stats.{min,avg,loss}`.
- `type: "traceroute"` supports `measurementOptions: { protocol: "ICMP" | "TCP" | "UDP", port }`, returning `results[].result.hops[]` where each hop has `{ resolvedAddress, resolvedHostname, timings: [{ rtt }] }`.
- Anonymous limit: **250 probes / hour per IP** (`X-RateLimit-Remaining`, `X-RateLimit-Reset` headers, `429` when exceeded). Each probe counts.

**Constants (`LatencyVerifier`)**:
- `defaultTimeout = Duration(seconds: 15)` (overall budget across all stages)
- `defaultPollInterval = Duration(milliseconds: 500)`
- Per-stage caps (always clamped by `overallDeadline = now + timeout`):
  - `icmpStageBudget = Duration(seconds: 4)`
  - `tcp443StageBudget = Duration(seconds: 3)`
  - `tcp80StageBudget = Duration(seconds: 3)`
  - `tracerouteStageBudget = Duration(seconds: 5)`
- Tier-1 & Tier-2 thresholds:
  - `verifiedMaxRttMs = 30.0`, `verifiedMaxDistanceKm = 1000.0`, `anycastDistanceKm = 2000.0`
  - `rttRadiusSlackKm = 50.0`, `inheritMaxDistanceKm = 500.0`
  - `likelyMaxRttMs = 100.0`, `likelyMinRatio = 2.0`, `likelyMinMarginMs = 20.0`, `probeCandidateMaxKm = 1000.0`

**Algorithm**:
1. **Trigger** (orchestrated in `home_page.dart`, *not* inside `lookupStream`, so `lookup()`/streaming semantics stay untouched):
   - Only after `LookupResult.isComplete == true`, only for public IPs, only when `locationGroups.length >= 2` with a conflict (`> 500 km`) → **auto**.
   - Otherwise keep the latency status footer hidden (`_verifyingLatency || result.verification != null`), keeping `Retry` only when a conflict auto-verification hits `rateLimited` or `failed`.
   - Skip entirely when the in-memory cache has a result for the same IP `< 30 min` old (`Map<String, LatencyVerification>` keyed by IP).
2. **Candidate selection**: up to **3** top-ranked groups whose anchors are mutually `> 500 km` apart.
3. **Probe locations**:
   - **Stage 1 (`ProbeMethod.icmp`)**: up to **2** location entries per candidate (city+country first, country-level fallback) ⇒ max **6** probes. On `422`, retry once with country-only entries.
   - **Fallback stages (`tcp443`, `tcp80`, `traceroute`)**: **1** location entry per candidate (city+country if city is non-empty, else country) ⇒ max **3** probes to preserve Globalping quota. On `422`, retry once with country-only entries.
4. **4-Stage Cascade** (`stageDeadline = min(overallDeadline, _now() + stageBudget)`):
   Stops immediately on `429` (`rateLimited`) or the first stage returning `validProbes.isNotEmpty`. Only advances to fallback stages when `finishedLoss100Count > 0` and `_now().isBefore(overallDeadline)` (so a Stage-1 HTTP error, timeout with zero finished probes, or `422` no-probes skips further stages):
   1. `ProbeMethod.icmp`: `type: 'ping'`, `measurementOptions: { 'packets': 3 }` (4s cap)
   2. `ProbeMethod.tcp443`: `type: 'ping'`, `measurementOptions: { 'packets': 2, 'protocol': 'TCP', 'port': 443 }` (3s cap)
   3. `ProbeMethod.tcp80`: `type: 'ping'`, `measurementOptions: { 'packets': 2, 'protocol': 'TCP', 'port': 80 }` (3s cap)
   4. `ProbeMethod.traceroute`: `type: 'traceroute'`, `measurementOptions: { 'protocol': 'ICMP' }` (5s cap)
   - If all executed stages yield zero `validProbes`: `hadPingLoss` → `inconclusive(pingBlocked: true)`; else `anyNoProbes` → `inconclusive(pingBlocked: false)`; else → `LatencyOutcome.failed`.
5. **Traceroute hop parsing (`_parseTracerouteResults`)**:
   - Walk `hops[]` with `hopNumber = idx + 1`. For each hop, collect minimum finite `rtt > 0` from `timings[]` (skip hops with no valid RTT).
   - Compare hop `resolvedAddress` canonically against the target `ip` using `Uri.parseIPv4Address` / `Uri.parseIPv6Address` byte equality (`_sameIp`).
   - If `_sameIp(addr, targetIp)` matches (at any hop) → accept immediately as a direct measurement (`reachedTarget: true`, `minRttMs: hopMinRtt`, `hopNumber: hopNumber`).
   - Else if `addr` is a non-empty valid public IP (`IpGeoService.isValidIp(addr) && !IpGeoService.isPrivateOrReservedIp(addr)`) → update `lastPublicHopAddr`, `lastPublicMinRtt`, `lastPublicHopNumber`.
   - If the target was never reached, accept `(lastPublicHopAddr, lastPublicMinRtt, lastPublicHopNumber)` with `reachedTarget: false` **only when** `lastPublicHopNumber >= 3`; otherwise increment `finishedLoss100Count` (prevents probe-local hop 1–2 stops or private ISP hops from causing false positives).
6. **Two-Tier Verdict Evaluation**:
   Split `validProbes` into `directProbes` (`reachedTarget == true`) and `traceOnlyProbes` (`reachedTarget == false`).
   - **Tier 1 — Hard Physics Proof (runs only when `directProbes.isNotEmpty`)**:
     - `maxDistanceKm = minRtt_ms * 100 + 50 km`.
     - **Anycast check first**: if ≥ 2 candidate groups `> 2,000 km` apart each have a probe with `minRtt <= 30 ms` within `1,000 km`, mark **all** groups `ClusterVerdict.anycast`, rule nothing out, and return `LatencyOutcome.anycast`.
     - **Per-candidate verdict**:
       - `ruledOut`: any direct probe has `maxDistanceKm < distance(probe, anchor) - LocationConsensus.maxGroupSpreadKm`.
       - `verified`: not ruled out and some direct probe within `1,000 km` has `minRtt <= 30 ms`.
       - `plausible`: otherwise.
     - Non-candidate groups within `500 km` of a candidate inherit that candidate's verdict; others are evaluated via `_evaluateAnchor`.
     - If any cluster is `verified` or `ruledOutCount > 0` → return `LatencyOutcome.verified` with `probeMethod`.
   - **Tier 2 — Relative Winner (`_evaluateRelativeLikely`)**:
     Runs when Tier 1 did not fire (`directProbes.isEmpty`) or left every cluster `plausible`. Uses `directProbes.isNotEmpty ? directProbes : traceOnlyProbes`.
     - Map each candidate `cIdx` to its lowest-RTT probe within `probeCandidateMaxKm` (`1,000 km`). Require `>= 2` measured candidates.
     - Sort measured candidates by `minRttMs` ascending (`best`, `second`).
     - Must satisfy all three clearance gates:
       1. `best.minRttMs < likelyMaxRttMs` (`100.0 ms`);
       2. `second.minRttMs >= best.minRttMs * likelyMinRatio` (`2.0×`);
       3. `second.minRttMs - best.minRttMs >= likelyMinMarginMs` (`20.0 ms`).
     - **Incomplete traceroute safeguard** (when `directProbes.isEmpty`, i.e., `traceOnlyProbes` only): additionally require either (a) `>= 2` measured candidates' final public hops share the same border subnet (`_sameBorderSubnet`: identical IP, identical IPv4 `/24`, or identical IPv6 `/48`), **OR** (b) `best.hopNumber >= 4`. Never mark any cluster `verified`, `ruledOut`, or `anycast` from incomplete traceroute data.
     - If qualified: `verdicts[bestIdx] = ClusterVerdict.likely` (all others `plausible`, non-candidates within `500 km` of `bestIdx` inherit `likely`), and return `LatencyOutcome.likely` with `bestEvidence` and `probeMethod`.
     - Otherwise → return `LatencyOutcome.inconclusive` (`pingBlocked: false`).
7. **Result model (`lib/models/geo_models.dart`)**:
   ```dart
   enum ClusterVerdict { unknown, verified, likely, plausible, ruledOut, anycast }
   enum LatencyOutcome { verified, likely, inconclusive, anycast, rateLimited, failed }
   enum ProbeMethod { icmp, tcp443, tcp80, traceroute, mtr }
   enum EvidencePlane { activeRtt, ripeIpMap, bgpRouting, dbConsensus }
   enum ProbeSource { globalping, checkHost }
   ```
   > **v1.0.14 Upgrade (`MultiPlaneAdjudicator`)**: `home_page.dart` now delegates conflict (`> 500 km`) and low-confidence (`share < 50%` or tie) verification to `MultiPlaneAdjudicator` (`lib/services/adjudication/`), which runs **Globalping + Check-Host.cc + RIPE IPmap + RIPEstat/PeeringDB BGP** in parallel (`Wave 1` -> conditional `Wave 2` escalation) and populates `signals`, `routedPrefix`, `originAsn`, `discoveredLocation`, `confidenceOverride`, and `probeSources` on `LatencyVerification` (`AdjudicationReport`). See [ALGO.md](ALGO.md) for the full specification, live-verified quirks, and evidence fusion math. `home_page.dart` applies verdicts via `LocationGroup.copyWith`, re-runs `LocationConsensus.rank` + `summarize`, respects `confidenceOverride`, and keeps `ClusterMapCard` keys stable via `group.originIndex`.
8. **Errors & Cancellation**: only surfaces `rateLimited` / `failed` when all adjudication planes fail simultaneously; cancels shared `http.Client` and guards state via `_verifySeq`.

### Required Tests (`test/ip_geo_test.dart`)
- `ProviderProfiles`: Web set has 10 entries without `ip-api.com`; Android set has 11; `weightOf` for each high-trust name is `3.0`, unknown name `1.0`.
- Weighted ranking: 4 high-trust Tokyo vs 5 standard Utah → Tokyo first, summary `'… (4/9 · weighted majority)'`; equal weights → `tie`; single cluster string unchanged.
- `ip-api.com` parser: success payload, `status: fail` payload, `429`.
- `LatencyVerifier` with `MockClient`: (a) Tokyo `7.7 ms` / Utah `158 ms` → Utah `ruledOut`, Tokyo `verified`, `ruledOutCount == 1`; (b) all `loss: 100` across the 4-stage cascade (`ICMP` → `TCP 443` → `TCP 80` → `traceroute`) → `inconclusive(pingBlocked: true)`; (c) two far-apart `<= 30 ms` probes → `anycast`, nothing ruled out; (d) `429` → `rateLimited`; (e) polling exceeds budget → uses finished probes only / `failed` if none; (f) `422` triggers country-only retry.
- Confidence: verified → high; likely → medium; unresolved conflict → low.
- Widget: auto-verification shows `Verifying by latency…` then `Verified · Tokyo probe 7.7 ms · 1 cluster ruled out`; ruled-out card shows `Ruled out` badge and sorts last; high-trust provider row shows the verified glyph; no `CircularProgressIndicator` anywhere.

### Required Tests: Latency Verification v2 (`test/ip_geo_test.dart`, new `group('Latency Verification v2 …')`)
1. **Relaxed Tier 1 (`30 ms`)**: `22.4 ms` within `1,000 km` → `verified` and far cluster `ruledOut`; Anycast at `24 ms` / `27 ms` (`> 2,000 km` apart) → `anycast`.
2. **Cascade stop at Stage 2 (`TCP 443`)**: ICMP 100% loss → TCP `443` (2 packets, 1 probe/candidate) succeeds → Stages 3 & 4 not called, `probeMethod == ProbeMethod.tcp443`.
3. **Cascade stop at Stage 3 (`TCP 80`)**: ICMP + TCP `443` 100% loss → TCP `80` (2 packets, 1 probe/candidate) succeeds → `traceroute` not called, `probeMethod == ProbeMethod.tcp80`.
4. **Cascade Stage 4 (`traceroute` direct reach)**: ICMP + TCP `443` + TCP `80` blocked → `traceroute` reaches target IP → full Tier 1 (`verified` + `ruledOut`), `probeMethod == ProbeMethod.traceroute`.
5. **Cascade Stage 4 (`traceroute` incomplete border convergence)**: target never answers, probes converge on same `/24` border router (`hop >= 3`) with `19 ms` vs `162 ms` → Tier 2 `LatencyOutcome.likely`, never hard `verified` or `ruledOut`, `ruledOutCount == 0`.
6. **Incomplete `traceroute` early-drop safety**: probe stops at `hop 2` or a private IP (`10.x`) at `1.5 ms` → ignored (`inconclusive` / `pingBlocked`), never falsely verifies wrong city.
7. **Tier 2 `Likely` with direct pings**: Dallas cluster probed at `38.0 ms` (within `1,000 km` of Dallas) vs New York cluster probed at `88.0 ms` (within `1,000 km` of NY, where bounds reach both clusters so neither is ruled out and `38 > 30`) → `LatencyOutcome.likely`, Dallas `ClusterVerdict.likely`, NY `plausible`, `ruledOutCount == 0`.
8. **Tier 2 rejection cases**: (a) both `>= 100 ms` (`140 ms` vs `290 ms`) → `inconclusive`; (b) ratio `< 2×` or margin `< 20 ms` (`32 ms` vs `45 ms`) → `inconclusive`; (c) only 1 candidate has a local probe (`<= 1,000 km`) → `inconclusive`.
9. **`LocationConsensus.rank` & `confidence` with `ClusterVerdict.likely`**: `likely` sorts before `plausible`/`unknown` (even with lower trust weight) and after `verified`; `confidence` returns `ConsensusConfidence.medium`.
10. **Widget (`Likely` state)**: conflict auto-verification resolving as `LatencyOutcome.likely` shows `'Likely · Dallas probe 38.0 ms'`, amber card badge `'Likely · 38.0 ms'`, `'Confidence: medium'` semantics label, promotes Dallas card first, and keeps both cards' maps expanded at full opacity.

### Required Tests: Clustering v2 (`test/ip_geo_test.dart`, new `group('Clustering v2 …')`)
Existing grouping tests must stay green **unchanged** (Mountain View ISO/alias merge, `東京`, Springfield split, tie/majority/plurality, Fiji antimeridian, weighted Tokyo vs Utah). New cases:
1. **Phoenix fallback (regression for the user's screenshot)**: `ipwho.is`, `ipapi.co`, `IPLocate.io`, `IPinfo.io` at `33.4484, -112.0740` + `IP.SB`, `GeoJS`, `ip.guide` at `37.7510, -97.8220`, all `Phoenix / Arizona (or AZ) / United States (or US)`. Expect: `groups.length == 1`, 7 providers, `anchorLatLng` within `1 km` of `33.4484, -112.0740`, `pinMembers.length == 4`, summary `'Phoenix, Arizona, United States (7/7 agree)'`.
2. **Count beats weight**: same as (1). Assert the pin is **not** near Kansas even though the 3 outliers' summed trust weight is `9` vs `4`.
3. **Unweighted pin tie-break (precision, NOT weight)**: 2 high-trust providers (`IP.SB`, `GeoJS`) at coarse `37.7510, -97.8220` (precision 6) vs 2 standard providers (`ipwho.is`, `IPinfo.io`) at `33.4484, -112.0740` (precision 7). Expect the Phoenix pin (`33.4484, -112.0740`) to win—proving trust weight is never used in pin voting.
4. **Same city, different real regions stay split**: `Portland, Oregon, US` (`45.5152, -122.6784`) and `Portland, Maine, US` (`43.6591, -70.2568`) → 2 groups.
5. **Same city, different region naming merges**: `London, England, UK` (`51.5074, -0.1278`) + `London, Greater London, UK` (`51.5072, -0.1276`) → 1 group. `Frankfurt am Main, Hesse, DE` + `Frankfurt, Hessen, DE` (`≤ 25 km`) → 1 group. `Tokyo, Tokyo Prefecture, JP` + `Tokyo, Tokyo Metropolis, JP` → 1 group (via `normalizeRegion` in Phase 1, even if coords differ!). Also test `ON`/`Ontario` (Canada) and `NSW`/`New South Wales` (Australia).
6. **Weak match (region missing on one side)**: region-less `Springfield, US` with coords `≤ 100 km` from `Springfield, Illinois` → merged; region-less with null coords → merged into heaviest; (existing far-coords test → split).
7. **District→city merge**: `Shinjuku, Tokyo, JP` (`35.6938, 139.7034`) + `Tokyo, Tokyo, JP` ×2 (`35.6895, 139.6917`) → 1 group, label `Tokyo, Tokyo, Japan`. `Yokohama, Kanagawa, JP` stays separate.
8. **Unambiguous coarse absorption**:
   - Single US city group (`Phoenix, AZ, US`) + country-only `United States` at `37.7510, -97.8220` → absorbed into Phoenix, `isCoarse == true`, pin stays in Phoenix, `providers.length` includes it.
   - Two competing US city groups (`Phoenix, AZ, US` + `Ashburn, VA, US`) + country-only `United States` at `37.7510, -97.8220` (far from both) → stays in its own coarse group so it does not bias the within-country conflict.
   - Country-only `Japan` with no JP city group → its own coarse group.
9. **Widget**: render the Phoenix case. Expect exactly **one** `ClusterMapCard`, 7 provider rows with **no** coordinate-outlier hint text, and 4 `Marker` widgets (not 7) in the inline `MarkerLayer`.
10. **Latency integration**: `LatencyVerifier` receives the merged Phoenix group (`MockClient` with a Phoenix probe at `8.9 ms`) → `verified`, nothing ruled out.

Acceptance: `flutter analyze` → 0 issues; `flutter test` → all green; bump `pubspec.yaml` to `1.0.11+12` when releasing.

---

## 5. Rendering & Performance Notes

- **Map Layer Isolation & Streaming Stability**:
  - Inline `FlutterMap` instances are wrapped in `RepaintBoundary` + `ClipRect` instead of `Card(clipBehavior: Clip.antiAlias)`, preventing raster tile re-clipping when adjacent widgets animate.
  - `FlutterMap` is keyed per cluster (`ValueKey('$lookupSeq:$detectedIp:${group.originIndex}')`) rather than by the full provider coordinate list so streaming marker arrivals update `MarkerLayer` in place and verification re-ordering preserves tiles without remounting the map; camera bounds adjust smoothly via `MapController` only when new pins expand bounds.
- **Custom Collapsible Sections (`CollapsibleSection`)**: Replaces Material `ExpansionTile` with a lightweight `SizeTransition` (`150ms`, `Curves.easeOutCubic`) and a `RepaintBoundary`-cached body keyed on list identity, preserving expand/collapse state across streaming updates while refreshing rows cleanly when `items` changes.
- **Web Boot Splash Handoff**: `web/index.html` preloads and renders `assets/assets/images/app_icon.png` in `#boot-splash` with a matching progress bar, while `main()` awaits `_precacheAppIcon()` (with a `2500ms` timeout) before `runApp()`. That warms `PaintingBinding.instance.imageCache` before Flutter's first frame is ever built, so frame 0 draws `SplashView` with the logo immediately and `flutter-first-frame` tears down `#boot-splash` without a blank gap.
- **Shimmer Skeleton (`SkeletonLoadingView`)**: Driven by a single `AnimationController` (`1350ms` repeat) updating linear gradients across lightweight placeholder containers.

### Responsive Layout Tiers (`lib/ui/responsive.dart`, v1.0.12)

Design contract: DESIGN §10. **Hard rule: the Compact tier must produce the same widget tree and geometry as v1.0.11** (`Align(topCenter)` → `ConstrainedBox(maxWidth: 460)` → `Container(#F8FAFC, minHeight)` → `RefreshIndicator` → `SingleChildScrollView(padding: 16)` → `Column`). Do not restyle any card.

1. **`lib/ui/responsive.dart`** (pure Dart + `flutter/widgets.dart`, no state):
   ```dart
   enum LayoutTier { compact, medium, expanded }

   const double kMediumMinWidth = 720;
   const double kExpandedMinWidth = 1100;
   const double kExpandedMinHeight = 600;

   LayoutTier layoutTierFor(Size size) {
     if (size.width < kMediumMinWidth) return LayoutTier.compact;
     if (size.width >= kExpandedMinWidth && size.height >= kExpandedMinHeight) {
       return LayoutTier.expanded;
     }
     return LayoutTier.medium;
   }

   class TierMetrics {
     final double maxWidth;        // 460 / 760 / 1280
     final double outerPadding;    // 16 / 20 / 24
     final double singleMapHeight; // 260 / 300 / 380
     final double multiMapHeight;  // 200 / 220 / 280
     static const double sidePaneWidth = 400; // expanded only
     static const double paneGap = 24;        // expanded only
     const TierMetrics._(...);
     static TierMetrics of(LayoutTier tier);
   }
   ```
   Tier is computed from the existing `LayoutBuilder` in `home_page.dart` (`Size(constraints.maxWidth, constraints.maxHeight)` inside `SafeArea(top: false, bottom: false)`), **not** `MediaQuery`, so it reflects the real body width (minus horizontal cutouts) while top/bottom render edge-to-edge under transparent system bars. Vertical `MediaQuery.paddingOf(context)` insets are applied inside scrollables, header, and `RefreshIndicator.edgeOffset`, with subtle edge fade scrims when vertical insets are non-zero.

2. **`home_page.dart` refactor** (behaviour-preserving extraction first, then branch):
   - Extract the header `Row` (icon, title, `_StreamingProgressPill`, Refresh, Search/Close) into `Widget _buildHeader({required bool isStreaming, required bool showSkeleton, LookupResult? result})`.
   - `_buildMinimalSummary(result, tier)`: Compact & Expanded return today's `Column` unchanged. Medium returns `DetectedIpCard`, `SizedBox(height: 10)`, then — if `asnSummary != null` — `IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(flex: 3, child: geoTile), SizedBox(width: 10), Expanded(flex: 2, child: asnTile)]))`, else `geoTile` full width. Build `geoTile` / `asnTile` once (same `StatTile` args as today) and reuse in both branches. `StatTile`'s root `Material` → `Column(stretch)` already fills the stretched height; content stays top-aligned.
   - `_buildLocationCards(result, tier, {bool includeUnavailable = true})`: `mapHeight` from `TierMetrics.of(tier)` (`single` when `locationGroups.length == 1`, else `multi`). Keep `ClusterMapCard` keys (`'cluster:$lookupSeq:$originIndex'`) unchanged. Extract the `Unavailable (N)` card into `Widget? _buildUnavailableCard(result)` so Expanded can place it in the left pane.
   - `build()` branches on tier inside the existing `LayoutBuilder`:
     - **compact**: today's tree verbatim (using the extracted helpers, maxWidth `460`, padding `16`, `ValueKey('skeleton')` when loading).
     - **medium**: same tree with maxWidth `760`, padding `EdgeInsets.all(20)`, medium summary, `SkeletonLoadingView(key: ValueKey('skeleton'), layout: SkeletonLayout.mediumStacked)` while loading.
     - **expanded**: `Align(topCenter)` → `ConstrainedBox(maxWidth: 1280)` → `Container(#F8FAFC, height: constraints.maxHeight)` → `Padding(24, bottom: 0)` → `Column[ _buildHeader(...), SizedBox(14), Expanded(Row(crossAxisAlignment: stretch, children: [ SizedBox(width: 400, child: SingleChildScrollView(controller: _insightScrollController, padding: bottom 24, child: Column[search drawer?, summary | SkeletonLoadingView(layout: SkeletonLayout.summaryOnly), SizedBox(12), unavailable?])), SizedBox(width: 24), Expanded(child: RefreshIndicator(child: SingleChildScrollView(controller: _mapScrollController, physics: AlwaysScrollable, padding: bottom 24, child: locations-without-unavailable | SkeletonLoadingView(layout: SkeletonLayout.locationsOnly)))) ])) ]`.
   - Use distinct `PageStorageKey`s (`'pane:insight'`, `'pane:map'`) and dedicated `_insightScrollController` / `_mapScrollController` on the two expanded scroll views so desktop scrollbars work cleanly without `PrimaryScrollController` multi-attachment conflicts.
   - All state (`_result`, `_showSearch`, `_ipController`, `_verifyingLatency`, seq counters) lives in `_IpGeolocationHomePageState` and is untouched, so tier switches during a live resize preserve lookup state. Do **not** add GlobalKeys to cards.

3. **`SkeletonLoadingView`** (`splash_and_skeleton.dart`): add `final SkeletonLayout layout;` with `enum SkeletonLayout { stacked, mediumStacked, summaryOnly, locationsOnly }` (default `stacked` = today's output, unchanged). `mediumStacked` puts the two stat-tile skeletons in an `IntrinsicHeight` `Row` (`flex 3 : 2`, gap `10`). `summaryOnly` = IP + two stat tiles; `locationsOnly` = location card only. Keep the single `AnimationController` per instance; two instances in Expanded is fine.

4. **`ClusterMapCard` / `FullScreenMapPage` / `summary_cards.dart` / `collapsible_section.dart`**: no changes expected. `ClusterMapCard` already takes `mapHeight` and fits its camera via `MapController` / `buildClusterMapOptions`, which adapts to wider maps automatically (`CameraFit.bounds` padding `36`, `maxZoom 12`).

5. **Web shell**: no change to `web/index.html` / manifest. Flutter re-runs `LayoutBuilder` on browser resize.

#### Required Tests: Responsive Layout (`test/ip_geo_test.dart`, new `group('Responsive Layout …')`)
Set sizes with `tester.view.physicalSize` + `tester.view.devicePixelRatio = 1.0` and `addTearDown(tester.view.reset)`.
1. **`layoutTierFor` unit**: `360×800`, `719×900` → compact; `720×900`, `1099×900`, `1400×599` → medium; `1100×600`, `1920×1080` → expanded. `TierMetrics.of` returns the table values.
2. **Phone regression guard**: Existing widget tests currently run on the default `800×600` surface, which would now be Medium. Add a shared helper `void usePhoneSurface(WidgetTester t)` that sets `700×600` (Compact, and the exact same `460×600` app column geometry as today) and call it at the start of **every pre-existing `testWidgets`**. Those tests must then pass with **zero assertion changes**.
3. **Compact geometry (`412×915` and `700×600`)**: exactly one `ConstrainedBox` with `maxWidth == 460` above the body; app column width `== min(width, 460)`; single cluster map `SizedBox` height `260`; exactly one vertical `SingleChildScrollView` in the body.
4. **Medium (`900×1000`)**: body column width `760` (`ConstrainedBox maxWidth 760`); `Geo Consensus` and `ASN & Owner` tiles share the same top `dy` and equal heights, Geo tile wider than ASN tile (≈ `3:2`); `DetectedIpCard` width equals full column inner width (`720`); without ASN, Geo tile spans full inner width; single map height `300`, multi `220`.
5. **Expanded (`1440×900`)**: header title `dx` < `DetectedIpCard` right edge and header spans the `1232px` inner width; `DetectedIpCard` width `== 400`; first `ClusterMapCard` left `dx ≥ DetectedIpCard right + 24`, width `== 1232 − 400 − 24 = 808`; two independently scrollable `SingleChildScrollView`s; `Unavailable (N)` card lies in the left pane (`dx` < 450 relative to container); single map height `380`, multi `280`; ruled-out card still last and collapsed.
6. **Expanded height guard**: `1400×560` renders Medium (no side-by-side panes).
7. **Skeleton per tier**: during loading at `1440×900`, one `SkeletonLoadingView` with `summaryOnly` in the left pane and one with `locationsOnly` in the right; at `412×915` exactly one `stacked`.
8. **Live resize**: complete a lookup at `412×915`, resize to `1440×900`, then to `900×1000`, then back → no exceptions (`tester.takeException() == null`), same `detectedIp` and consensus text visible each time, no new network calls triggered by resizing (MockClient call count unchanged).

Acceptance: `flutter analyze` → 0 issues; `flutter test` → all green (existing 53 + new); headless Chromium screenshots at `360×800`, `412×915`, `768×1024`, `1024×768`, `1280×800`, `1440×900`, `1920×1080` with `0` page errors and Compact screenshots visually identical to v1.0.11; bump `pubspec.yaml` to `1.0.12+13` when releasing.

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

### Web Deployment (`.github/workflows/deploy.yml`)
- Triggered on pushes to `main` (ignoring `**.md` and `LICENSE` doc-only commits) and `workflow_dispatch`.
- Uses Node 24-ready actions (`actions/checkout@v7`, `actions/upload-pages-artifact@v5`, `actions/deploy-pages@v5`).
- Runs `flutter analyze`, `flutter test`, and `flutter build web --release --base-href "/IPGeo/"`, publishing `build/web` to **GitHub Pages** (`https://activebook.github.io/IPGeo/`).

### Android APK Releases (`.github/workflows/release.yml`)
- Triggered automatically when pushing a version tag matching `v*` (e.g., `v1.0.15`), or manually via `workflow_dispatch`.
- Resolves `build-name` and `build-number`, runs `flutter analyze` and `flutter test`, **requires** release keystore signing via `ANDROID_KEYSTORE_*` GitHub Secrets (refusing debug-signed builds), verifies the APK signing certificates with `apksigner`, builds universal (`IPGeo-<tag>.apk`) and `arm64-v8a` (`IPGeo-<tag>-arm64-v8a.apk`) APKs with `.sha256` checksums, and publishes them to **GitHub Releases**.
