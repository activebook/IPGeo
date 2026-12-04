<div align="center">
  <img src="assets/images/app_icon.png" alt="IPGeo Icon" width="96" height="96" />
  <h1>IPGeo</h1>
  <p>
    <strong>Multi-source IP geolocation, ASN lookup, and consensus mapping — on the Web and Android.</strong>
  </p>
  <p>
    <a href="https://activebook.github.io/IPGeo/">
      <img src="https://img.shields.io/badge/Web%20App-Try%20Online-0D9488?style=for-the-badge&logo=googlechrome&logoColor=white" alt="Open Web App" />
    </a>
    <a href="https://github.com/activebook/IPGeo/releases/latest">
      <img src="https://img.shields.io/badge/Android-Download%20APK-065F46?style=for-the-badge&logo=android&logoColor=white" alt="Download Android APK" />
    </a>
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-475569?style=for-the-badge" alt="MIT License" />
    </a>
  </p>
</div>

---

## Try It Now

| Platform | How to Access |
| :--- | :--- |
| **Online Web App** | Open directly in your browser at **[activebook.github.io/IPGeo](https://activebook.github.io/IPGeo/)** — no installation required. |
| **Android App** | Download the latest `.apk` (with SHA-256 checksum) from **[GitHub Releases](https://github.com/activebook/IPGeo/releases)**. |

---

## What IPGeo Does

Single IP geolocation databases often disagree by city, region, or even country—especially for leased or re-homed IP blocks. **IPGeo** queries multiple independent geolocation services simultaneously (10 on the Web, 11 on Android) and combines their answers with physics-based latency checks in one clear view:

- **Automatic IP Detection** — Instantly detects your public **IPv4** and **IPv6** addresses on launch, with one-tap switching on dual-stack networks.
- **Custom IP Lookup** — Search any IPv4 or IPv6 address and return to your local connection anytime with a single tap.
- **Trust-Weighted Geo Consensus** — Compares all responding providers, weights higher-accuracy sources more heavily, groups agreeing locations together, and displays a confidence indicator.
- **Latency Verification** — Automatically pings conflicting location clusters from nearby probes to confirm physical proximity and flag unreachable/impossible locations.
- **ASN & Network Owner** — Identifies the Autonomous System Number (ASN) and network operator behind the IP alongside each provider's reading.
- **Interactive Cluster Maps** — Plots every provider's color-coded pin on a street map for each location cluster, with a full-screen interactive map mode for zooming and inspecting individual pins.
- **Transparent Provider Breakdown** — Lists coordinates, ASN, owner, and response latency for every responding provider, while keeping any failed or unreachable sources cleanly tucked under **Unavailable**.

---

## Documentation

- **[DESIGN.md](DESIGN.md)** — Visual language, UX flows, layout, and interaction design.
- **[TECH.md](TECH.md)** — Architecture, provider integrations, consensus logic, build instructions, and CI/CD pipelines.
- **[LICENSE](LICENSE)** — Released under the [MIT License](LICENSE).
