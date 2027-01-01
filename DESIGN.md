# IPGeo Design Guide

This document describes the product design, visual language, layout hierarchy, and interaction principles behind **IPGeo** across Web and Android.

---

## 1. Design Philosophy

- **Clarity over density**: Geolocation lookups return noisy, sometimes conflicting data from many sources. IPGeo distills that into a top-to-bottom narrative: **Who am I? → Where do sources agree? → Who owns the network? → Where are the pins on the map? → What did each source say?**
- **Light, airy surface hierarchy**: A bright slate canvas paired with pure white cards and fine hairlines keeps street maps and multi-colored provider pins crisp and legible.
- **Instant perceived responsiveness**: Instead of blocking on full-screen spinners, the app transitions smoothly from a clean branded splash screen into a shimmering skeleton layout that mirrors the final page geometry.

---

## 2. Color System & Visual Language

### Surfaces & Typography

| Role | Hex | Usage |
| :--- | :--- | :--- |
| Outer Viewport Canvas | `#F1F5F9` | Backdrop framing the centered app container on wide windows (`460` / `760` / `1280px` per layout tier, §10) |
| Primary App Canvas | `#F8FAFC` | Main scroll surface, splash background, active IP inset |
| Elevated Card Surface | `#FFFFFF` | Summary cards, search bar, map & provider cards |
| Subtle Hairline Border | `#E2E8F0` | Card outlines, inset dividers, icon container borders |
| Primary Ink | `#0F172A` | App title, IP address, consensus headline, provider names |
| Secondary Ink | `#475569` | Accordion section titles, secondary controls |
| Muted Meta Ink | `#64748B` | Field labels, coordinates/ASN subtitles, latency values |

### Semantic Icon Badges

Each top summary card uses a soft pastel rounded badge rather than harsh saturated fills so the hierarchy feels calm and scannable:

| Card | Icon Accent | Badge Fill | Badge Border |
| :--- | :--- | :--- | :--- |
| **Detected IP / Target IP** | `#0F766E` (Deep Teal) | `#F0FDFA` | `#CCFBF1` |
| **Geo Consensus** | `#059669` (Emerald) | `#ECFDF5` | `#D1FAE5` |
| **ASN & Owner** | `#D97706` (Warm Amber) | `#FFFBEB` | `#FEF3C7` |
| **Unavailable Providers** | `#DC2626` / `#EF4444` (Red) | — | — |

### Primary Action Buttons

Inside the expandable lookup drawer, the two actions share equal 50/50 horizontal width (`Expanded` siblings) for balanced thumb reach:
- **Local** — Deep Forest Green (`#065F46`) with white text/icon, signifying "return to my local network".
- **Lookup** — Deep Slate (`#1E293B`) with white text/icon, signifying "query entered address".

### Provider Pin & Marker Palette

Each active provider (`10` on Web, `11` on Android) is assigned a distinct color used consistently across map pins, cluster header dots, and provider list checkmarks:

| Provider | Color |
| :--- | :--- |
| `ipwho.is` | `#38BDF8` (Sky) |
| `GeoJS` | `#A78BFA` (Violet) |
| `ipapi.co` | `#34D399` (Emerald) |
| `FreeIPAPI` | `#FBBF24` (Amber) |
| `IP.SB` | `#F472B6` (Pink) |
| `IPinfo.io` | `#2DD4BF` (Teal) |
| `IP2Location.io` | `#FB7185` (Rose) |
| `IPLocate.io` | `#818CF8` (Indigo) |
| `IPQuery.io` | `#4ADE80` (Green) |
| `ip.guide` | `#F97316` (Orange) |
| `ip-api.com` *(Android)* | `#BE185D` (Deep Pink) |

---

## 3. App Icon & Launch Experience

- **App Icon**: A centered, subtly textured folded paper map with three oversized location pins (coral red, sky blue, golden yellow) representing multi-source triangulation.
- **Splash Screen**: Centered `112 × 112` rounded icon card with a soft elevation shadow, bold `IPGeo` wordmark, and a slim `2.5px` teal progress bar on `#F8FAFC`. No marketing subtitle clutter.
- **Skeleton Loading Screen**: Immediately after splash dismissal (and during any subsequent IP lookup), shimmering placeholder cards (`#E2E8F0` → `#F1F5F9` diagonal sweep) preserve the exact vertical rhythm of the IP card, summary tiles, map canvas, and provider list.

---

## 4. Layout & Screen Anatomy

- **Responsive Container**: Three layout tiers (§10). **Compact** (phones, `< 720px`) is the original centered column constrained to `460px` max width (full width on phones) with `16px` outer padding; **Medium** widens to a `760px` column; **Expanded** becomes a `1280px` two-pane dashboard. The anatomy below describes the Compact tier; §10 describes how Medium and Expanded rearrange the same components.
- **Header Bar**: Rounded `26 × 26` app icon, `IP Geolocation` title (`18px` bold), an inline live progress pill while providers are still streaming (e.g., `6/10` on Web or `6/11` on Android), and compact `Refresh` + `Search / Close` icon buttons.
- **Summary Stack**:
  1. **Detected IP / Target IP Card**: Displays `IPv4` and `IPv6` rows; highlights the active protocol and allows single-tap switching on dual-stack connections. Shows a quick `Local` reset action during custom IP lookups and one-tap copy.
  2. **Geo Consensus Card**: Shows the leading cluster and agreement ratio (e.g., `Council Bluffs, Iowa, United States (8/8 agree)`), updating smoothly as remaining providers settle. Ranking is trust-weighted, with a confidence dot and a latency-verification status row (see §7).
  3. **ASN & Owner Card**: Displays the consensus `AS<number> · <Owner>` pair when available.
- **Location Cluster Cards**:
  - One card per distinct **place** (city · region · country, see §8 text-first clustering), ordered by total trust weight, then provider count (ruled-out clusters always last; see §7.4). The map pin is the **majority coordinate** of that place; outlier coordinates never split a place into two cards.
  - Map height adapts automatically (`260px` for a single cluster; `200px` when multiple clusters appear).
  - Floating light-frosted fullscreen button in the top-right corner opens a dedicated interactive pan/zoom map with provider legend chips at the bottom.

---

## 5. Accordion & Provider Row Ergonomics

- **Compact Collapsible Headers**: Both `Providers (N)` and `Unavailable (N)` use a slim `36px` header row with a smooth `150ms` chevron rotation and `Curves.easeOutCubic` height transition.
- **Tight Adaptive Rhythm**: Provider rows use `12px` outer horizontal padding and an `8px` icon gap, with latency (`ms`) right-aligned on the provider title row so the `11px` details line (`lat, lng · ASN · Owner`) claims the full card width—fitting cleanly on one line on Web and wrapping smoothly up to two lines without truncation on narrow Android screens.
- **Sanitized Failure States**: Providers that fail, time out, or lack coordinates are grouped under `Unavailable (N)` (collapsed by default unless all providers failed) with concise human-readable reasons (`Failed to fetch`, `Request timed out`, `HTTP 429`)—never exposing raw request URIs or verbose stack prefixes.

---

## 6. Progressive & Streaming Lookup UX

Rather than blocking the entire page until the slowest provider finishes or times out, IPGeo streams results progressively through three stages:

1. **Stage 1 — Shimmer Skeleton (`0 ms` → First Valid Response)**:
   - Shown immediately after splash dismissal or when starting a new lookup.
   - Dismisses as soon as the **first valid provider** returns coordinates (typically `150–400 ms`), rather than waiting for all active providers.
   - If every provider fails, the skeleton transitions directly to the final `Unavailable` view once all settle.

2. **Stage 2 — Live Streaming View (First Response → All Settled, capped at `5s`)**:
   - The real IP card, Geo Consensus, ASN & Owner, map, and provider list appear immediately with the initial responding source(s).
   - A subtle **live progress pill** (`#F0FDFA` fill, `#CCFBF1` border, `#0F766E` text + pulsing indicator dot, e.g., `4/11`) appears in the header bar while remaining providers are still in flight.
   - Incoming arrivals are **coalesced (~`250 ms` window)** so the UI refines calmly in 2–4 smooth steps instead of flickering on every single response.
   - Map tiles remain anchored in place while additional pins drop onto the existing map canvas, and the user's expand/collapse state on accordions is preserved.
   - `Unavailable (N)` stays collapsed during streaming so transient failures don't interrupt reading; it auto-expands only if the lookup finishes with zero valid results.

3. **Stage 3 — Settled State (≤ `5s` Worst-Case)**:
   - Once all active providers finish (or hit the **5-second per-provider timeout**), the live progress pill fades out smoothly.
   - Any straggler that exceeded `5s` is filed cleanly under `Unavailable (N)` as `Request timed out`.

---

## 7. Trust-Weighted Consensus & Latency Verification UX

### Problem
Leased and re-homed IP blocks (e.g., `108.165.201.139`: ARIN-registered US block leased via InterLIR, announced by `AS206264`, physically in **Tokyo**) are reported at the **stale registry location** by most providers. Several providers copying the same stale record form a false majority. IPGeo answers this with two complementary layers:

1. **Trust-weighted consensus** (always on, instant, zero extra requests): providers with a proven track record of resolving re-homed IPs count more.
2. **Latency verification** (physics-based ground truth): RTT measurements from probes in known cities rule out impossible clusters (light in fiber travels ≈ `200 km/ms`, so a `7.7 ms` RTT from Tokyo bounds the target within ≈ `770 km` of Tokyo).

### 7.1 Trust Tiers
| Tier | Weight | Providers | Rationale |
| :--- | :--- | :--- | :--- |
| **High trust** | `3.0` | `ip-api.com`, `IP.SB`, `GeoJS`, `ip.guide` | Empirically resolve leased / re-homed blocks to their physical location. |
| **Standard** | `1.0` | `ipwho.is`, `ipapi.co`, `FreeIPAPI`, `IPinfo.io`, `IP2Location.io`, `IPLocate.io`, `IPQuery.io` | Frequently mirror registry / historical data. |

- **Platform note**: `ip-api.com`'s free tier is **HTTP-only** (HTTPS returns `403`). Browsers block HTTP requests from the HTTPS GitHub Pages origin (mixed content), so `ip-api.com` runs **on Android only** (11 providers) and is omitted entirely on Web (10 providers) — it is not listed under `Unavailable` on Web.
- **Provider row affordance**: High-trust providers show a tiny `Icons.verified_outlined` glyph (`12px`, `#0F766E`) immediately after the provider name, with tooltip/semantics label `High-trust source`. No other visual change, keeping rows compact.

### 7.2 Weighted Consensus Presentation
- **Cluster ordering**: Clusters are ranked by **total trust weight**, then provider count, then alphabetically (deterministic).
- **Geo Consensus headline**: keeps the familiar wording but labels are computed on weighted share:
  - `Tokyo, Tokyo, Japan (4/9 agree)` — single cluster.
  - `Tokyo, Tokyo, Japan (4/9 · weighted majority)` — top cluster holds `> 50%` of total weight.
  - `… (4/9 · weighted plurality)` / `… (4/9 · tie)` otherwise.
  - The `N/M` numbers always stay **raw provider counts** so the user understands how many sources agree; the qualifier explains why a smaller group can lead.
- **Confidence dot** (`8px` circle, left of the headline text):
  | Level | Color | Condition |
  | :--- | :--- | :--- |
  | High | `#16A34A` | Latency-verified (`ClusterVerdict.verified`), **or** single cluster, **or** weighted share `≥ 0.75` with no unresolved conflict |
  | Medium | `#D97706` | Latency-`likely` (Tier-2 relative winner resolves a conflict without hard physics proof), **or** weighted share `≥ 0.5` with no unresolved conflict |
  | Low | `#DC2626` | Unresolved conflict (top clusters `> 500 km` apart, neither `verified` nor `likely`) or weighted share `< 0.5` |
  Semantics label: `Confidence: high|medium|low`.

### 7.3 Latency Verification & Multi-Plane Adjudication States
Verification runs **after Stage 3 (settled)**, so it never delays first paint. Behind the scenes `MultiPlaneAdjudicator` fires four independent planes concurrently (`Wave 1`: Globalping ICMP + Check-Host.cc worldwide ping + RIPE IPmap + RIPEstat/PeeringDB BGP) and escalates in parallel (`Wave 2`: TCP 443 -> TCP 80 -> Traceroute/MTR) only when pings fail. The **Geo Consensus card** footer (`>= 28px`) shows a concise primary status line, subtle source chips (`Globalping`, `Check-Host`, `RIPE IPmap`, `RIS BGP`) when multi-plane evidence contributed, and an optional `Details -> Hide` toggle:

| State | Row content | Visual |
| :--- | :--- | :--- |
| Not needed (single cluster / no conflict) | Footer hidden completely (no divider, no manual button) | — |
| Verifying | `Verifying by latency…` | Shimmer pill (reuse skeleton shimmer gradient), no spinner |
| Verified | `✓ Verified · Tokyo probe 7.7 ms` | `#16A34A` check icon + text `#166534` |
| Conflict resolved | `✓ Verified · Tokyo probe 7.7 ms · 1 cluster ruled out` | same as Verified |
| Unlisted location discovered | `Probes locate near Frankfurt am Main, Germany (2.0 ms) — DBs may be stale` | `#F0FDFA` inset banner when all DB clusters are ruled out by physics |
| Likely (relative or multi-plane winner) | `Likely · Dallas probe 38.0 ms` or `Likely · Check-Host + RIPE IPmap + RIS BGP` | `Icons.speed` (`14px`, `#D97706`) + text `#92400E` (`12px`, `FontWeight.w500`) |
| Anycast | `Anycast · location varies by viewer` | `Icons.hub_outlined`, `#0F766E` |
| Unverifiable | `Latency check inconclusive (ping blocked)` / `Latency check inconclusive` | `Icons.help_outline`, `#64748B` |
| All planes rate limited / offline | `Latency check unavailable` + `Retry` text button | `#64748B` |

- **Auto-trigger** when the settled result has a **geographic conflict** (`> 500 km` apart) or low consensus confidence (`share < 50%` or tie). When clusters agree or lie within `500 km`, no verification is needed or shown.
- **Animation & Details**: state changes cross-fade with `AnimatedSwitcher` (`200 ms`); tapping `Details` reveals the BGP prefix, origin ASN, and per-plane summaries inline inside a `#F8FAFC` inset without affecting Medium `IntrinsicHeight` alignment; cluster cards re-order with no remount (keys unchanged).

### 7.4 Cluster Card Badges
Each `ClusterMapCard` header gains an optional trailing badge (`20px` height, `11px` text, `999px` radius):
- **Verified** — `#DCFCE7` fill, `#166534` text, `Icons.check_circle` `12px`: `Verified · 7.7 ms`.
- **Likely** — `#FEF3C7` fill, `#92400E` text, `Icons.speed` `12px`: `Likely · 38.0 ms` (or `Likely` if no evidence). Sorts after `Verified` and before `Plausible`/`Unknown`, with full opacity and expanded map (never collapsed/dimmed like `Ruled out`).
- **Ruled out** — `#F1F5F9` fill, `#64748B` text, `Icons.block` `12px`: `Ruled out`. The whole card renders at `0.55` opacity, its map stays collapsed by default (tap to expand), and it sorts below all non-ruled-out clusters regardless of weight. Tooltip explains: `Tokyo probe answered in 7.7 ms — this location is > 8,000 km away, physically impossible.`
- **Plausible** (consistent but not confirmed) — no badge (avoid noise).

### 7.5 Example Walkthrough (`108.165.201.139`, Android)
1. Stage 2/3: `IP.SB`, `GeoJS`, `ip.guide`, `ip-api.com` report Tokyo (weight `12`); five standard providers report Orem/Utah (weight `5`). Headline: `Tokyo, Tokyo, Japan (4/9 · weighted majority)`, confidence **Low** (unresolved `> 8,000 km` conflict).
2. Conflict auto-triggers verification → `Verifying by latency…`.
3. Probes: Tokyo `7.7 ms`, Utah `158 ms`. Utah cluster is outside the Tokyo probe's `≈ 770 km` radius → **Ruled out**. Tokyo cluster → **Verified · 7.7 ms**.
4. Final headline keeps `Tokyo, Tokyo, Japan (4/9 · weighted majority)`, confidence **High**, status row `✓ Verified · Tokyo probe 7.7 ms · 1 cluster ruled out`.

---

## 8. Text-First Clustering & Majority Pin (v1.0.9)

> Supersedes the coordinate-gated clustering used up to v1.0.8. Algorithm contract: TECH §4 "Location Clustering v2".

### Problem
Before v1.0.9, a provider only joined a cluster if its city, region, and country matched **and** its coordinates were within `100 km` of the cluster centre. Providers often return the **right place name** with **fallback coordinates** (for example, MaxMind's US country fallback `37.7510, -97.8220` in Kansas, ≈ `1,373 km` from Phoenix). In real lookups (`AS14315`), seven providers all named `Phoenix, Arizona, United States`, yet split into two cards with the exact same title—one `Verified` and one `Ruled out` because latency verification probed the Kansas fallback point.

Hard-coding a list of placeholder coordinates does not scale across countries and databases.

### Principle
**Names decide *what* the place is; coordinates only decide *where to draw the pin*.**

1. **Group by place name (`city`, `region`, `country`).** Normalized text is the primary identity of a cluster. Coordinates never split a full name match.
2. **Pin by unweighted majority.** Inside each cluster, the coordinate agreed on by the **most providers** (within `25 km`) sets the map pin—pure provider count, never trust weights. Fallback points are outvoted automatically with zero hard-coded lists.
3. **Keep the UI invisible and clean.** Outlier providers stay in the cluster, keep their vote and trust weight, and display their normal row with **no algorithmic hint text**. The map quietly fits and plots only the majority-pin members so an outlier coordinate never zooms the map out to a continent.

### 8.1 Matching & Merge Rules
Every provider answer is compared along the 3-level hierarchy `Country → Region → City`:

| Situation | Example | Behaviour |
| :--- | :--- | :--- |
| **Different country** | `Detroit, US` vs `Windsor, CA` | **Never merge.** Country is a hard boundary. |
| **Full name match** (`city` + `region` + `country`) | `Phoenix, AZ, US` vs `Phoenix, Arizona, United States` | **Always same card**, regardless of coordinate distance. |
| **Same city, one/both regions missing** | `Mountain View, CA, US` vs `Mountain View, US` | Same card if pins are `≤ 100 km` apart (or coords missing). Distant homonyms (`Springfield, IL` vs region-less `Springfield` at MO coords) stay separate. |
| **Same city, different region naming** | `London, England, UK` vs `London, Greater London, UK`; `Frankfurt, Hesse, DE` vs `Frankfurt, Hessen, DE`; `Paris, Ile-de-France, FR` vs `Paris, Paris, FR` | **Merged** when same country and the two majority pins are `≤ 25 km` apart. True homonyms (`Portland, Oregon` vs `Portland, Maine`, `4,000 km` apart) stay separate. |
| **District vs city** (same region, different city) | `Shinjuku, Tokyo, JP` vs `Tokyo, Tokyo, JP` | **Merged** when same country, same non-empty region, and majority pins are `≤ 25 km` apart. |
| **Coarse answer** (country or region only, no city) | `United States` alongside `Phoenix, AZ, US` | Absorbed into the matching city card **only when unambiguous** (unique matching city card in that country/region, or within `100 km` of a city card's pin). Its coordinates do not vote in the pin. If multiple competing cities exist in that country without a region or proximity match, it stays in its own coarse card so it never biases a within-country conflict. |

### 8.2 Unweighted Majority Pin Vote
- **Count only — never trust weights.** Trust weights measure who names the *right place*, not who has *precise coordinates*. High-trust providers frequently carry fallback coordinates (`IP.SB`, `GeoJS`, `ip.guide` all returned the Kansas point in the Phoenix case), so trust weight is excluded completely from pin selection—even on ties.
- **Tie-breaker (equal voter count)**: higher coordinate precision (more significant decimal places in `lat` + `lng`), then deterministic alphabetical `providerName`.
- **Final pin**: antimeridian-safe centre of the winning `25 km` neighborhood.

### 8.3 Visual Behaviour
- **Cluster map & camera**: both the inline map and fullscreen map fit bounds and plot markers using only the cluster's **majority-pin members**. Outlier coordinates are excluded from map bounds and markers so the map stays framed on the city. The fullscreen legend still lists all providers in the cluster.
- **Provider rows**: unchanged—no extra hint or badge explaining coordinate outliers or coarse absorption. The algorithm works quietly behind the scenes.
- **Headers, badges, confidence dot, and latency verification**: unchanged (§7). Because `LatencyVerifier` probes each cluster's majority pin, it automatically tests Phoenix instead of Kansas.

### 8.4 Example Walkthrough (Phoenix, `AS14315`)
1. Seven providers answer `Phoenix, Arizona, United States` (mixing `AZ`/`Arizona`, `US`/`United States`). Phase 1 merges all seven into **one card**, `Providers (7)`.
2. Unweighted pin vote: `33.4484, -112.0740` (4 providers) beats `37.7510, -97.8220` (3 providers). The pin lands in downtown Phoenix.
3. The map frames and plots the 4 Phoenix pins cleanly; all 7 providers remain listed in the card with their normal rows and trust glyphs.
4. Headline: `Phoenix, Arizona, United States (7/7 agree)`, confidence **High**. No false conflict card, no spurious `Ruled out` badge, and no unnecessary latency footer.

---

## 9. Latency Verification v2: 4-Stage Probe Cascade & Two-Tier Thresholds (v1.0.11)

> Evolves §7.3–§7.4 (`LatencyVerifier`). Algorithm contract: TECH §4 "Latency Verification v2".

### Problem
1. **Stealth firewalls block ICMP and TCP 443.** When a target host drops ICMP echoes and refuses or filters port `443`, probes report 100% loss and display `Latency check inconclusive (ping blocked)`, even when upstream datacenter routers and HTTP port `80` respond normally.
2. **Rigid `≤ 10 ms` threshold misses real-world hits.** Residential probes, regional probing (e.g., probing Phoenix from Los Angeles), and slight peering detours routinely measure `15–35 ms`. Meanwhile, intermediate conflicts (such as Dallas vs New York returning `38 ms` vs `88 ms`) fail hard physics exclusion yet show an unmistakable `2×` regional RTT winner.

### 9.1 Quiet 4-Stage Probe Cascade
All probing executes remotely through Globalping's HTTPS API, so it works identically on Web and Android without native sockets or `nc` binaries. Verification runs quietly behind the scenes, stopping at the **first stage** that returns usable RTT measurements:

1. **Stage 1 (`ICMP ping`, 3 packets)** — fastest and most accurate baseline.
2. **Stage 2 (`TCP ping` on port `443`, 2 packets)** — bypasses ICMP blocks when HTTPS is reachable.
3. **Stage 3 (`TCP ping` on port `80`, 2 packets)** — bypasses strict port-443/ICMP filtering on web servers.
4. **Stage 4 (`traceroute` via ICMP, last resort)** — measures hop-by-hop RTT even when the final host drops every inbound probe.

Fallback stages use **1 probe per conflicting cluster** (max 3 probes) to stay fast within a `15 s` total budget and conserve Globalping's anonymous `250 probes/hr` allowance. Protocol names (`TCP 443`, `TCP 80`, `traceroute`) are never exposed in user-facing UI strings.

### 9.2 Two-Tier Verdict Model
- **Tier 1 — Hard Physics Proof (`Verified` / `Ruled out` / `Anycast`)**
  - `Verified` and `Anycast` threshold is relaxed from `10 ms` to **`≤ 30 ms`** within `1,000 km`, accurately confirming regional and residential probes.
  - Physical speed-of-light exclusion (`minRtt × 100 + 50 km < distance − 100 km`) continues to mark impossible clusters **`Ruled out`**.
  - Runs only on direct measurements (ICMP, TCP 443, TCP 80, or a `traceroute` that reached the target IP).
- **Tier 2 — Relative Regional Winner (`Likely`)**
  - Fires when Tier 1 neither verified nor ruled out any cluster and `≥ 2` conflicting candidates were probed locally (`≤ 1,000 km`).
  - Promotes the lowest-RTT candidate as **`Likely`** (soft amber badge & Medium confidence dot) only when **all three** guards hold:
    1. Best RTT is **`< 100 ms`** (keeps the check strictly regional — never declares a trans-oceanic `200 ms` probe "likely");
    2. Runner-up is at least **`2×` slower** (`runnerUp ≥ 2 × best`);
    3. Absolute gap is at least **`20 ms`** (`runnerUp − best ≥ 20 ms`, preventing ISP jitter from picking false winners).
  - If these gates fail, the verdict stays `Latency check inconclusive` rather than guessing.
- **Incomplete `traceroute` Safeguard**
  - When a `traceroute` never reaches the target IP and only intermediate routers reply, private/local hops are ignored (`hop ≥ 3`, public IP required) and probes must either reach **`hop ≥ 4`** or converge on the **same `/24` (IPv4) or `/48` (IPv6) border router subnet** across candidates.
  - Incomplete traceroutes are restricted strictly to **Tier 2 (`Likely`)** and can **never** hard-verify or rule out a cluster.

---

## 10. Responsive Layout: Compact · Medium · Expanded (v1.0.12)

> Evolves §4 (Responsive Container). Implementation contract: TECH §5 "Responsive Layout Tiers".

### Problem
On desktop browsers and Android tablets the whole app was a `460px` phone column floating in empty `#F1F5F9` space (≈ `730px` of blank on each side of a `1920px` monitor). Maps were small, and the user had to scroll a long single column while most of the screen was unused.

### Principles
1. **Phone mode is sacred.** The Compact tier stays the **current layout, pixel-for-pixel**: same `460px` column, same `16px` padding, same order, same map heights (`260` / `200px`), same pull-to-refresh. Nothing in this section changes phones.
2. **Same components, rearranged — never redesigned.** Medium and Expanded reuse the exact same cards (`DetectedIpCard`, `StatTile`, `LatencyStatusRow`, `ClusterMapCard`, `CollapsibleSection`, `ProviderRow`), colors, radii, typography, badges, and animations. Only the positions and map heights change, so the app feels like the same product at every size.
3. **Readable widths, not stretched widths.** Text cards never grow past phone-like reading widths (≈ `400px` side pane, `760px` max single column). Only the **map** benefits from extra space.
4. **Stable during streaming.** Ranked cluster cards stay in **one vertical list** at every tier (no grid), so streaming arrivals and verdict re-ordering never cause cards to jump across columns.

### 10.1 Tiers & Breakpoints
Tier is picked from the **available width and height of the app body** (inside horizontal `SafeArea`, with vertical edge-to-edge system-bar insets applied inside scrollables and header), not the device type:

| Tier | Condition | Container | Outer padding | Typical devices |
| :--- | :--- | :--- | :--- | :--- |
| **Compact** | width `< 720px` | Centered column, max `460px` | `16px` | Phones (portrait & most landscape), narrow browser windows |
| **Medium** | `720px ≤ width < 1100px`, **or** width `≥ 1100px` with height `< 600px` | Centered column, max `760px` | `20px` | Tablets portrait, large phones landscape, half-screen desktop windows |
| **Expanded** | width `≥ 1100px` **and** height `≥ 600px` | Centered two-pane dashboard, max `1280px` | `24px` | Desktop browsers, tablets landscape, Chromebooks |

- The height guard keeps short, wide windows (e.g., a browser docked low, or a phone in landscape) out of the two-pane layout, where two independently scrolling panes would feel cramped.
- Beyond each container's max width, the `#F1F5F9` Outer Viewport Canvas frames the app exactly as today.
- Resizing a browser window reflows instantly. Lookup state (current IP, results, verification verdicts, search text) is preserved across tier changes. Per-card UI state (e.g., collapsed accordions) may reset on a tier switch, which is acceptable.

### 10.2 Compact (unchanged)
Exactly §4: header → (search drawer) → Detected IP → Geo Consensus (+ latency row) → ASN & Owner → cluster cards → `Unavailable (N)`, in one scroll view with pull-to-refresh.

### 10.3 Medium — Wider Single Column
```text
┌──────────────────────── 760px ────────────────────────┐
│ [icon] IP Geolocation            (6/10)   ⟳   🔍       │
│ [ search drawer (when open) ...................... ]   │
│ ┌ Detected IP ─────────────────────────────────────┐   │
│ └──────────────────────────────────────────────────┘   │
│ ┌ Geo Consensus (3) ──────────┐ ┌ ASN & Owner (2) ──┐   │
│ │ … + latency row              │ │ …                 │   │
│ └──────────────────────────────┘ └───────────────────┘   │
│ ┌ Cluster card (map 300px / 220px) ─────────────────┐   │
│ │ Providers (N) …                                    │   │
│ └────────────────────────────────────────────────────┘   │
│ ┌ Unavailable (N) ─────────────────────────────────┐   │
└────────────────────────────────────────────────────────┘
```
- Same order and single scroll view (with pull-to-refresh) as Compact.
- **Geo Consensus and ASN & Owner sit side by side** at a `3 : 2` width ratio with a `10px` gap, both cards stretched to the **same height** so the row reads as one clean band. Geo Consensus stays on the left (primary reading position). If ASN is unavailable, Geo Consensus spans the full width.
- Detected IP card stays full width (its dual-stack rows and copy actions need horizontal room).
- Cluster map height: **`300px`** for a single cluster, **`220px`** when multiple clusters appear.

### 10.4 Expanded — Two-Pane Dashboard
```text
┌──────────────────────────────────── 1280px ────────────────────────────────────┐
│ [icon] IP Geolocation                                    (6/10)   ⟳   🔍        │  ← header spans both panes, fixed
├───────────── 400px ─────────────┬──────────────── flexible ───────────────────┤
│ [ search drawer (when open) ]   │ ┌ Cluster card #1 (map 380px / 280px) ─────┐ │
│ ┌ Detected IP ────────────────┐ │ │                                           │ │
│ └─────────────────────────────┘ │ │                                           │ │
│ ┌ Geo Consensus + latency row ┐ │ ├ Providers (N) ────────────────────────────┤ │
│ └─────────────────────────────┘ │ └───────────────────────────────────────────┘ │
│ ┌ ASN & Owner ────────────────┐ │ ┌ Cluster card #2 …                         ┐ │
│ └─────────────────────────────┘ │                                               │
│ ┌ Unavailable (N) ────────────┐ │                                               │
│      (scrolls independently)    │            (scrolls independently)            │
└─────────────────────────────────┴───────────────────────────────────────────────┘
```
- **Header bar spans the full dashboard width** and stays fixed at the top, so both panes start at the same baseline (no ragged top edge). Title, streaming pill, `Refresh`, and `Search / Close` are unchanged.
- **Left "Insight" pane (`400px` fixed)** — the phone narrative, at phone width: search drawer (opens here, under the header), Detected IP, Geo Consensus with confidence dot and latency row, ASN & Owner, then `Unavailable (N)`. It answers *who / where / whose network* at a glance.
- **Right "Map" pane (flexible, `≈ 628–808px`)** — the ranked cluster cards in one vertical list (or the `No geolocation coordinates available.` empty card). Cards keep their exact internal anatomy: header with color dot, place label, verdict badge, then map, then `Providers (N)` accordion.
- Map height: **`380px`** for a single cluster, **`280px`** when multiple clusters appear. Ruled-out cards still collapse their map and fade to `55%` opacity, and still sort last.
- `24px` gap between panes, `24px` outer padding. Each pane scrolls independently with the platform's default desktop scrollbar; pull-to-refresh stays available on the Map pane for touch tablets.
- Fullscreen map, copy actions, tooltips, and all latency-verification states (§7, §9) behave exactly as in Compact.

### 10.5 Loading States per Tier
- **Splash** (§3) is centered and unchanged at every tier.
- **Shimmer skeleton** mirrors the final geometry of the active tier, so content never jumps when it arrives:
  - Compact: unchanged single-column skeleton.
  - Medium: IP placeholder full width, the two stat-tile placeholders side by side (`3 : 2`), location-card placeholder below.
  - Expanded: header shown normally; IP + two stat-tile placeholders in the left pane, location-card placeholder in the right pane.
- The streaming progress pill stays in the header at every tier.

### 10.6 Non-Goals
- No new controls, hints, or tier-specific features (e.g., no combined "all clusters" map, no grid of cluster cards) — this release only re-flows the existing UI.
- No change to colors, typography, card styling, or provider palette.
- No change to the Android phone experience or the Web experience below `720px`.
