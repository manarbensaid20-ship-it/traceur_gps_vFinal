# Native Android integration (Flutter + Kotlin)

This update adds a native Android WorkManager flow for periodic Django alert checks.

## Added
- `MainActivity.kt`: MethodChannel `livestock/native` with `schedulePeriodicSync`, `cancelPeriodicSync`, and `showTestNotification`.
- `workers/AnimalSyncWorker.kt`: network-constrained periodic worker (minimum interval: 15 minutes) that calls `GET /api/alerts/` with the access token saved by `shared_preferences` and posts a native notification for a newly observed alert.
- `lib/services/native_background_service.dart`: Dart wrapper for the MethodChannel.
- Login/session restore schedules the worker; logout cancels it.
- Android dependencies and INTERNET permission.

## Build and run
From `livestock_app`:

```powershell
flutter clean
flutter pub get
flutter run
```

For a physical Android phone, configure the API address to the computer's LAN IP (not `10.0.2.2`), for example:

```powershell
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000
```

The Android app must have notification permission enabled. `WorkManager` runs periodically, not at an exact minute; Android may defer execution to preserve battery. The first successful run records the latest alert as a baseline, then notifications are generated when the newest alert changes.

## Important scope
This update implements background **alert synchronization**, not continuous GPS tracking. WorkManager is intentionally not used for continuous location updates. Continuous GPS needs a separately designed foreground location service, runtime background-location permissions, and clear user-visible controls. The project continues to use its existing Flutter Geolocator flow for location features.

`usesCleartextTraffic=true` is retained for the project's current local HTTP API setup. Use HTTPS and disable cleartext traffic for production deployment.
