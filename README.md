# StreetEye Mobile (Android)

Flutter mobile client for **StreetEye** — a motorbike navigation assistant with landmark-based turn cues, directional hazard audio alerts, and crowdsourced road hazard reporting.

- **Target Platform:** Android 13 (API 33)
- **Framework:** Flutter (Dart `^3.14.3`, Material 3 via `package:material_ui`)
- **Map SDK:** `flutter_map` (OpenStreetMap standard tiles + OSRM routing with offline pilot fallback, zero API key required)
- **Backend API:** Node.js / Express / TypeScript / PostgreSQL (Supabase), deployed on Render (`https://streeteye-api.onrender.com`)

---

## Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (3.50+ / Dart `^3.14.3`)
- Android Studio / Android Command-line Tools with **Android 13 (API 33 / Tiramisu)** SDK
- A physical Android device (with USB Debugging enabled) or an Android 13 Emulator

Verify your environment before building:
```bash
flutter doctor
```

---

## Environment Configuration (No Secrets in Git)

Copy `.env.example` to `.env` (already ignored by `.gitignore`) and adjust values as needed:

```bash
cp .env.example .env
```

Key flags:
- `STREETEYE_API`: Backend origin (`https://streeteye-api.onrender.com`, do not append `/health/ready` or `/docs`).
- `STREETEYE_DATA_MODE`: `demo` or `pilot`.
- `STREETEYE_USE_MOCK_DATA`: `true` to run P1 offline with mock routes/hazards/landmarks; `false` to query the live P5 API.
- `STREETEYE_DEV_SIM`: `true` to enable the P1 Dev Simulation panel (auto-enabled in debug builds).

Never commit `.env`, API tokens, passwords, or Android `.jks`/`.keystore` signing files.

---

## Run, Test & Build Android APK

Install dependencies:
```bash
flutter pub get
```

Run static analysis and automated tests:
```bash
flutter analyze
flutter test
```

Run against the live Render API:
```bash
flutter run --dart-define-from-file=.env
```

Run in standalone P1 mock & simulation mode (zero network dependency):
```bash
flutter run --dart-define=STREETEYE_USE_MOCK_DATA=true --dart-define=STREETEYE_DEV_SIM=true
```

Build a standalone release APK (Android 13 / API 33 compatible):
```bash
flutter build apk --release --dart-define=STREETEYE_API=https://streeteye-api.onrender.com --dart-define=STREETEYE_DATA_MODE=demo
```

The installable APK will be output at `build/app/outputs/flutter-apk/app-release.apk`.

## Demo Without Riding

**In the app (phone or emulator).** With `STREETEYE_DATA_MODE=demo`, tap the search box on the map and pick a trip:
- `Demo · 300 Tô Hiến Thành`: a steady ride past a pothole, a roadwork and a flood, with one bump to review.
- `Demo · GPS yếu · Tô Hiến Thành`: the same ride with a 10-second stop, then about 25 seconds of weak GPS to try a report saved for later.

**On the emulator only.** `tool/demo_drive.py` drives the emulator's GPS along the same route, so the normal search, routing and sensors are used:

```bash
pip install grpcio                 # sends heading and speed; without it alerts stay quiet
python3 tool/demo_drive.py         # parks at the start; follow the printed steps
```

While driving: `b` bump, `p` pause, `+`/`-` speed, `q` quit. Add `--detour` to swing off the route. The script reads `STREETEYE_API` from `dart_defines.local.json`, the environment or `--api`. It cannot simulate weak GPS.

---

## Module Architecture & Documentation

- `lib/theme/`: Design system tokens & Material 3 theme (`Be Vietnam Pro`, Figma v0.3 palette).
- `lib/models/`: P1 route, hazard, and turn-landmark models.
- `lib/state/`: Pure state machines (`LandmarkCardController`, `LocationPermissionController`, `NavigationController`).
- `lib/services/adapters/`: Integration boundaries to P2 (`p2_hooks.dart`), P5 (`streeteye_catalog_adapter.dart`, `snapshot_enrichment_adapter.dart`), OSRM routing (`route_planner_service.dart`), and clustering (`hazard_clusterer.dart`).
- `lib/services/{auth,contributions,offline,radar,sensors}/`: P3 & P4 core services (GPS Foreground Service, Geofencing, TTS Audio, SQLite route cache, Accelerometer bump recorder & idempotent outbox).
