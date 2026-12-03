# IPGeo (Flutter Web & Android)

A cross-platform Flutter application for **Android** and **Web** that estimates and visualizes an IP address's geolocation, ASN, and network owner by querying 10 independent HTTPS IP geolocation providers (`ipwho.is`, `GeoJS`, `ipapi.co`, `FreeIPAPI`, `IP.SB`, `IPinfo.io`, `IP2Location.io`, `IPLocate.io`, `IPQuery.io`, and `ip.guide`), grouping agreeing results by normalized location and geographic proximity, and plotting provider markers on interactive maps.

## Live Web & Android Releases

- **Live Web App (GitHub Pages)**: Automatically built and deployed on every push to `main` via [`.github/workflows/deploy.yml`](.github/workflows/deploy.yml).
- **Android APK Releases**: Pushing a version tag (e.g., `v1.0.0`) or triggering **Release Android APK** from the Actions tab runs [`.github/workflows/release.yml`](.github/workflows/release.yml) and publishes `IPGeo-<tag>.apk` + `.sha256` directly to **GitHub Releases**.

## Run Locally

1. Ensure the [Flutter SDK](https://docs.flutter.dev/get-started/install) and Android SDK (for mobile builds) are installed.
2. Fetch dependencies:
   ```bash
   flutter pub get
   ```
3. Run static analysis and tests:
   ```bash
   flutter analyze
   flutter test
   ```
4. Run on a connected Android phone:
   ```bash
   flutter run
   ```
   Or build APKs and install via `adb`:
   ```bash
   flutter build apk --debug
   adb install build/app/outputs/flutter-apk/app-debug.apk
   # Release APK:
   flutter build apk --release
   ```
5. Run or build for Flutter Web:
   ```bash
   flutter run -d chrome
   flutter build web
   ```
