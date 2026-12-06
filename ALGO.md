# IPGeo Next-Gen Algorithm Specification: Multi-Plane Parallel IP Geolocation & Adjudication

This document specifies **IPGeo's next-generation IP geolocation and adjudication architecture** (targeted for `v2.0` / post-`v1.0.13`). It evolves `IPGeo` from a commercial-DB aggregator with a single active-ping tiebreaker into a **four-plane parallel geolocation & evidence-fusion engine** that combines **dual distributed probing (Globalping + Check-Host.cc)**, **RIPE IPmap infrastructure intelligence**, **BGP routing & operator geofeed topology**, and **weighted commercial consensus priors**.

> Status: **Implemented in `v1.0.14`**. Authoritative algorithm & architecture specification alongside [DESIGN.md](DESIGN.md) and [TECH.md](TECH.md).

---

## 1. Executive Summary & Critique of Current Algorithm (`v1.0.13`)

### What `v1.0.13` Already Does Well
- **Stage 1 — Fast Streaming Prior (`IpGeoService.lookupStream` + `LocationConsensus` v2)**:
  Fans out to 10 (Web) / 11 (Android, adding `ip-api.com`) commercial geolocation APIs within a `5s` cap, clusters by normalized `(city, region, country)` text identity before coordinates, selects an unweighted majority neighborhood pin (blocking outlier DB centroids from splitting cities), and ranks clusters by trust weights (`3.0` high tier vs `1.0` standard tier).
- **Stage 2 — Active Physics Tiebreaker (`LatencyVerifier`)**:
  Triggers automatically when settlement shows a conflict (`> 500 km` apart) and runs a 4-stage Globalping cascade (`ICMP Ping -> TCP 443 -> TCP 80 -> Traceroute`) evaluated with two-tier physics thresholds (`<= 30 ms` hard speed-of-light verification/rule-out vs `< 100 ms` + `2.0x` ratio + `20 ms` margin relative winner).

### Five Architectural Gaps Addressed by This Specification

| # | Current Limitation (`v1.0.13`) | Impact in Production | Solution in Next-Gen Architecture |
| :--- | :--- | :--- | :--- |
| 1 | **Single Active-Probe Dependency (Globalping-only)** | Hitting Globalping's anonymous `250 probes/hr` cap, ISP filtering of `api.globalping.io`, or probe unavailability leaves the UI stuck at `Latency check unavailable`. | **Dual-Engine Active Physics (Plane 1)**: Launch **Check-Host.cc** (`250 req/hr` anonymous, ~56 non-Tor global nodes) in parallel with **Globalping**, sharing one unified probe pool so either engine seamlessly covers the other. |
| 2 | **Targeted-Only Probing Blind Spot** | Globalping probes only the top 3 DB-proposed cities (`limit: 1` each). If *all* DBs place a European server at a US corporate HQ, no European probe is scheduled. | **Worldwide One-Shot Fan-Out (`Check-Host.cc`)**: A single `POST /ping` without `region` fans out to all ~56 nodes across 37 countries in 1 quota unit, catching true low-RTT regions missed by every commercial DB and feeding **Unlisted Real-Location Discovery**. |
| 3 | **Missing Infrastructure Geolocation (`RIPE IPmap`)** | Ignores RIPE NCC's dedicated core-infrastructure engines (RIPE Atlas `latency` / `single-radius`, `simple-anycast`, PeeringDB `ixp`, and CAIDA `sc_hoiho` `reverse-dns`). | **Plane 2 (`RIPE IPmap`)**: Query `ipmap-api.ripe.net/v1/locate/{ip}/best` in parallel on every adjudication to inject IXP, Atlas-radius, and anycast evidence. |
| 4 | **Missing BGP / Routing / Geofeed Plane** | Ignores live BGP announced prefix, origin ASN, RIPE RIS Looking Glass 1-hop collector locality, geographic BGP communities, operator RFC 8805/9632 geofeeds, PeeringDB facility locality, and PTR geohints. | **Plane 3 (BGP & Routing Intelligence)**: Run parallel **RIPEstat** (`network-info`, `prefix-overview`, `whois`, `reverse-dns-ip`, soft-capped `looking-glass`) + scope-gated **PeeringDB** lookups while enforcing strict scientific safeguards against corporate WHOIS/global backbone falsehoods. |
| 5 | **Sequential Failure Without Multi-Plane Fusion** | When ICMP and TCP are firewalled (e.g., `193.0.6.139` RIPE NCC), Globalping alone gives up or relies solely on incomplete traceroute without corroboration. | **Wave 1 / Wave 2 Parallel Execution + Unified 4-Plane Fusion**: Fire Plane 1A, Plane 1B, Plane 2, and Plane 3 **concurrently at `t = 0s`**, escalating to TCP/MTR/Traceroute only if needed, and fusing all orthogonal evidence mathematically. |

---

## 2. High-Level Architecture (4-Plane Parallel Pipeline)

```mermaid
flowchart TD
    S1["Stage 1: Streaming DB Prior (10 Web / 11 Android APIs, 0-5s)"] --> LC["LocationConsensus v2 (Text-First Clusters + Majority Pin + Trust Weights)"]
    LC --> GATE{"Adjudication Gate: Public IP AND (Conflict > 500 km OR Low Confidence)"}
    GATE -- "Unanimous / Single Cluster" --> DONE_CLEAN["Fast Path: Keep Consensus (No Extra Quota)"]
    GATE -- "Adjudicate (Parallel Wave 1 at t = 0s)" --> P1A["Plane 1A: Globalping ICMP Ping (<=3 candidates, max 6 probes, 4s cap)"]
    GATE -- "Adjudicate (Parallel Wave 1 at t = 0s)" --> P1B["Plane 1B: Check-Host.cc Worldwide POST /ping (56 non-Tor nodes, 4.5s cap)"]
    GATE -- "Adjudicate (Parallel Wave 1 at t = 0s)" --> P2["Plane 2: RIPE IPmap GET /v1/locate/{ip}/best (3s cap)"]
    GATE -- "Adjudicate (Parallel Wave 1 at t = 0s)" --> P3["Plane 3: RIPEstat Parallel Bundle -> Scope-Gated PeeringDB"]

    P1A --> W1CHECK{"Wave 1 Active Direct Replies > 0?"}
    P1B --> W1CHECK

    W1CHECK -- "No AND hadPingLoss == true (Wave 2 Parallel Escalation)" --> W2A["Globalping Cascade: TCP 443 (3s) -> TCP 80 (3s) -> Traceroute (5s)"]
    W1CHECK -- "No AND hadPingLoss == true (Wave 2 Parallel Escalation)" --> W2B["Check-Host Cascade: TCP 443 (3.5s) -> TCP 80 (3s) -> MTR (candidate regions, 5s)"]

    W1CHECK -- "Yes (Direct RTTs Acquired)" --> FUSE["Stage 3: 4-Plane Evidence Fusion & Adjudication (15s Hard Budget)"]
    W2A --> FUSE
    W2B --> FUSE
    P2 --> FUSE
    P3 --> FUSE

    FUSE --> STEP1["Step 1: Anycast Consensus Gate"]
    STEP1 --> STEP2["Step 2: Tier 1 Hard Physics (Verify / Rule-Out / Unlisted Discovery)"]
    STEP2 --> STEP3["Step 3: Tier 2 Multi-Plane Evidence Fusion (E(c) + P4_prior)"]
    STEP3 --> STEP4["Step 4: AdjudicationReport + 30m Cache + Cluster Ranking"]
```

### Trigger Policy (Quota-Respectful Yet Complete)
Adjudication runs automatically once `LookupResult.isComplete == true` on a valid public IPv4 or IPv6 address when **either**:
1. `LocationConsensus.hasConflict(groups) == true` (at least two non-ruled-out cluster anchors separated by `> 500 km`), **OR**
2. `ConsensusConfidence == ConsensusConfidence.low` (weighted tie or leading cluster share `< 50%`, even if multi-cluster spread is ambiguous or anchor coordinates are coarse).

> Unanimous single-cluster lookups (`> 500 km` absent and single cluster) stay fast and avoid burning Check-Host / Globalping anonymous quotas on every page load, while users/callers can also invoke `MultiPlaneAdjudicator.adjudicate(ip, groups)` directly on demand.

### Two-Wave Execution Schedule (`15s` Overall Hard Ceiling)
- **Wave 1 (Parallel at `t = 0s`)** launches four independent branches concurrently via `Future.wait`:
  1. **Plane 1A (`Globalping`)**: Stage 1 `ICMP` ping targeting up to 3 mutually conflicting clusters (`max 6 probes`, `4s` cap).
  2. **Plane 1B (`Check-Host.cc`)**: Single worldwide `POST /ping` (`timeout: 1500` ms, `repeatchecks: 0`) polling `/report/{uuid}` up to `4.5s` or early completion (`>= 85%` of online nodes reported and either fast `<= 30 ms` matches settled or `>= 3.0s` elapsed). Costs **1 check-host request** regardless of candidate count.
  3. **Plane 2 (`RIPE IPmap`)**: `GET https://ipmap-api.ripe.net/v1/locate/{ip}/best?client=ipgeo` (`3s` cap).
  4. **Plane 3 (`BGP & Routing`)**: Concurrent RIPEstat calls (`network-info`, `prefix-overview`, `whois`, `reverse-dns-ip` with `3s` cap + `looking-glass` with **`5s` non-blocking soft cap**) followed immediately by `PeeringDB` (`net?asn={originAsn}&depth=2`, `2.5s` cap, `24h` in-memory ASN cache) once the origin ASN resolves.
- **Wave 2 (Conditional Parallel Protocol Escalation)** triggers **only** when Wave 1 (`Plane 1A + Plane 1B`) finishes with **0 direct replies** (`directProbes.isEmpty`) AND at least one active engine reported `100%` probe loss (`hadPingLoss == true`), within the remaining `15s` overall deadline:
  - **Globalping Cascade**: Sequential `TCP 443 (3s) -> TCP 80 (3s) -> ICMP Traceroute (5s)` (`max 3 probes` per stage; skips remaining stages if `429` or `httpFailed` without `100%` loss).
  - **Check-Host.cc Cascade** (runs in parallel with Globalping Wave 2): `POST /tcp` port `443` (worldwide or candidate regions, `3.5s` cap) -> `POST /tcp` port `80` (`3s` cap) -> `POST /mtr` (`region`: unique candidate `countryCode` list, max 6 codes, `repeatchecks: 2`, `timeout: 2000`, `5s` cap).
  - Because Globalping and Check-Host cascades run independently, an HTTP `429` rate limit or network block on either service never interrupts the other.

---

## 3. External API Capabilities, CORS, Rate Limits & Live-Verified Quirks

Every endpoint below was tested live on **2026-12-06** with `Origin: https://activebook.github.io` to verify Flutter Web (browser CORS + preflight) and Android compatibility without API keys.

### Verified Active & Passive API Matrix

| Service | Endpoint(s) | Web CORS | Auth / Quota | Typical Latency | Role in Pipeline |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Globalping** | `POST /v1/measurements`, `GET /v1/measurements/{id}` | `ACAO: *` | Keyless (`250 probes/hr` / IP, `X-RateLimit-Reset`) | `1.5–4.0s` | **Plane 1A**: targeted sub-ms (`0.01 ms`) ICMP/TCP/Traceroute across 1,000+ probes. |
| **Check-Host.cc** | `GET /locations`, `POST /{ping,tcp,mtr}`, `GET /report/{uuid}` | `ACAO: *` + `OPTIONS 204` (`content-type,accept`) | Keyless (`6/10s`, `30/min`, `250/hr` / IP; target normal `11/10s`, `39/min`, `200/hr`, `2000/d`) | Dispatch `0.35s`; Report `1.5–3.5s` | **Plane 1B**: single-call worldwide fanout (`~56` non-Tor nodes, `37` countries) + Wave-2 TCP/MTR. |
| **RIPE IPmap** | `GET https://ipmap-api.ripe.net/v1/locate/{ip}/best?client=ipgeo` | `ACAO: *` | Keyless (fair-use ToS) | `0.3–0.6s` | **Plane 2**: infrastructure engines (`ixp`, `latency`, `single-radius`, `simple-anycast`, `reverse-dns`, `crowdsourced`, `worlds`). |
| **RIPEstat** | `network-info`, `prefix-overview`, `whois`, `reverse-dns-ip`, `looking-glass` (`sourceapp=ipgeo`) | `ACAO: *` | Keyless (max **8 concurrent reqs/IP**; register if `> 1,000/day`) | Fast endpoints `0.3–1.1s`; `looking-glass` `0.5–15s+` (`5s` soft cap) | **Plane 3**: BGP origin ASN/prefix, RFC 8805/9632 `geofeed:` & `geoloc:`, RIS collector 1-hop locality & NLNOG `community_info`, PTR records. |
| **PeeringDB** | `GET https://www.peeringdb.com/api/net?asn={asn}&depth=2` | Dynamic `ACAO: <Origin>` | Keyless (~`1 req/s` anonymous throttle, 15m CDN cache) | `0.4–1.0s` | **Plane 3**: scope-gated facility & IXP footprint for regional/single-metro ASNs (cached `24h` by ASN). |

### Live-Verified Empirical Quirks (Critical Implementation Constraints)

#### A. Check-Host.cc (`https://api.check-host.cc`)
1. **Live Node Inventory (`59` total across `37` countries; `EU: 38, AS: 10, NA: 5, AU: 1, SA: 1, AF: 1, AN: 3`)**:
   - **Tor Exit Nodes (`3` nodes — MUST EXCLUDE)**: `T1-TOR-1`, `T1-TOR-2`, `T1-TOR-3` report `continent: "AN"`, `countryCode: "T1"`, `city: "Onion"` while carrying US/DE/CH coordinates (`266–506 ms` Tor circuit RTT). Filter condition: `countryCode == 'T1' || continent == 'AN' || locationName.startsWith('T1-')`.
   - **Satellite Probe (`DE-KOB-Starlink` — GUARDED)**: Koblenz Starlink adds ~`15–40 ms` LEO orbital hop (`16 ms` even to nearby targets). Tag `isSatellite = locationName.contains('Starlink')` so it can contribute to broad regional sanity checks but is **excluded from tight `<= 30 ms` verification and Tier-1 `ruledOut` deductions**.
2. **22 of 59 Nodes Have `latitude: null, longitude: null`**:
   - Missing coordinates were observed on major hubs including `JP-TOK-Pumpcloud` (`Tokyo, JP`), `FR-PAR-Datacamp` (`Paris, FR`), `CA-MON-OVH` (`Montreal, CA`), `IN-BLR-DIGIRDP` (`Bangalore, IN`), `NL-AMS-Hypernex` (`Amsterdam, NL`), `DE-FFM-KRK`/`DE-FRA-PacketsDecreaser`/`DE-FRA-PHYLEX` (`Frankfurt am Main, DE`), `DK-GLO-Glesys`, `HU-BUD-M247`, `IL-PET-Cloudlease`, `IR-TEH-ParsAbr`, `LT-PIL-Informa`, `LV-RIG-Fibergrid`, and `MD-CHI-Trabia`.
   - **Mitigation**: Fetch `/locations` once (cache `24h`), use node `latitude/longitude` when valid, and fall back to an embedded `CheckHostCityCoords` lookup table keyed by normalized `(countryCode, city)` (`~45` city centroids). Ignore nodes whose coordinates remain unknown.
3. **Integer-ms Floor Truncation on `/ping` & `/tcp` vs Float `Best` on `/mtr`**:
   - In `POST /ping` (`140.82.121.4`) and `POST /tcp`, `checks[0].connectiontime` is an **integer** (`0`, `1`, `2`, `4`, ...), where `connectiontime: 0` represents `< 1.0 ms`! Treat truncated values as `upperBoundMs = connectiontime + 1.0` for speed-of-light safety by assigning `quantizationSlackKm = 150.0` (`1.0 ms * 100 km/ms + 50 km` baseline) instead of `50.0 km`.
   - In contrast, `POST /mtr` returns `float` milliseconds (`Best`, `Avg`, `Last`, `Wrst`, e.g., `2.893 ms`), using normal `quantizationSlackKm = 50.0`.
4. **Polymorphic `checks` JSON Shape Across Endpoints**:
   - `/ping` and `/tcp`: `data[node].checks` is a `List<Map>` where `status == 1` means reachable and `connectiontime` is RTT ms.
   - `/mtr`: `data[node].checks` is a **`Map`** `{ "data": { "mtr": {...}, "hubs": [ { "count": 1, "host": "...", "Loss%": 0, "Best": 2.893, "Avg": ..., "PTR": "...", "ASN": "..." } ] } }` (`Loss% == 100` / `host == "-"` indicates an unresponsive hop).
   - **Polling nuance**: Check-Host `/report/{uuid}` does not always include a top-level terminal `"finished"` boolean (`data` can be `[]` initially before populating per-node keys). Poll on `400 ms` intervals comparing `data.keys.length` vs expected node count, stopping early once `>= 85%` of eligible nodes report or the stage deadline expires (consuming whatever nodes reported cleanly).
5. **Partial IPv6 Support on Check-Host Nodes**:
   - Testing `2606:4700:4700::1111` confirmed some German/Dutch Check-Host nodes succeed (`status: 1`) while others return `status: 0, connectiontime: 0` on IPv6. **Rule**: Never treat partial `status: 0` on IPv6 as `pingBlocked` as long as `>= 1` node succeeded; only increment `hadPingLoss` when **zero** nodes succeeded.
6. **CORS Allowed Request Headers**:
   - `OPTIONS` preflight explicitly returns `Access-Control-Allow-Headers: content-type,accept` (`max-age: 0`). Never send non-simple custom headers (like `X-Custom-*` or unguarded `User-Agent` from Web browsers) to `api.check-host.cc`, otherwise browser preflight will fail.

#### B. RIPE IPmap (`https://ipmap-api.ripe.net/v1/locate/{ip}/best`)
- Response provides `location` (`cityName`, `stateName`, `countryCodeAlpha2`, `latitude`, `longitude`, `score`), `alternatives` (`[{ "id": "AMSTERDAM-NL-...", "score": 38 }]` — IDs only, without lat/lng unless parsed from ID prefix or matched against known clusters), and `metadata.service.contributions[ip].engines[]` listing each contributing engine (`crowdsourced`, `simple-anycast`, `ixp`, `latency`, `single-radius`, `reverse-dns`, `worlds`) with `type`, `empty`, `scoreFactor`, and `metadata`.
- **Critical Nuance**: Testing GitHub unicast `140.82.121.4` returned `latency: { empty: false, metadata: { numClusters: 2, anycast: true } }` while `simple-anycast: { empty: true, metadata: { anycast: false } }`! Because nearby Frankfurt/Amsterdam probe jitter can yield `numClusters: 2` on unicast IPs, **never declare anycast from `latency.metadata.anycast` alone**: require `simple-anycast.metadata.anycast == true` OR (`latency.metadata.numClusters >= 3` with intercontinental alternatives).
- Returns `location: null` cleanly when unmapped (e.g., GCP `34.44.133.145`), which must contribute `0` (neutral) without error.

#### C. RIPEstat (`https://stat.ripe.net/data/...`) & PeeringDB (`https://www.peeringdb.com/api/net`)
- **Excluded / Timed-Out Endpoints (Measured Live)**:
  - `api.bgpview.io` — dead domain (`Errno -2 Name or service not known`). Do **not** integrate.
  - `stat.ripe.net/data/bgp-state` and `routing-status` — consistently exceeded `8s` read timeouts. Replaced cleanly by fast `network-info` (`~0.38s`) + `prefix-overview` (`~0.42s`).
- **RIPEstat `looking-glass`**: Returns all 23 live RIS Route Collectors (`RRC00..RRC26`) with `rrc`, `location`, `peers[].{asn_origin, as_path, community, community_info, peer_location, next_hop, prefix}`. Response size is ~`143 KB` and latency ranges from `< 1s` to `> 12s` under RIPE backend load. Always pass `&sourceapp=ipgeo` and enforce a **non-blocking `5s` soft timeout**: if `looking-glass` times out, the other Plane 3 calls (`network-info`, `prefix-overview`, `whois`, `reverse-dns-ip`) and Planes 1/2 proceed uninterrupted.
- **RIPEstat `rir-geo` & WHOIS `country:`**: Return `"US"` for Frankfurt server `140.82.121.4` (`San Francisco, CA`) and `"AU"` for global anycast `1.1.1.1`. **Must never be used as direct geolocation evidence.** Only explicit per-prefix `geofeed:` / `geoloc:` records count.
- **PeeringDB `net?asn={asn}&depth=2`**: Voluntary database. Live test on Google Cloud `AS396982` showed `info_scope: "Not Disclosed"` and only 4 Middle East facilities (`Doha`, `Dammam`) despite hosting `34.44.133.145` in Council Bluffs, Iowa! Therefore, PeeringDB evidence is strictly gated by `info_scope` + `100%` locality coherence and can never rule out a location.

---

## 4. Plane-by-Plane Deep Dive (Algorithms, Formulas & Safeguards)

### Plane 1: Active Physics Engine (`GlobalpingProbeClient` + `CheckHostClient`)

Both Globalping and Check-Host emit normalized `ActiveProbe` measurements into one shared pool:

```dart
enum ProbeSource { globalping, checkHost }
enum ProbeMethod { icmp, tcp443, tcp80, traceroute, mtr }

class ActiveProbe {
  final ProbeSource source;
  final ProbeMethod method;
  final String city;
  final String country;          // Normalized via LocationConsensus.normalizeCountry
  final LatLng latLng;
  final double minRttMs;
  final double quantizationSlackKm; // 50.0 (float) or 150.0 (integer-ms truncated)
  final bool reachedTarget;
  final int hopNumber;
  final String? borderIp;
  final String? borderPtr;       // Captured from MTR / traceroute resolvedHostname
  final bool isSatellite;        // True for Starlink etc. (excluded from tight <=30ms & rule-outs)
}
```

#### Physical Equations & Safety Guards
1. **Speed-of-Light Upper Bound (Accounting for Optical Refractive Index ~`1.5x` and Routing Detours)**:
   $$d_{\max}(p) = \text{RTT}_{\min}(p) \times 100\text{ km/ms} + \text{quantizationSlackKm}(p)$$
   - `quantizationSlackKm(p)`: `50.0 km` for Globalping (`0.01 ms` float precision) and Check-Host `/mtr` (`0.001 ms` float `Best`), `150.0 km` for Check-Host integer-ms `/ping` and `/tcp` (covers `[0, 1) ms` floor truncation at `100 km/ms` plus `50 km` city-centroid tolerance).
2. **Rule-Out Predicate**:
   A direct non-satellite probe $p$ (`reachedTarget == true && !p.isSatellite`) rules out anchor $A$ if:
   $$d_{\max}(p) < \text{distance}(p.\text{latLng}, A) - \text{maxGroupSpreadKm} \quad (\text{maxGroupSpreadKm} = 100\text{ km})$$
   **Single-Probe Outlier Guard (Critical for Crowdsourced Vantage Points)**: Before probe $p$ is allowed to issue a `ruledOut` verdict, check if at least `2` *other* direct non-satellite probes $q$ lie within `150 km` of $p$. If `>= 2` neighboring probes exist and **all** of them measure `q.minRttMs > 3.0 * p.minRttMs + 30.0`, classify $p$ as an anomalous/mislocated probe (or local transparent proxy) and strip its `ruledOut` authority.
3. **Hard Verification Predicate**:
   Anchor $A$ is locally verified when not ruled out and some direct non-satellite probe $p$ has:
   $$\text{minRttMs}(p) \le 30.0\text{ ms} \quad \text{AND} \quad \text{distance}(p.\text{latLng}, A) \le 1000.0\text{ km}$$
4. **Traceroute & Check-Host MTR Hop Unification**:
   - Walk `hops[]` / `hubs[]` sequentially (`hopNumber = 1..N`).
   - If hop address equals target IP canonically (byte-wise IPv4/IPv6 comparison), record `reachedTarget = true`, `minRttMs`, and stop walking.
   - Otherwise track the deepest public IP hop (`isValidIp && !isPrivateOrReservedIp && host != '-'`) with valid `Best`/`rtt > 0` (`lastPublicHopAddr`, `lastPublicHopPtr`, `lastPublicMinRtt`, `lastPublicHopNumber`).
   - Emit an incomplete trace measurement (`reachedTarget = false`) **only if** `lastPublicHopNumber >= 3` (blocking local CPE / ISP gateway hops 1–2 from polluting city attribution). Always retain `lastPublicHopPtr` so Plane 3 can inspect border-router city codes even when Wave 2 hits firewall drops!
5. **Unlisted Real-Location Discovery (Check-Host Worldwide Advantage)**:
   When every Stage-1 commercial cluster is `ruledOut` by valid direct probes AND at least one corroborated direct non-satellite probe exists with `minRttMs <= 30.0 ms` (`>= 2` probes within `500 km` or single `< 30 ms` probe corroborated within `500 km` by RIPE IPmap or Plane 3), populate `DiscoveredLocation(city, country, latLng, minRttMs, corroboratedBy)` on `AdjudicationReport`. This catches cases where 10/11 geo DBs still hold stale headquarters data for a newly migrated server.

---

### Plane 2: RIPE IPmap Engine (`RipeIpMapClient`)

Queries `GET https://ipmap-api.ripe.net/v1/locate/{ip}/best?client=ipgeo` (`3s` timeout).

1. **Candidate Matching**:
   - Compare IPmap's top `location` (`cityName`, `countryCodeAlpha2`, `(latitude, longitude)`) against each cluster anchor $A_c$:
     - **Metro Match**: `distance(ipMap.latLng, A_c) <= 150 km` **or** (`normalizeCountry` matches and `normalizeCity` matches).
     - **Country Match (fallback)**: `normalizeCountry` matches with distance `> 150 km`.
2. **Engine-Specific Scoring (`P2_ipmap(c)`, max `3.0` points)**:
   Inspect active (non-empty) entries in `metadata.service.contributions[ip].engines[]`:

   | Highest Non-Empty IPmap Engine Tier | Metro Match Score | Country-Only Score | Rationale |
   | :--- | :--- | :--- | :--- |
   | **`ixp`** (PeeringDB IXP LAN) OR **`latency`/`single-radius`** (`numClusters == 1` & `!anycast`) | **`+3.0`** | `+0.5` | Direct router-interface / IXP ground truth or tight Atlas single-cluster triangulation |
   | **`crowdsourced`** OR **`reverse-dns`** (CAIDA `sc_hoiho` verified pattern) | **`+2.0`** | `+0.5` | Community-verified / operator hostname schema |
   | **`worlds`** only | **`+1.0`** | `+0.25` | Lexical city match in registry hints (weaker signal) |
   | `location == null` | `0.0` | `0.0` | Neutral (never treated as error or conflict) |

3. **Anycast Extraction**:
   `ipMapAnycast = (simpleAnycast.metadata.anycast == true) || (latency.metadata.numClusters >= 3 && hasIntercontinentalAlternatives(alternatives))`
   *(Guards against `numClusters: 2` false positives on European unicast servers such as `140.82.121.4`.)*

---

### Plane 3: BGP Routing, Operator Geofeeds, PeeringDB & rDNS (`BgpRoutingClient`)

> **Core Invariant**: BGP announces prefixes across global backbone networks, not physical GPS rooms. Therefore **Plane 3 NEVER issues `ClusterVerdict.ruledOut`**, **NEVER scores RIR `rir-geo` / corporate WHOIS country fields**, and caps total Plane 3 contribution per cluster at **`3.5` points** so correlated routing metadata cannot override direct speed-of-light physics.

#### Parallel Request Plan (Under RIPEstat 8-Concurrent-Req/IP Cap)
1. **Batch A (Fired in Parallel at `t = 0s`, 5 requests total)**:
   - `network-info/data.json?resource={ip}&sourceapp=ipgeo` (`3s`) -> `prefix`, `asns[]`
   - `prefix-overview/data.json?resource={ip}&sourceapp=ipgeo` (`3s`) -> `announced`, `asns[].{asn, holder}`
   - `whois/data.json?resource={ip}&sourceapp=ipgeo` (`3s`) -> `records[]` (scan for RFC 8805/9632 `geofeed:` and RIPE `geoloc:`)
   - `reverse-dns-ip/data.json?resource={ip}&sourceapp=ipgeo` (`3s`) -> target `PTR` hostname(s)
   - `looking-glass/data.json?resource={ip}&sourceapp=ipgeo` (`5s` soft cap) -> 23 RIS `rrcs[]` with `location` & `peers[]`
2. **Batch B (Fired as soon as `network-info` / `prefix-overview` resolves a primary Origin ASN)**:
   - `https://www.peeringdb.com/api/net?asn={originAsn}&depth=2` (`2.5s`, checked against `24h` in-memory ASN cache first).

#### Five Plane-3 Sub-Signals & Exact Deduplication Rules

| Sub-Signal | Extraction Logic & Safeguards | Points (`<= 3.5` total) | Can Signal Anycast? |
| :--- | :--- | :--- | :--- |
| **3.1 Operator Geofeed / `geoloc:`** | Parse `whois.records[]` on the most-specific matching inetnum for inline RIPE `geoloc: <lat> <lon>` or `geofeed:` URL. Inline `geoloc:` works identically on Web & Android; remote geofeed CSV fetch runs on Android and best-effort on Web (CORS failures ignored silently). Match `<= 150 km` (`+3.0`) or same country (`+1.0`). | **`+3.0`** | No |
| **3.2 RIPE RIS Direct 1-Hop Peering Locality** | For each peer in `looking-glass.rrcs[]`, deduplicate consecutive ASNs in `as_path` (strips prepending, e.g. `36459 36459` -> `36459`). Collect all RRCs having `dedupPath.length == 1`. **Single-Metro Gate**: Only if `>= 1` direct-peering RRC exists AND **100%** of those 1-hop RRCs fall within a `500 km` radius -> score `+2.0` to matching cluster(s). | **`+2.0`** | **Yes**: `1-hop RRCs > 2,000 km apart` across `>= 2` continents (or `>= 3` continents with distinct non-Tier-1 local upstreams on a `/24` or `/48`) -> `bgpAnycastLikely = true`. |
| **3.3 Geographic BGP Communities** | Scan RIPEstat's NLNOG-enriched `community_info[]` descriptions on `looking-glass` peers for recognized city/airport/country origin/ingress tags. Require `>= 2` peers and `>= 80%` convergence within `500 km` of one cluster. Disperse multi-continent ingress tags feed `bgpAnycastLikely` instead. | **`+1.5`** | Feeds `bgpAnycastLikely` when spans `>= 2` continents. |
| **3.4 Scope-Gated PeeringDB ASN Footprint** | Inspect cached `net` record. **Strict 3-Part Gate**: (1) `info_scope` NOT in `{"Global", "Not Disclosed", ""}`; (2) `netfac_set` + `netixlan_set` combined is non-empty; (3) **100%** of listed facilities/IXPs cluster within `500 km` of a single candidate anchor. (Safely skips `AS13335`, `AS396982`, `AS36459`, `AS3333` etc. when global or sparse.) | **`+1.0`** | No |
| **3.5 Conservative PTR / Border-Hop Geohint** | Parse delimited DNS labels (e.g., `-fra.`, `.ams1.`, `.lhr.`, `.sin.`, `.phx.`, `.iad.`, `.nrt.`, `.syd.`, `.dfw.`, `.ord.`, `.lax.`, `.sjc.`) from `reverse-dns-ip` and Wave-2 MTR/traceroute border `PTR` hostnames against a strict IATA/city table + routing-token stoplist (`core`, `edge`, `gw`, `ip`, `net`, `com`, `org`, `srv`, `vps`, `mail`, `vpn`, etc.). **Dedup Rule**: `P3_ptr(c) = max(ipMapRdnsContribution, rawPtrScore)` — never double-counted with IPmap's `reverse-dns` engine! | **`+0.75`** | No |

- **Capped Total**: `P3_bgp(c) = min(3.5, S_geofeed + S_ris1hop + S_comm + S_pdb + S_ptr)` (where if IPmap already credited `+2.0` for `reverse-dns`, `S_ptr` adds `0.0` for target PTR and may still add up to `+0.75` only if a *different* Wave-2 MTR border hop independently confirms the same metro).

---

### Plane 4: Stage-1 Commercial DB Consensus Prior (`P4_prior`)

- Acts strictly as a **bounded tie-breaker** (`0.0 .. 1.0`) derived from `LocationConsensus` trust weights:
  $$P_4(c) = \frac{\text{totalWeight}(c)}{\sum_{k \notin \text{ruledOut}} \text{totalWeight}(k)}$$
- Cannot trigger `verified` or `likely` on its own (`totalWeight` reflects commercial consensus strength only when independent Planes 1–3 leave two candidates close).

---

## 5. Unified Adjudication & Evidence Fusion Algorithm

Let candidates $C = \{c_1, \dots, c_m\}$ ($m \le 3$) be the top-ranked mutually separated clusters (`> 500 km` apart), plus non-candidate clusters evaluated via `<= 500 km` inheritance or direct anchor checks.

### Exact Decision Algorithm (4 Deterministic Steps)

```text
function ADJUDICATE(ip, groups, plane1Probes, ipMap, bgp):
  direct = [p for p in plane1Probes if p.reachedTarget and not p.isSatellite]
  traceOnly = [p for p in plane1Probes if not p.reachedTarget and not p.isSatellite]

  // ── STEP 1: ANYCAST CONSENSUS GATE ──────────────────────────────────────────
  if exists pair (p1, p2) in direct with distance(p1, p2) > 2000 km
     and p1.minRttMs <= 30.0 and p2.minRttMs <= 30.0:
    return AdjudicationReport(outcome: anycast, confidence: high)

  if direct.isEmpty and (ipMap.simpleAnycast == true
     or (ipMap.numClusters >= 3 and bgp.anycastLikely == true)):
    return AdjudicationReport(outcome: anycast, confidence: medium)

  // ── STEP 2: TIER 1 HARD PHYSICS PROOF (DIRECT PROBES PRESENT) ──────────────
  if direct.isNotEmpty:
    sanitizedDirect = filterSingleProbeOutliers(direct)
    for c in candidates:
      evaluateSpeedOfLight(c, sanitizedDirect)
        // ruledOut if any p has rtt*100 + slack(p) < dist(p, c) - 100 km
        // verified if not ruledOut and exists p <= 30 ms within <= 1000 km
    applyInheritanceWithin500Km(groups)

    if allGroupsRuledOut(groups):
      locus = findCorroboratedFastProbeLocus(sanitizedDirect, ipMap, bgp)
      if locus != null:
        return AdjudicationReport(outcome: verified, discoveredLocation: locus,
                                  confidence: high)

    if anyGroupVerifiedOrRuledOut(groups):
      // Attach corroborating Plane 2 & Plane 3 AdjudicationSignals to winners
      return AdjudicationReport(outcome: verified, confidence: high)

  // ── STEP 3: TIER 2 MULTI-PLANE EVIDENCE FUSION ─────────────────────────────
  for each cluster c in groups (evaluating candidates + <= 500 km inheritance):
    p1Score = scorePlane1Relative(c, candidates, direct, traceOnly)
      // +4.0: directProbes >= 2 candidates, best < 100ms, 2nd >= 2*best & +20ms
      // +3.0: traceOnly (MTR / traceroute) same clearance + (shared /24|/48 border or hop>=4)
      // +1.5: moderate gradient (>= 3 global nodes, best < 120ms, 2nd >= 1.5*best & +30ms)
    p2Score = scorePlane2IpMap(c, ipMap)            // 0.0 .. 3.0
    p3Score = scorePlane3Bgp(c, bgp, ipMap)         // 0.0 .. 3.5 (capped)
    p4Prior = computeDbPrior(c, groups)             // 0.0 .. 1.0

    independentEvidence(c) = p1Score + p2Score + p3Score
    totalScore(c)          = independentEvidence(c) + p4Prior
    // Safeguard: reject Tier 2 winner if a direct probe has hard physics contradiction

  sort groups by independentEvidence desc, totalScore desc
  top = groups[0], runnerUp = groups[1]

  if independentEvidence(top) >= 3.0
     and (independentEvidence(top) - independentEvidence(runnerUp)) >= 2.0
     and not contradictedByDirectPhysics(top, direct):
    planesSupportingTop = countActivePlanes({P1, P2, P3} supporting top)
    conf = (planesSupportingTop >= 2
            and independentEvidence(top) >= 4.5
            and independentEvidence(runnerUp) == 0.0)
           ? ConsensusConfidence.high
           : ConsensusConfidence.medium
    markTopClusterLikelyAndInherit500Km(groups, top) // NEVER ruleOut in Tier 2!
    return AdjudicationReport(outcome: likely, confidence: conf)

  // ── STEP 4: GRACEFUL FALLBACK ──────────────────────────────────────────────
  if allPlanesErroredOrRateLimited():
    return AdjudicationReport(
      outcome: anyRateLimited ? rateLimited : failed,
      confidence: low)

  return AdjudicationReport(
    outcome: inconclusive,
    pingBlocked: (direct.isEmpty and hadPingLossAcrossActiveEngines),
    confidence: low) // Still preserves Plane 2/3 metadata (routedPrefix, originAsn, signals)
```

### Outcome & Verdict Rules Summary

| Outcome | Qualification Condition | Cluster Verdict Assignment | Consensus Confidence | UI Copy Pattern (`LatencyStatusRow`) |
| :--- | :--- | :--- | :--- | :--- |
| **`anycast`** | `>= 2` direct probes `> 2,000 km` apart both `<= 30 ms`, OR (`direct.isEmpty` + `ipMap.simpleAnycast` / IPmap+BGP consensus) | All clusters -> `ClusterVerdict.anycast` | `high` (active) / `medium` (passive) | `Anycast · location varies by viewer` |
| **`verified`** | Tier-1 speed-of-light rule-out OR `<= 30 ms` within `1,000 km` from direct ICMP/TCP/MTR/Traceroute probe | Matching -> `verified`, impossible -> `ruledOut`, other -> `plausible` | Always **`high`** | `Verified · <City> <RTT> ms · <N> ruled out` (plus plane badge tooltip/chips) |
| **`likely`** | Tier-2 independent evidence `E(top) >= 3.0` AND margin `>= 2.0` (e.g., Check-Host MTR + IPmap + BGP, or Check-Host relative gradient + PTR) | Top cluster (+ `<= 500 km` siblings) -> `likely`, others -> `plausible` *(never `ruledOut`)* | **`high`** if `>= 2` independent planes agree (`E >= 4.5`, runner-up `0`); else **`medium`** | `Likely · <City> (<PlaneSummary>, e.g. MTR + IPmap + BGP)` |
| **`inconclusive`** | Insufficient physics & multi-plane separation (`E(top) < 3.0` or margin `< 2.0`) | All `plausible` | Unchanged / `low` | `Latency check inconclusive (ping blocked)` or `Latency check inconclusive` (with BGP/IPmap metadata retained in Evidence Drawer) |
| **`rateLimited` / `failed`** | Only when **ALL** adjudication planes failed or rate-limited simultaneously | All `unknown` | Unchanged | `Latency check unavailable` + `Retry` |

---

## 6. Worked End-to-End Walkthroughs (5 Live-Verified IPs)

Every example below uses the real payloads observed live against the production APIs on `2026-12-06`.

| IP & Scenario | Commercial DB State | Plane 1 (Globalping + Check-Host) | Plane 2 (RIPE IPmap) | Plane 3 (RIPEstat + PeeringDB) | Final Adjudication |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`140.82.121.4`** *(GitHub EU Load Balancer)* | Split between **Frankfurt, DE** and **San Francisco / US** (ARIN corporate org) | Check-Host `/ping`: Frankfurt `0–2 ms`, Amsterdam `6 ms`, Tokyo `238 ms` (53/55 nodes OK, 1.5s) -> **Rules out US (`> 9,000 km`), Verifies Frankfurt (`<= 30 ms`)** | `Frankfurt am Main, DE` (`score 43.47`), `reverse-dns` + `worlds` (`+2.0`); `numClusters: 2` **not** treated as anycast | Prefix `140.82.121.0/24`, `AS36459`; PTR `lb-140-82-121-4-fra.github.com` (`fra` deduped with IPmap); ARIN US WHOIS **ignored** | **`verified` (Frankfurt, DE)** · Confidence: **`high`** · San Francisco cluster **ruled out** |
| **`1.1.1.1`** *(Cloudflare DNS Anycast)* | Split across **Sydney (AU WHOIS)**, US, Europe, Asia | Check-Host 1-call `/ping`: Sydney `1 ms`, São Paulo `2 ms`, Frankfurt `0–1 ms`, Tokyo `1 ms`, Singapore `0 ms`, Dallas `1 ms` -> **Step 1 triggered immediately (`> 2,000 km` pairs all `<= 30 ms`)** | `simple-anycast: true`, `latency.numClusters: 40`, `Taipei` (`39` alts) | `1.1.1.0/24`, `AS13335`; PeeringDB skipped (`scope: Global`) | **`anycast`** · Location varies by viewer · **0 clusters falsely ruled out** |
| **`193.0.6.139`** *(RIPE NCC — ICMP & TCP 443 Blocked)* | Mixed European cities or split NL / other EU clusters | Wave 1 ICMP: 0/52 OK; Wave 2 TCP 443: 0/55 OK; Wave 2 Check-Host `/mtr`: Amsterdam `NL-AMS-Aluy` reaches hop 5 `gw.amsix.eqix3rtr.ripe.net` at **`2.89 ms`** (`Best: 2.893`, `Loss%: 80%`) -> **`+3.0`** | `Amsterdam, NL` (`score 14`), `crowdsourced` (**`+2.0`**) | `193.0.0.0/21`, `AS3333`; RIS `looking-glass` has 1-hop **DIRECT** peering **ONLY** at `RRC00 Amsterdam` & `RRC03 Amsterdam` (**`+2.0`**); PeeringDB `Global` skipped | **`likely` -> `Amsterdam, NL`** (`E = 7.75` across all 3 planes, runner-up `0.0` -> **`high`** confidence), solving an IP where `v1.0.13` returned `ping blocked`! |
| **`34.44.133.145`** *(Google Cloud Iowa — Sparse IPmap & Global Backbone)* | **Council Bluffs, Iowa, US** vs **Mountain View, CA** / **Kansas City, US** | Active RTT probes (Globalping + Check-Host `US-DAL` / `US-HOU` / `US-LOS` / `EU`) isolate Midwest US vs CA/EU by latency | `location: null` (`single-radius` queued) -> **`0.0`** (neutral, no error) | `34.44.0.0/16`, `AS396982` (`145.133.44.34.bc.googleusercontent.com` generic rDNS -> `0`); PeeringDB lists 4 Doha/Dammam facs (`info_scope: "Not Disclosed"` -> **scope guard skips**, **`0.0`**, zero false rule-out!) | Clean **`Plane 1` RTT adjudication** without noisy PeeringDB or Mountain View WHOIS distortion |
| **Globalping `HTTP 429` Quota Exhausted** | Any conflicting public IP | Globalping fails fast (`429`); **Check-Host.cc runs uninterrupted** (both Wave 1 `/ping` and Wave 2 `/tcp` + `/mtr`) | Runs in parallel (`+1.0..+3.0`) | Runs in parallel (`+0.0..+3.5`) | Full adjudication succeeds with **`verified` or `likely`** — zero `Latency check unavailable` outage! |

---

## 7. Budget, Concurrency, Caching & Cancellation Hygiene

1. **Time Budgets**:
   - **Global Hard Ceiling**: `15s` from `adjudicate()` entry.
   - **Wave 1**: All 4 planes launch concurrently via `Future.wait`. Individual plane caps (`4s` Globalping ICMP, `4.5s` Check-Host worldwide ping, `3s` RIPE IPmap, `3s` fast RIPEstat + `5s` soft-capped `looking-glass`, `2.5s` PeeringDB) ensure Wave 1 completes in `<= 5.0s` even if `looking-glass` or `IPmap` stalls.
   - **Wave 2**: Consumes only `min(stageBudget, overallDeadline - now())`. Never launches if Wave 1 already achieved Tier-1 proof or Anycast consensus.
2. **In-Memory Caches (Session Scoped)**:
   - **Per-IP Adjudication Cache**: `30 minutes` TTL (matches existing `_verifyCacheTtl`), excluding `failed` and `rateLimited` outcomes.
   - **Check-Host Node Catalog (`/locations`)**: `24 hours` TTL; avoids redundant metadata GETs while keeping an embedded `CheckHostCityCoords` static fallback for instant cold starts.
   - **PeeringDB ASN Cache (`/api/net?asn=X&depth=2`)**: `24 hours` TTL keyed by canonical ASN; prevents tripping PeeringDB's `~1 req/s` anonymous throttle during repeated lookups within the same ISP/cloud AS.
3. **RIPEstat Concurrency Safety**:
   At most **5 concurrent requests** (`network-info`, `prefix-overview`, `whois`, `reverse-dns-ip`, `looking-glass`) are ever fired per adjudication — safely below RIPEstat's `8 concurrent requests per IP` cap.
4. **Cancellation & Race-Condition Safety**:
   All parallel `http.Client` calls share a request-scoped `http.Client` (closed immediately on new IP search, refresh, or widget `dispose()`) and commit UI state only if both `_verifySeq` and `_lookupSeq` match the active request.
5. **Quota Conservation**:
   - Unanimous single-cluster lookups do not fire active probes.
   - Check-Host uses `1` request for worldwide `/ping` (vs up to `6` location queries in Globalping) and reserves `/mtr` only for Wave 2 when ICMP and TCP `443`/`80` all suffer `100%` loss.

---

## 8. Proposed Modular Code Architecture & UI Integration Blueprint

*(Architecture target for future implementation phases — no source files modified in this design step.)*

### Target Service & Model Layout

```text
lib/
├── models/
│   └── geo_models.dart                  # AdjudicationReport, AdjudicationSignal, EvidencePlane,
│                                        # DiscoveredLocation, extended ProbeMethod (+ mtr)
└── services/
    ├── latency_verifier.dart            # Backward-compatible facade delegating to MultiPlaneAdjudicator
    └── adjudication/
        ├── active_probe_models.dart     # Normalized ActiveProbe, Plane1Result, QuantizationSlack rules
        ├── globalping_probe_client.dart # Extracted Globalping Wave 1/2 client (ICMP, TCP, Traceroute)
        ├── check_host_client.dart         # /locations 24h cache, Tor/Starlink filters, CheckHostCityCoords,
        │                                # worldwide /ping, /tcp, polymorphic /mtr parser
        ├── ripe_ipmap_client.dart       # ipmap-api.ripe.net parser, engine tiering & anycast guard
        ├── bgp_routing_client.dart      # RIPEstat parallel bundle (5s LG soft-cap) + PeeringDB 24h cache
        └── multi_plane_adjudicator.dart # Wave 1/2 parallel orchestrator & 4-plane evidence fusion engine
```

### UI Integration Principles (Consistent with [DESIGN.md](DESIGN.md))
- **Primary Status Line (`LatencyStatusRow`)**: Keeps the calm single-line summary inside the **Geo Consensus** card footer:
  - Example (`verified`): `Verified · Frankfurt 1.0 ms (Check-Host + IPmap) · 1 ruled out`
  - Example (`likely`): `Likely · Amsterdam (MTR + IPmap + BGP)`
  - Example (`anycast`): `Anycast · location varies by viewer`
- **Optional Compact Evidence Breakdown Sheet / Expander**: A subtle info chevron / expandable footer chip row (`Active RTT`, `RIPE IPmap`, `BGP / Prefix`) lets technical users inspect the BGP routed prefix (`140.82.121.0/24`), Origin ASN (`AS36459`), RIPE IPmap contributing engines, and fastest Check-Host/Globalping probes without cluttering the default view or altering Compact/Medium/Expanded geometry.
- **Unlisted Location Discovery Banner**: When `discoveredLocation != null` (every DB cluster ruled out by physics while corroborated probes converge elsewhere), show a non-destructive teal notice inside Geo Consensus offering the discovered probe city/coordinates cleanly.

---

## 9. Implementation Rollout & Test Plan (When Coding Begins)

### Phased Delivery
1. **Phase 1 — Models & Independent Plane Clients**:
   - Extend `geo_models.dart` (`ProbeMethod.mtr`, `EvidencePlane`, `AdjudicationSignal`, `DiscoveredLocation`, `AdjudicationReport`).
   - Implement `CheckHostClient`, `RipeIpMapClient`, `BgpRoutingClient`, and extract `GlobalpingProbeClient` cleanly with `MockClient` unit suites for each client.
2. **Phase 2 — Multi-Plane Parallel Orchestrator & Fusion Engine**:
   - Implement `MultiPlaneAdjudicator` (Wave 1/2 parallel scheduling, outlier guard, Tier 1/Tier 2 fusion, `30m` cache) and update `LatencyVerifier` as a clean facade.
   - Add end-to-end `MockClient` scenario tests matching all 5 real-IP walkthroughs (`140.82.121.4`, `1.1.1.1`, `193.0.6.139`, `34.44.133.145`, Globalping `429` failover).
3. **Phase 3 — UI Attribution, Documentation Sync & Live Browser Verification**:
   - Wire `AdjudicationReport` plane attribution and optional compact evidence breakdown into `summary_cards.dart` / `home_page.dart`.
   - Sync `DESIGN.md` & `TECH.md`, run full `flutter analyze`, `flutter test`, Web release build, Playwright multi-viewport verification, and Android APK CI checks.

### Mandatory Test Cases (`MockClient` VM Suite)
1. **Check-Host Filtering & Hygiene**: Excludes `T1-TOR-1/2/3` (`AN`/`T1`/`Onion`); flags `DE-KOB-Starlink` as `isSatellite` and excludes it from tight `<= 30 ms` & `ruledOut`; resolves `null` coordinates (Tokyo, Paris, Frankfurt, Amsterdam) via `CheckHostCityCoords`.
2. **Integer Quantization Slack**: Check-Host `connectiontime: 0` (`150 km` slack) does not falsely rule out a neighbor `120 km` away, whereas `connectiontime: 2` (`350 km`) rules out a cluster `3,000 km` away.
3. **Check-Host Polymorphic Parsing & IPv6**: Parses list `checks` on `/ping`/`/tcp`, map `checks.data.hubs[]` on `/mtr`, and handles partial IPv6 `status: 0` nodes without false `pingBlocked`.
4. **Single-Probe Outlier Guard**: Rejects `ruledOut` from a single anomalously fast probe when `>= 2` neighboring probes (`<= 150 km`) report `> 3 * rtt + 30 ms`.
5. **RIPE IPmap Guards**: Credits `ixp` / single-cluster `latency` (`+3.0`), `reverse-dns` / `crowdsourced` (`+2.0`), ignores `location: null`, and does **not** falsely emit anycast on `latency.numClusters == 2` when `simple-anycast.anycast == false`.
6. **BGP & PeeringDB Anti-Trap Guards**: Ignores ARIN/RIPE WHOIS HQ countries (`San Francisco, US` on `140.82.121.4`); ignores `AS396982` PeeringDB when `info_scope == "Not Disclosed"` or sparse; deduplicates raw `PTR` vs IPmap `reverse-dns` (`max`, never summed); caps Plane 3 at `3.5`.
7. **Wave-1 / Wave-2 Parallel Escalation & Globalping `429` Failover**: Verifies Wave 1 launches all 4 planes concurrently (`looking-glass` timeout does not block fast completion), Wave 2 triggers only on `0` direct replies + `hadPingLoss`, and `429` on Globalping seamlessly falls back to Check-Host + IPmap + BGP.
8. **Unlisted Real-Location Discovery & Blocked-Ping Fusion**: Verifies `193.0.6.139` fixture (MTR hop 5 + IPmap + RIS 1-hop Amsterdam -> `likely` with `high` confidence) and surfaces `DiscoveredLocation` when all DB clusters fail physics.
