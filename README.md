# Project M.A.N.G.R.O.V.E

## Code map

Use this structure to find a feature quickly:

- `lib/main.dart` — app entry point, theme, and startup routing.
- `lib/*_screen.dart` — feature screens: Home, Navigation, Soil Test, and Login.
- `lib/models/` — typed app data such as users, sampling areas, soil records, and recommendations.
- `lib/services/` — Bluetooth, login/session, and local-storage logic.
- `lib/widgets/` — reusable UI pieces, including the guided tour and three-dot loader.
- `lib/core/` — application-wide validation and runtime configuration.
- `lib/app_theme.dart` and `lib/app_assets.dart` — shared colors, fonts, and asset paths.

Keep UI and navigation in screens, business/device logic in services, and data-only classes in models. This keeps each change focused and easier to trace.

## Hardware monitoring

Home's **Monitoring** action opens a live diagram for the 3-pin NPK probe,
5-pin 7-in-1 soil probe, two independent MAX485 modules, ESP32-WROOM-32,
and Letume battery (11.1V nominal, up to 12.6V). Green indicates a
passed check, red a reported fault, gray an unverified/disconnected part,
and amber an overdue update. The cleaner Monitoring screen has Diagram and
Components views, a status summary, and wiring/troubleshooting on tap.
MAX485 #1 uses GPIO16/17/4; MAX485 #2 uses GPIO26/27/25.
See [hardware/README.md](hardware/README.md) for the updated ESP32 firmware,
separate NPK probe configuration, and battery voltage sensing requirements.

## Connect to the website

The app connects to the Mangrove mobile API by default:
`https://motor-dry-etching.ngrok-free.dev/api/mobile`.
Sign in with the **field researcher** email and password created on the website.
The first sign-in needs internet. Keep **Keep me signed in** checked to reopen
this account and continue fieldwork offline. Passwords are never saved; the
server token uses secure storage.

```powershell
flutter run -d windows
```

To point a build at another tunnel or server:

```powershell
flutter run --dart-define=MOBILE_API_BASE_URL=https://YOUR-HOST/api/mobile
```

Use `--dart-define=MOBILE_API_BASE_URL=` for a separate offline demo build.
The old PHP batch-sync backend is not used by the mobile integration.

## Offline readings and assigned coordinates

- Each reading commits to the phone's Hive database before any upload starts.
  The queue, point UUID, account owner, measurement time, and retry ID survive
  app restarts. Successful uploads retain the local copy in **Previous Tests**.
- Automatic sync runs after saving, every 30 seconds while the app is in the
  foreground, and on resume. **Sync now** runs it immediately. Once the server
  is reachable, pending records upload one at a time. The same `sync_id` is used
  on every retry, including a timeout after the server already accepted it.
- The app downloads `/assigned-points` even when there are no pending readings.
  Coordinates, project, area name, and priority are cached per account. Open
  **Navigate**, select a point, and use GPS to enter its 15-meter test zone.
  **Use offline map** displays the saved point and GPS without map-tile downloads.
  Satellite imagery requires internet unless the tiles are already cached.
- A successful assignment refresh replaces the cache, including removals and
  an empty list. A failed refresh preserves saved coordinates. A point with a
  reading already saved on this phone is hidden from pending navigation.
  Its unsynced reading stays in the queue even if the assignment disappears.
- Sensor readings and simulated readings linked to a website point upload
  through the same soil-reading endpoint with the same measurement fields.
  Simulation adds no server fields or database tables. Each assigned point
  accepts one reading, including a simulated reading. Open **Navigate**, select
  an assigned point, enter its 15-meter zone, then use **Simulate** and save.
  Records without `point_id` stay local until explicitly linked. For an existing
  owned reading, open **Previous Tests → Link to website point**, choose the
  original assigned point by its name and coordinates, then **Link and sync**.
  This preserves the measurements and retry ID and enforces one reading per
  point. Ownerless legacy readings cannot be claimed by another account. Genus-only
  recommendations such as `Sonneratia sp.` remain in local history but are omitted
  from the API payload because the server accepts specific species only.
- A 401 stops authenticated requests, clears the expired session, and asks for
  sign-in again. Readings stay on this phone and resume syncing under the same
  account. A 403 or 422 upload is flagged **Needs attention** in Previous Tests
  and stops retrying; other points continue syncing.

The dashboard shows pending uploads, records needing attention, and connection
errors. A mobile signal does not guarantee the ngrok server is reachable: keep
the development PC awake and its tunnel running. Uploads run while the app is
open or after its next resume; they do not run while the app is fully closed.

On Android, iOS, and desktop, local data is stored in `mangrove_field_data.hive`
in the app support directory. Web builds use browser IndexedDB. Existing
SharedPreferences records migrate automatically and remain backed up in the
original preferences. Uninstalling or clearing app storage removes local data.

The API reference supplied for this integration is in
[docs/mobile-api-reference.md](docs/mobile-api-reference.md).
The earlier standalone PostgreSQL backend remains in `backend/` as reference.

## Android installer

The release APK installs directly on Android 7.0 or newer (API 24+). Build it
from the project directory and copy the result into the distribution folder:

```powershell
flutter build apk --release --no-pub
New-Item -ItemType Directory -Path dist -Force
Copy-Item build/app/outputs/flutter-apk/app-release.apk dist/MANGROVE-1.0.6-android.apk
```

Upload only `dist/MANGROVE-1.0.6-android.apk` to Google Drive and share its link.
On the phone, download and open the APK, then allow installation from that
browser or file app if Android asks. Open M.A.N.G.R.O.V.E and grant location and
Bluetooth permissions for navigation and the soil sensor. Phone instructions
are also available in `dist/INSTALL.txt`.

Version 1.0.6 (build 7) includes the latest app changes. Install it over the
existing release to keep saved records and settings.

Keep `android/key.properties` and `android/app/projectm-release.jks` private,
and preserve a backup of both for signing future updates. Builds connect to the configured mobile API by default.

An older build signed with the debug key cannot be updated directly with this
release APK. Preserve its local records before uninstalling it, or use a
different phone; uninstalling removes the app's saved data.

## Terms and Conditions

The first sign-in follows **Loading → Login → Authorization → Loading → Home**.
Checking **Keep me signed in** saves the account on this device. Later launches
open Home after the opening loader when the saved account has accepted the
Terms and Conditions. Otherwise, the agreement is shown before Home.
Leaving the checkbox unchecked requires sign-in on the next launch. Signing out
or declining the agreement clears the saved login. Accepting the agreement shows
the animated dot loader for two seconds before opening Home.

The landing page is preserved at the `/landing` route for future plans. It is
not part of the active startup or authorization flow.

On the first login for each account on this device, users are shown the bundled
Terms and Conditions (version 2.0). They must tick the agreement checkbox and
select Next before reaching the workspace. Acceptance is saved once per account
and survives signing out, restarting the app, and app updates. Later logins skip
the agreement and show the two-second loader before Home. Previously saved
agreements are honored, including those saved by older app versions.

Sign In fades into animated dots while signing in, including a brief visible
animation for instant offline sign-in. Sign Out immediately shows the animated
dot screen while clearing the local session, then returns to Login. Repeated
taps are disabled during both actions. These dots stay still when reduced
motion is enabled on the device.

## First-time tutorial

The first login that reaches Home shows a six-step guided tour of GPS, Bluetooth,
sampling navigation, soil testing, and saved results. Each step highlights the
relevant control and scrolls it into view. Users can go back, skip, or finish the
tour, then replay it anytime with the **Tutorial** button on Home.
Finishing or skipping keeps the shared GPS session active. When the tour closes
on Home without a location fix, it retries GPS automatically.

Navigate continues with four spotlight callouts: tap the highlighted map to
place a practice pin, save the pin, review the 15-meter arrival check, and start
the first soil test. The map remains interactive inside its spotlight while
unrelated controls are dimmed and blocked. The Start button stays locked outside
the 15-meter area. Saving the test returns to the dashboard tutorial for Test
Soil and Previous Tests. Skip tour remains available throughout Navigate.

Both practice soil tests continue with five matching frames: start a simulated
or connected-sensor test, watch all 20 readings, review the six soil parameters,
read the mangrove recommendation, and save the result. The recommendation's
Next button enables the required Save action. Each frame reveals the real
control, including GPS retry and stopping an active sensor test. Skip tour
preserves the readings and leaves normal soil testing available.

Previous Tests highlights the newly saved practice record. Opening it frames
the result, then guides the user to the actual Finish tutorial button after
reviewing it. Skipping leaves saved results accessible.

The first display is remembered per account on this device, including separate
offline demo accounts. Later logins and app restarts do not open the tour again,
even if the app was closed before finishing it. The Tutorial button remains
available to replay it manually. On Android, opening the app automatically
requests location permission and prompts to enable Location if it is off, then
starts the existing automatic Bluetooth connection. Home and Navigate share the
GPS session, including during the tutorial. Returning to the app rechecks GPS;
declining a system prompt does not immediately repeat it. GPS tracking pauses
while the app is in the background.


## Verify the app

The regression suite uses a separate offline configuration so widget tests do
not contact the live server. API and sync tests inject HTTP clients with mobile
API responses, including network failures, rejected readings, expired tokens,
and assignment changes. Native Hive tests close and reopen the on-disk database
to check that points, upload IDs, and review flags survive restarts.

```powershell
flutter analyze
flutter test --dart-define=MOBILE_API_BASE_URL=
```
