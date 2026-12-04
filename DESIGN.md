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
| Outer Viewport Canvas | `#F1F5F9` | Desktop/tablet backdrop framing the centered app column |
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

Each of the 10 providers is assigned a distinct color used consistently across map pins, cluster header dots, and provider list checkmarks:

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

---

## 3. App Icon & Launch Experience

- **App Icon**: A centered, subtly textured folded paper map with three oversized location pins (coral red, sky blue, golden yellow) representing multi-source triangulation.
- **Splash Screen**: Centered `112 × 112` rounded icon card with a soft elevation shadow, bold `IPGeo` wordmark, and a slim `2.5px` teal progress bar on `#F8FAFC`. No marketing subtitle clutter.
- **Skeleton Loading Screen**: Immediately after splash dismissal (and during any subsequent IP lookup), shimmering placeholder cards (`#E2E8F0` → `#F1F5F9` diagonal sweep) preserve the exact vertical rhythm of the IP card, summary tiles, map canvas, and provider list.

---

## 4. Layout & Screen Anatomy

- **Responsive Container**: Centered column constrained to `460px` max width on desktop/tablet screens and full width on phones, with `16px` outer padding.
- **Header Bar**: Rounded `26 × 26` app icon, `IP Geolocation` title (`18px` bold), an inline live progress pill while providers are still streaming (e.g., `6/10`), and compact `Refresh` + `Search / Close` icon buttons.
- **Summary Stack**:
  1. **Detected IP / Target IP Card**: Displays `IPv4` and `IPv6` rows; highlights the active protocol and allows single-tap switching on dual-stack connections. Shows a quick `Local` reset action during custom IP lookups and one-tap copy.
  2. **Geo Consensus Card**: Shows the leading cluster and agreement ratio (e.g., `Council Bluffs, Iowa, United States (8/8 agree)`), updating smoothly as remaining providers settle.
  3. **ASN & Owner Card**: Displays the consensus `AS<number> · <Owner>` pair when available.
- **Location Cluster Cards**:
  - One card per distinct geographic cluster, ordered by provider count (largest cluster first).
  - Map height adapts automatically (`260px` for a single cluster; `200px` when multiple clusters appear).
  - Floating light-frosted fullscreen button in the top-right corner opens a dedicated interactive pan/zoom map with provider legend chips at the bottom.

---

## 5. Accordion & Provider Row Ergonomics

- **Compact Collapsible Headers**: Both `Providers (N)` and `Unavailable (N)` use a slim `36px` header row with a smooth `150ms` chevron rotation and `Curves.easeOutCubic` height transition.
- **Tight Adaptive Rhythm**: Provider rows use `12px` outer horizontal padding and an `8px` icon gap, with latency (`ms`) right-aligned on the provider title row so the `11px` details line (`lat, lng · ASN · Owner`) claims the full card width—fitting cleanly on one line on Web and wrapping smoothly up to two lines without truncation on narrow Android screens.
- **Sanitized Failure States**: Providers that fail, time out, or lack coordinates are grouped under `Unavailable (N)` (collapsed by default unless all providers failed) with concise human-readable reasons (`Failed to fetch`, `Request timed out`, `HTTP 429`)—never exposing raw request URIs or verbose stack prefixes.

---

## 6. Progressive & Streaming Lookup UX

Rather than blocking the entire page until the slowest of 10 providers finishes or times out, IPGeo streams results progressively through three stages:

1. **Stage 1 — Shimmer Skeleton (`0 ms` → First Valid Response)**:
   - Shown immediately after splash dismissal or when starting a new lookup.
   - Dismisses as soon as the **first valid provider** returns coordinates (typically `150–400 ms`), rather than waiting for all 10 providers.
   - If every provider fails, the skeleton transitions directly to the final `Unavailable` view once all 10 settle.

2. **Stage 2 — Live Streaming View (First Response → `10/10` Settled, capped at `5s`)**:
   - The real IP card, Geo Consensus, ASN & Owner, map, and provider list appear immediately with the initial responding source(s).
   - A subtle **live progress pill** (`#F0FDFA` fill, `#CCFBF1` border, `#0F766E` text + pulsing indicator dot, e.g., `4/10`) appears in the header bar while remaining providers are still in flight.
   - Incoming arrivals are **coalesced (~`250 ms` window)** so the UI refines calmly in 2–4 smooth steps instead of flickering on every single response.
   - Map tiles remain anchored in place while additional pins drop onto the existing map canvas, and the user's expand/collapse state on accordions is preserved.
   - `Unavailable (N)` stays collapsed during streaming so transient failures don't interrupt reading; it auto-expands only if the lookup finishes with zero valid results.

3. **Stage 3 — Settled State (≤ `5s` Worst-Case)**:
   - Once all 10 providers finish (or hit the **5-second per-provider timeout**), the live progress pill fades out smoothly.
   - Any straggler that exceeded `5s` is filed cleanly under `Unavailable (N)` as `Request timed out`.

