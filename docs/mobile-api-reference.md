# Mangrove Mobile API

Reference for the Flutter field-field researcher app. Send this file to the mobile developer as is.

**Base URL:** `https://motor-dry-etching.ngrok-free.dev/api/mobile`

> The server runs on a development PC behind an ngrok tunnel. If requests fail to connect, the PC may be off or asleep. Test on mobile data first: some Wi-Fi routers cannot resolve the ngrok address.

---

## 1. Quick start

1. Log in with `POST /login` to get a token.
2. Send that token on every other request.
3. Pull the field researcher's points with `GET /assigned-points`.
4. At each point, record the reading locally, then upload it with `POST /points/{point_id}/soil-reading`.

### Headers on every request

```
Accept: application/json
Content-Type: application/json
Authorization: Bearer <token>          (every endpoint except /login)
```

Optional and harmless: `ngrok-skip-browser-warning: 1`

### Who can log in

Only accounts with the **field researcher** role. They use the same email and password as their web account. Researchers and admins are rejected with 403.

---

## 2. Endpoints

### POST `/login`

Request:

```json
{ "email": "tech@example.com", "password": "..." }
```

200:

```json
{
  "token": "1|abcdef...",
  "user": { "id": "uuid", "name": "Ana Cruz", "email": "tech@example.com" }
}
```

| Status | Meaning |
|---|---|
| 422 | Wrong email or password |
| 403 | Account is not a field researcher, or has been deactivated |

Store the token in secure storage (`flutter_secure_storage`). Do not store the password.

### POST `/logout`

Revokes the current token. 200 on success.

### GET `/assigned-points`

200:

```json
{
  "points": [
    {
      "id": "9f3c1c2e-....",
      "latitude": 11.2345,
      "longitude": 124.5678,
      "priority_rank": 1,
      "project_name": "Coastal Trial",
      "aoi_name": "North Plot",
      "transmitted_at": "2026-11-19T10:00:00+00:00",
      "received_at": null
    }
  ]
}
```

- Returns only points assigned to the logged-in field researcher that have not been collected yet, ordered by `priority_rank` (1 = visit first).
- `id` is a UUID string. Keep it exactly as given: it is needed for the upload URL.
- A point that disappears from this list was collected or reassigned. Do not keep showing it as pending.
- An empty list means nothing is currently assigned. It is not an error.

### POST `/points/{point_id}/soil-reading`

`point_id` is the `id` from `/assigned-points`.

All fields are optional, but **at least one measurement field is required**.

| Field | Type / range | Notes |
|---|---|---|
| `species` | string | Accepts "Rhizophora mucronata" (case and spaces are normalised). Allowed: Rhizophora mucronata, Rhizophora apiculata, Avicennia marina, Sonneratia alba. Anything else is a 422 |
| `soil_type` | string, max 100 | e.g. "Sandy clay or clay loam" |
| `ph_avg` | number, 0 to 14 | Measurement |
| `salinity_avg` | number, 0 or more | Measurement. **ppt** |
| `moisture_avg` | number, 0 to 100 | Measurement. Percent |
| `nitrogen_avg` | number, 0 or more | Measurement. ppm |
| `phosphorus_avg` | number, 0 or more | Measurement. ppm |
| `potassium_avg` | number, 0 or more | Measurement. ppm |
| `reading_count` | integer, 1 or more | How many raw readings were averaged. Defaults to 20 |
| `recorded_at` | ISO 8601 datetime | When it was measured. Must not be in the future |
| `sync_id` | string, max 100 | Your unique id for this record. Makes retries safe |
| `suitability_rating` | `suitable`, `marginal` or `unsuitable` | |
| `remarks` | string, max 2000 | |

Example:

```json
{
  "species": "Rhizophora mucronata",
  "soil_type": "Sandy clay or clay loam",
  "ph_avg": 7.8,
  "salinity_avg": 32.0,
  "moisture_avg": 95.0,
  "nitrogen_avg": 1450.0,
  "phosphorus_avg": 14.5,
  "potassium_avg": 290.0,
  "recorded_at": "2026-10-29T08:29:07.082346Z",
  "sync_id": "af7c52dc10e53d3757f9aaaa2ee699fc:1793262547082346"
}
```

200:

```json
{ "message": "Soil reading synced.", "reading": { "id": "uuid", "point_id": "uuid", "...": "..." } }
```

| Status | Meaning |
|---|---|
| 200 | Saved. Also returned as `"Soil reading already synced."` when this `sync_id` was already saved for this point. Mark the local record synced either way |
| 401 | Token missing or invalid. Log in again |
| 403 | This point is not assigned to the logged-in field researcher |
| 422 | Validation failed, no measurement sent, or the point already has a reading from a different record |

**One reading per point.** A second, different reading for the same point is rejected with 422.

---

## 3. Error format

Validation errors:

```json
{ "message": "The ph avg field must be between 0 and 14.", "errors": { "ph_avg": ["The ph avg field must be between 0 and 14."] } }
```

Other errors (403, 422 business rules) come back as `{ "message": "..." }`. Always send `Accept: application/json`, otherwise the server may answer with an HTML page.

---

## 4. Mapping the app's local record

| App field | Send as | Notes |
|---|---|---|
| `id` | not sent | Local only |
| `area_id`, `area_name` | not sent | The server works with points, not areas. See below |
| `recorded_at` | `recorded_at` | |
| `salinity` | `salinity_avg` | Server unit is ppt |
| `ph` | `ph_avg` | |
| `moisture` | `moisture_avg` | |
| `nitrogen`, `phosphorus`, `potassium` | `nitrogen_avg`, `phosphorus_avg`, `potassium_avg` | Server unit is ppm |
| `soil_type` | `soil_type` | |
| `recommended_species` | `species` | |
| `owner_email` | not sent | The token already identifies the user |
| `sync_id` | `sync_id` | |
| `is_simulated`, `recommendation_is_exact_match`, `matched_parameter_count` | not sent | Excluded on purpose |

**The app must store the server's `point_id` with each local record.** The app currently records by "area", but the upload URL needs the point's `id` from `/assigned-points`. A record without a point cannot be uploaded.

---

## 5. Offline and retry behaviour

- Pull points while online and keep them in the local database, so the field researcher can work without signal.
- Upload readings whenever there is signal. Retrying is safe as long as the same `sync_id` is sent.
- Treat a 200 as success even when the message says "already synced".
- On 401, clear the token and show the login screen. Keep the unsynced records, and upload them after logging in again.
- On 422 with "already been recorded" for a different `sync_id`, the point is finished. Stop retrying that record and flag it for the user.

---

## 6. Try it from a terminal

```
curl -X POST https://motor-dry-etching.ngrok-free.dev/api/mobile/login \
  -H "Accept: application/json" -H "Content-Type: application/json" \
  -d '{"email":"TEST_EMAIL","password":"TEST_PASSWORD"}'

curl https://motor-dry-etching.ngrok-free.dev/api/mobile/assigned-points \
  -H "Accept: application/json" -H "Authorization: Bearer TOKEN"
```

---

## 7. Known limits (for the developer to plan around)

- Tokens currently do not expire. They stop working after `/logout`, or when an admin removes them.
- Deactivating a field researcher on the web only takes effect at their next login.
- There is no in-app password reset or change. A forgotten password is reset through the website's "forgot password" email link.
- Uploads are one reading per request. There is no batch endpoint.
- There is no photo or file upload.
- There are no push notifications. The app finds new assignments by pulling `/assigned-points`.
- The `/login` endpoint has no rate limit yet.
- The server is a development setup and can be offline.

---

## 8. Things the developer may ask, and the answers

| Question | Answer |
|---|---|
| Do I need an API key? | No. Login returns a token, and that is the only credential |
| How does the server know which points are mine? | From the token. The server returns only points assigned to the logged-in user |
| Can I get imagery or maps? | No. The API sends coordinates and metadata only. The app does not need the orthomosaic |
| Which coordinate order? | `latitude`, `longitude` as separate numeric fields, in decimal degrees |
| Time zone for timestamps? | ISO 8601. Send `recorded_at` in UTC (`Z`) |
| What if the list is empty? | Nothing is assigned. A researcher assigns points on the website |
| Where do test accounts come from? | An admin creates the field researcher account on the website and gives you the email and password |
