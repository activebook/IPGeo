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
│   │   ├── ip_geo_service.dart      # IP/CIDR checks, parallel IPv4/IPv6 + 10/11-provider fetcher, ASN/error normalization
│   │   ├── location_consensus.dart  # Unicode location normalization, alias resolution, proximity grouping, weighted ranking
│   │   ├── provider_profiles.dart   # Provider trust tiers, weights, platform availability (single source of truth)
│   │   └── latency_verifier.dart    # Globalping RTT measurements + speed-of-light cluster verification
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
   - `ClusterVerdict verdict` (`unknown | verified | plausible | ruledOut | anycast`, default `unknown`) and `ProbeEvidence? evidence` (best probe city/country, `minRttMs`, distance km). Keep the class immutable — add `copyWith`.
3. **`LocationConsensus.group(...)`**: clustering follows **Location Clustering v2** (text-first + majority pin, above). The final sort is `rank(groups)`:
   1. non-`ruledOut` before `ruledOut`;
   2. `verified` before others;
   3. higher `totalWeight`;
   4. higher provider count;
   5. `displayLocation` alphabetical (deterministic).
4. **`LocationConsensus.summarize(groups, validCount)`**:
   - `totalWeight` = sum over **non-ruled-out** groups.
   - Single cluster (`groups.length == 1`) → `'<loc> (<n>/<valid> agree)'` (unchanged string for single cluster to keep existing tests stable).
   - Else `share = top.totalWeight / totalWeight`; label = `tie` if `top.totalWeight == second.totalWeight` (compare with `1e-9` epsilon), `weighted majority` if `share > 0.5`, else `weighted plurality` → `'<loc> (<n>/<valid> · <label>)'`.
5. **Confidence** — new pure function `LocationConsensus.confidence(groups, {required bool verified}) → ConsensusConfidence { high, medium, low }` exactly per DESIGN §7.2 table. "Conflict" = two non-ruled-out groups with anchors `> 500 km` apart (`kConflictDistanceKm = 500`).
6. The streaming pipeline (`lookupStream`) keeps calling `group` + `summarize` per snapshot, so weighting applies progressively at no extra cost.

### Latency Verification via Globalping (new)

**Service**: `lib/services/latency_verifier.dart` → `class LatencyVerifier` with an injectable `http.Client` and `Duration` knobs (for tests).

**API facts (verified 2026-12)**:
- `POST https://api.globalping.io/v1/measurements` → `202` + `{ "id": "…" }`; CORS `Access-Control-Allow-Origin: *` (works on Web and Android, HTTPS).
- `GET https://api.globalping.io/v1/measurements/{id}` → `status: "in-progress" | "finished"`; `results[].probe.{city,country,latitude,longitude}`, `results[].result.stats.{min,avg,loss}` (ping).
- Anonymous limit: **250 probes / hour per IP** (`X-RateLimit-Remaining`, `X-RateLimit-Reset` headers, `429` when exceeded). Each probe counts.

**Algorithm**:
1. **Trigger** (orchestrated in `home_page.dart`, *not* inside `lookupStream`, so `lookup()`/streaming semantics stay untouched):
   - Only after `LookupResult.isComplete == true`, only for public IPs, only when `locationGroups.length >= 2` with a conflict (`> 500 km`) → **auto**.
   - Otherwise keep the latency status footer hidden (`_verifyingLatency || result.verification != null`), keeping `Retry` only when a conflict auto-verification hits `rateLimited` or `failed`.
   - Skip entirely when the in-memory cache has a result for the same IP `< 30 min` old (`Map<String, LatencyVerification>` keyed by IP).
2. **Candidate selection**: up to **3** top-ranked groups whose anchors are mutually `> 500 km` apart.
3. **Measurement** (one POST for all candidates):
   ```json
   {
     "type": "ping",
     "target": "<ip>",
     "locations": [
       { "magic": "<city>, <country>", "limit": 1 },
       { "magic": "<country>", "limit": 1 }
     ],
     "measurementOptions": { "packets": 3 }
   }
   ```
   Two location entries per candidate (city-level first, country-level fallback) ⇒ max **6 probes per verification** (~40 verifications/hour). If the city is empty use only the country entry. On `422` (no matching probes), retry once using country-only entries.
4. **Polling**: `GET` every `500 ms` until `status == "finished"`, overall budget **`8 s`** (`verifyTimeout`). Probes still pending at the deadline are ignored.
5. **Per-probe bound**: use `stats.min` (never `avg`). Skip probes with `loss == 100` or null `min`.
   - `maxDistanceKm = minRtt_ms * 100` (≈ 200 km/ms fiber, round trip halved) **+ 50 km** slack for probe-location imprecision.
6. **Verdict per candidate group** (distance = Haversine from probe to `group.anchorLatLng`):
   - `ruledOut` — **any** valid probe's bound is smaller than `distance(probe, anchor) − LocationConsensus.maxGroupSpreadKm`.
   - `verified` — not ruled out **and** some probe with `minRtt ≤ 10 ms` lies within `1,000 km` of the anchor.
   - `plausible` — otherwise (consistent but unconfirmed).
   - Groups that were not candidates (small, < 500 km from a candidate) inherit the verdict of the nearest candidate if within `500 km`, else are tested against all probe bounds the same way.
7. **Anycast detection**: if ≥ 2 candidate groups `> 2,000 km` apart each have a probe with `minRtt ≤ 10 ms`, mark **all** groups `anycast`, do **not** rule anything out, and report `LatencyOutcome.anycast`.
8. **ICMP blocked**: if all probes report `loss == 100`, retry once with `"measurementOptions": { "packets": 3, "protocol": "TCP", "port": 443 }`. Still nothing → `LatencyOutcome.inconclusive`.
9. **Result model**:
   ```dart
   enum LatencyOutcome { verified, inconclusive, anycast, rateLimited, failed }
   class LatencyVerification {
     final String ip;
     final LatencyOutcome outcome;
     final Map<int, ClusterVerdict> verdictsByGroupIndex; // index into the input groups list
     final ProbeEvidence? bestEvidence;                   // lowest-RTT probe, for the status row
     final int ruledOutCount;
     final DateTime measuredAt;
   }
   ```
   `LookupResult` gains `LatencyVerification? verification` plus `copyWith`. `home_page.dart` applies verdicts via `LocationGroup.copyWith`, re-runs `LocationConsensus.rank` + `summarize`, and `setState`s the new result. Keep `ClusterMapCard` keys stable across re-ranking: add an `int originIndex` to `LocationGroup` (its index in the settled, pre-verification list) and key cards as `cluster:${lookupSeq}:${group.originIndex}` so verification re-ordering moves existing map widgets instead of remounting them (during streaming `originIndex` equals the current list index, preserving today's behavior).
10. **Errors**: `429` → `rateLimited` (show Retry after `X-RateLimit-Reset`); network/timeout/5xx → `failed`. Messages pass through `IpGeoService.formatError` (no URIs).
11. **Cancellation**: a new lookup, refresh, or dispose cancels the in-flight verification (`_verifySeq` guard + closing its `http.Client`), mirroring `_cancelActiveLookup()`.
12. **Injection for tests**: `IpGeolocationApp`/`HomePage` accept an optional `LatencyVerifyFn` typedef (`Future<LatencyVerification> Function(String ip, List<LocationGroup> groups)`).

### Required Tests (`test/ip_geo_test.dart`)
- `ProviderProfiles`: Web set has 10 entries without `ip-api.com`; Android set has 11; `weightOf` for each high-trust name is `3.0`, unknown name `1.0`.
- Weighted ranking: 4 high-trust Tokyo vs 5 standard Utah → Tokyo first, summary `'… (4/9 · weighted majority)'`; equal weights → `tie`; single cluster string unchanged.
- `ip-api.com` parser: success payload, `status: fail` payload, `429`.
- `LatencyVerifier` with `MockClient`: (a) Tokyo `7.7 ms` / Utah `158 ms` → Utah `ruledOut`, Tokyo `verified`, `ruledOutCount == 1`; (b) all `loss: 100` twice → `inconclusive` and the TCP retry body was sent; (c) two far-apart `< 10 ms` probes → `anycast`, nothing ruled out; (d) `429` → `rateLimited`; (e) polling exceeds budget → uses finished probes only / `failed` if none; (f) `422` triggers country-only retry.
- Confidence: verified → high; unresolved conflict → low.
- Widget: auto-verification shows `Verifying by latency…` then `Verified · Tokyo probe 7.7 ms · 1 cluster ruled out`; ruled-out card shows `Ruled out` badge and sorts last; high-trust provider row shows the verified glyph; no `CircularProgressIndicator` anywhere.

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

Acceptance: `flutter analyze` → 0 issues; `flutter test` → all green; bump `pubspec.yaml` to `1.0.9+10` when releasing.

---

## 5. Rendering & Performance Notes

- **Map Layer Isolation & Streaming Stability**:
  - Inline `FlutterMap` instances are wrapped in `RepaintBoundary` + `ClipRect` instead of `Card(clipBehavior: Clip.antiAlias)`, preventing raster tile re-clipping when adjacent widgets animate.
  - `FlutterMap` is keyed per cluster (`ValueKey('$lookupSeq:$detectedIp:${group.originIndex}')`) rather than by the full provider coordinate list so streaming marker arrivals update `MarkerLayer` in place and verification re-ordering preserves tiles without remounting the map; camera bounds adjust smoothly via `MapController` only when new pins expand bounds.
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
