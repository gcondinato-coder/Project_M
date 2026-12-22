# Backend configuration

The API reads its database and browser-origin settings from environment variables.
Local XAMPP development keeps the existing `root`/empty-password defaults, but
production mode refuses to start with those credentials.

Configure these values in Apache/PHP before deployment:

- `APP_ENV=production`
- `MANGROVE_DB_HOST`
- `MANGROVE_DB_PORT`
- `MANGROVE_DB_NAME`
- `MANGROVE_DB_USER`
- `MANGROVE_DB_PASSWORD`
- `MANGROVE_ALLOWED_ORIGINS` (comma-separated HTTPS origins; mobile apps do not send an Origin header)

Deploy `bootstrap.php` together with `login.php`. Never place real credentials in
the repository or return exception details in API responses.

## PostgreSQL soil-test sync

`postgresql/` is a separate PHP REST API for PostgreSQL. The existing MySQL
`login.php` and `bootstrap.php` keep their behavior. Deploy the PostgreSQL login
and sync endpoints together when enabling uploads: the legacy MySQL login does
not issue the bearer token required by the new sync endpoint.

The mobile app saves on the device first and sends batches through HTTPS. It
does not connect directly to PostgreSQL. No PostgreSQL database, account or
deployment is created by these files.

### Server setup

Use PHP 8.1 or newer with PDO and `pdo_pgsql`, plus a PostgreSQL server. The
local PHP executable can run validation tests even when `pdo_pgsql` is absent,
but API database connections require that extension.

Set the following in the PHP server environment. Values below are placeholders;
put actual credentials in server configuration or a secret store outside this
repository. The new API has no default database credentials.

```text
APP_ENV=production
MANGROVE_PG_HOST=<database-host>
MANGROVE_PG_PORT=5432
MANGROVE_PG_NAME=<database-name>
MANGROVE_PG_USER=<dedicated-application-user>
MANGROVE_PG_PASSWORD=<database-password>
MANGROVE_PG_SSLMODE=verify-full
MANGROVE_SESSION_TTL_SECONDS=604800
MANGROVE_ALLOWED_ORIGINS=https://<your-browser-app-origin>
```

`verify-full` is the default PostgreSQL TLS mode. Configure the database CA
certificate on the PHP host as required by libpq. Production rejects the
`postgres` database account and `sslmode=disable`. For a local database without
TLS, explicitly set `APP_ENV=development` and `MANGROVE_PG_SSLMODE=disable`.
Session lifetime defaults to seven days and accepts 300 through 2592000 seconds.
Mobile apps do not send an Origin header. For browser access, list exact allowed
origins separated by commas; CORS permits `Authorization`, `Content-Type`, and
`Accept` headers.

Apply the schema to a dedicated database with an administrator/migration role:

```sh
psql --host=<database-host> --username=<migration-user> --dbname=<database-name> --set=ON_ERROR_STOP=1 --file=backend/postgresql/schema.sql
```

For an existing database, deploy the updated PostgreSQL PHP files first, then
apply the metadata-removal migration with the migration role:

```sh
psql --host=<database-host> --username=<migration-user> --dbname=<database-name> --set=ON_ERROR_STOP=1 --file=backend/postgresql/migrations/001_remove_soil_test_metadata.sql
```

The migration drops `is_simulated`, `recommendation_is_exact_match`, and
`matched_parameter_count` from `soil_tests`. Readings, recommended species,
record IDs, ownership and timestamps are preserved. Re-running `schema.sql`
alone does not remove columns from existing tables. New app records omit these
fields, and the API ignores them when sent by older app versions. Duplicate
uploads compare the retained database fields, so an older payload hash does
not prevent an unchanged record from being acknowledged again.

Provision real app users using PHP's `password_hash()`. The CLI helper reads the
password from standard input and inserts its hash, with no password argument or
plaintext password in PostgreSQL:

```sh
php backend/postgresql/provision_user.php user@example.test First Last
```

Supply one password line on stdin from your password/secret tooling. Direct
terminal input may be visible; use a hidden password prompt or a secret pipe
when provisioning. Use the same environment variable names above with a
management database role that can insert users, then configure the HTTP server
with the application role. This helper is CLI-only and does not create a public
registration endpoint. Existing MySQL
accounts are not copied automatically; provision/import their verified password
hashes into this PostgreSQL `users` table when needed.

Give the application database role the required schema access: `SELECT` and
`UPDATE` on `users`, `SELECT`, `INSERT` and `UPDATE` on `api_sessions` (the sync
transaction takes a share lock during authentication), `SELECT` and `INSERT`
on `soil_tests`, and usage on their identity sequences. Perform user creation,
session revocation, expiry cleanup and schema changes with a separate management
role. Ensure Apache/PHP forwards the `Authorization` header (for example, use
`CGIPassAuth On` with Apache CGI/FastCGI). Serve the endpoints over HTTPS and
apply your host's login rate limit; the app never ships database credentials.

### HTTP contract

`POST /postgresql/login.php` accepts the existing JSON email/password contract.
It uses `password_verify()` and returns the existing user profile fields plus
`access_token` and `expires_at`. The opaque token contains 32 random bytes;
only its SHA-256 hash is stored in `api_sessions`. Expired or revoked sessions,
and inactive users, cannot upload. Revoke a session by setting its `revoked_at`.
Passwords must contain 1–72 UTF-8 bytes, for login and provisioning. Longer
passwords are rejected so bcrypt's 72-byte truncation cannot make distinct
passwords equivalent; this limit counts bytes rather than characters.

`POST /postgresql/sync_soil_tests.php` requires
`Authorization: Bearer <access_token>` and `Content-Type: application/json`.
The body is `{ "tests": [<soil record>] }`, with 1–25 records and at most 65536
UTF-8 bytes. Each record has the model's `toJson()` fields plus the stable
`client_test_id` upload ID. The server derives ownership from the authenticated
session; submitted `user_id`, owner email or other ownership fields have no
effect. `recorded_at` must include `Z` or an explicit UTC offset. The app sends
UTC for uploads and retains its local display time.

Numbers must be finite JSON numbers. Accepted ranges are salinity 0–1000 ppt,
pH 0–14, moisture 0–100%, and each N/P/K reading 0–1000000 mg/kg. pH, soil type,
and species recommendation may be null. Text limits in bytes: IDs 128, area
name and recommended species 200, soil type 100. The schema stores readings,
the recommended species, account ownership, upload identity and timestamps.

Successful responses are `{ "success": true, "acknowledged_ids": [<ids>] }`.
The server commits the entire batch before sending any acknowledgement. An
immutable `(user_id, client_test_id)` unique key prevents duplicates. A retry
with the same normalized data is acknowledged again; reuse of the ID with
different data returns 409 and rolls the batch back. A lost response can safely
be retried. Validation failures return 400/413/422, unauthenticated sessions
return 401, and server/database failures return a generic 500. Failed requests
leave the app's saved tests pending.

### App configuration

Enable both endpoints at build/run time, substituting your deployed HTTPS host:

```sh
flutter run --dart-define=LOGIN_ENDPOINT=https://<api-host>/postgresql/login.php --dart-define=SOIL_SYNC_ENDPOINT=https://<api-host>/postgresql/sync_soil_tests.php
```

Leave `SOIL_SYNC_ENDPOINT` unset for local-only use. A login response without a
token cannot authorize uploads. The app protects its bearer token in platform
secure storage and manages the sync service at the app root; signing out clears
credentials. Newly saved tests belong to the signed-in account. Existing
ownerless records and local demo records stay on the device and are not
automatically uploaded under a later user's account. The local copy remains
available after upload.

### Validation

The request validation tests use no PostgreSQL server and no network:

```sh
php backend/postgresql/tests/validation_test.php
php -l backend/postgresql/login.php
php -l backend/postgresql/sync_soil_tests.php
```

These cover body and batch limits, timestamp normalization, malformed readings,
ownership exclusion, retry fingerprints and bearer parsing. Run a real
PostgreSQL integration check after server setup: sign in, submit a batch twice,
verify one row per ID, reuse an ID with changed data and verify a 409, then test
an expired token and a failed transaction. Confirm acknowledgements occur only
for committed rows.

Reference: [PHP password verification](https://www.php.net/manual/en/function.password-verify.php),
[PDO prepared statements](https://www.php.net/manual/en/pdo.prepare.php),
[PostgreSQL conflict handling](https://www.postgresql.org/docs/current/sql-insert.html),
and [PostgreSQL TLS modes](https://www.postgresql.org/docs/current/libpq-ssl.html).
