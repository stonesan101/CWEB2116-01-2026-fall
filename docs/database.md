# Database schema

MySQL 8.0.46 (There's a later version that was released Sep 1, 2026, Version 26.7.0) database called **app_db** until we decide on an official name. It's the name of the database for the Pokemon Card Scanner. It stores users, user feedback, the object catalog of cards, uploaded scans, model predictions and model versions.

| Folder | Content |
| -------------- | --------------- |
| ../database/setup/ | Queries for creating the database, accounts, grants and tables. |
| ../database/setup/tests/ | Privilege checks |
| ../database/examples/ | Example query that inserts and reads a test card |

## Setup

Setup and test instructions are in `../database/README.md`. Assuming there's only access to the terminal. Otherwise just run each query in the order described in the `../database/README.md` file.

1. Run `../database/setup/create-db-and-users.sql`. This will create the database and the three accounts.
2. Run `../database/setup/schemas.sql`. It creates the tables.
3. And then run `../database/setup/privileges.sql` to setup the grants for **app_admin** and **app_api**.

It has to be in that order because MySQL doesn't let you create these table grants when the table doesn't exist.

`../database/setup/create-db-and-users.sql` prints a random password for each account, I suggest during the setup process, that they execute each line, write down the password for each account (The password is only shown once).

## Connecting the API (Story #12)

`auth_server` keeps accounts in the `users` table when `DB_HOST` is set. Without it, accounts stay in memory (a restart wipes them), so the server and its tests still run without MySQL.

1. Set up the database as above and copy the **app_api** password.
2. Copy `../.env.example` to `auth_server/.env` (git-ignored), and fill in `JWT_SECRET`, `DB_HOST`, the **app_api** password and `UPLOAD_DIR`. Environment variables with the same names override the file. See [Server settings](../README.md#server-settings-env).

| Setting | Default | Notes |
| --- | --- | --- |
| DB_HOST | (none) | Turns MySQL on. Empty means in memory. |
| DB_PORT | 3306 | |
| DB_NAME | app_db | |
| DB_USER | (required) | Use **app_api**, never root. |
| DB_PASSWORD | (required) | Never printed or logged. |
| DB_SECURE | true | TLS to MySQL. MySQL 8 needs it (or RSA) for its default login method. |
| UPLOAD_DIR | (required) | Where scanned photos are kept. See [Saving scans](#saving-scans-story-55). |

3. Start the server: `dart run auth_server/bin/server.dart`. It prints `Users: MySQL app_api@host:port/app_db`, or stops with `Could not connect to MySQL` and exit code 1 when it can't connect. The password is never in the message.

What the API does with the `users` table:

| Action | Route | SQL (always `?` placeholders) |
| --- | --- | --- |
| Insert | `POST /register` | `INSERT INTO users (email, password_hash, display_name)`. Only the bcrypt hash is stored. Email at most 255 and name at most 100 characters, otherwise 400. A duplicate email is 409. |
| Read | `POST /login`, `GET /admin` | `SELECT password_hash / display_name / role`. Admin comes from the `role` column. (`ADMIN_EMAILS` is only used by the in-memory store.) |
| Update | `PATCH /api/account` `{"name"}` | `UPDATE users SET display_name`. Needs a valid token. 1 to 100 characters. |
| Delete | `DELETE /api/account` `{"password"}` | `DELETE FROM users`. Needs a valid token and the password again. Their scans and feedback go with it (`ON DELETE CASCADE`). |

Emails are stored trimmed and in lowercase. Each request opens a short-lived connection with a 5 second limit, so a database restart is picked up without restarting the server. If MySQL is down, requests get `503 {"error":"Service unavailable"}` and only the server log has the details.

### Testing against a database

The MySQL tests in `auth_server/test/mysql_user_store_test.dart` and `account_test.dart` run only when these are set, and are skipped otherwise. Use a throwaway database (for example a Docker `mysql:8.4` container set up with the three scripts above), never one with real data.

```powershell
$env:TEST_DB_HOST = "127.0.0.1"; $env:TEST_DB_PORT = "3307"; $env:TEST_DB_NAME = "app_db"
$env:TEST_DB_USER = "app_api"; $env:TEST_DB_PASSWORD = "<app_api password>"
$env:TEST_DB_ADMIN_EMAIL = "<a user you set to role admin as root>"   # optional
$env:TEST_DB_SEED_USER = "app_admin"; $env:TEST_DB_SEED_PASSWORD = "<app_admin password>"   # scan and seed tests
dart test auth_server/test
```

## Saving scans (Story #55)

### Seeding cards and the model version

A prediction points at a card in `objects` and at the active row in `model_versions`, so seed both before the first scan. `auth_server/bin/seed_cards.dart` reads the model's `labels.json`, `matcher.json` and `training_results.json`, looks every card up in TCGdex, and writes them as **app_admin** (app_api may not change cards).

```powershell
$env:DB_HOST = "127.0.0.1"; $env:SEED_DB_PASSWORD = "<app_admin password>"
dart run auth_server/bin/seed_cards.dart --model-dir C:\ml-artifacts\models\card-matcher-v0.3.0 --results C:\ml-artifacts\results\card-matcher-v0.3.0\training_results.json
```

- It is safe to run again: cards are matched on `label` and model versions on `name` and `version`, then updated. Everything is one transaction, so a failure changes nothing.
- `objects`: `label` is the TCGdex card id, `display_name` the card name, `category` the set name, and `attributes` has `setId`, `number`, `rarity` and `imageUrl`.
- `model_versions`: `card-matcher-v0.3.0` is stored as name `card-matcher` and version `v0.3.0`. `confidence_threshold` is the model's threshold, `accuracy` its real-photo test accuracy (`test_top1`), and `metrics` the other results. It becomes the only active version.
- `SEED_DB_USER` (default `app_admin`) and `CARD_API_BASE_URL` (default TCGdex) can be changed.

### UPLOAD_DIR

Photos are kept in the folder named by `UPLOAD_DIR`, under a random name the server makes up. The name sent by the app is ignored. `image_path` holds only that name, so the folder can be moved. The folder is created when missing. The server refuses to start when `DB_HOST` is set and `UPLOAD_DIR` isn't set, isn't writable, or is inside a Git working tree. The server never serves this folder as static files.

### What is stored

For a signed-in user, `POST /api/identify` stores the photo, one `scans` row and one `predictions` row, and adds `scanId` to `data` in its response. The user is found from the email in the token. A user id sent by the app is ignored.

| Scan | Stored | `scanId` |
| --- | --- | --- |
| Card recognised | Photo, `scans` (`completed`), `predictions` linked to the card and the active model version | the new id |
| Card unknown | Photo and `scans` (`completed`), no prediction, so history can show "Not recognised" | the new id |
| Card matcher failed (503) | Choice: nothing is saved, no row and no photo | none, the request fails |
| Guest | Nothing | `null` |
| Database or folder problem, the card isn't in `objects`, or no model version is active | Nothing. The card is still returned and the server logs why | `null` |
| No `DB_HOST` | Nothing | `null` |

## Scan history (Story #56)

A signed-in user's saved scans. Every route needs `Authorization: Bearer <jwt>`, and the user is always found from the email in the token.

| Route | Answer |
| --- | --- |
| `GET /api/history?limit=20&before=<cursor>` | `{"scans": [...], "next": "<cursor>" or null}`, newest first. `limit` is 1 to 50 (default 20). Send `next` as `before` to get the next page. |
| `GET /api/history/{id}` | One scan: `id`, `cardName`, `set`, `number`, `confidence`, `feedback` (`correct`, `incorrect` or null), `createdAt` (UTC). An unrecognised card has null card fields. |
| `GET /api/history/{id}/image` | The photo with its content type, never cached by others |
| `DELETE /api/history/{id}` | 204. Deletes the scan, its prediction and feedback, and then its photo. A photo that can't be deleted is written to the server log. |

| Status | When |
| --- | --- |
| 400 | `limit` or `before` is not valid |
| 401 | No token, or an invalid or expired one |
| 404 | The scan doesn't exist or belongs to someone else (the same answer), or its photo is gone |
| 503 | The database is down, or the server runs without `DB_HOST` |

Scans come from the `scan_history` view. The set and number come from the card of the view's prediction.

## Security

### Credentials in .env

- Account passwords are generated by MySQL, so the passwords aren't written in any SQL files.
- The API reads its connection settings from `auth_server/.env`, which `.gitignore` ignores. `.env.example` lists every setting with empty secrets; never put real values in it.

### Privileges

| Account | Used by | Privileges |
| --------------- | --------------- | --------------- |
| root | Setup only | Everything |
| app_owner | Migrations and maintenance | All privileges for app_db |
| app_admin | Admin routes in the API | Add and edit cards and model versions |
| app_api | Used by the API | The table below will go into details |

#### **app_api** grants

| Table | Grants | Why |
| --------------- | --------------- | --------------- |
| objects, model_versions | SELECT | Reference data, changed by admins only |
| users | SELECT, INSERT, DELETE, UPDATE (email, password_hash, display_name) | No update on role |
| scans | SELECT, INSERT, DELETE, UPDATE(status) | A scan can't be moved to another user |
| predictions | SELECT, INSERT | Model output can't be edited |
| feedback | SELECT, INSERT, DELETE, UPDATE(is_correct, corrected_object_id, comment) | Users can't approve their own corrections |
| scan_history | SELECT | N/A |

#### app_admin grants

| Table | Grants | Why |
| --------------- | --------------- | --------------- |
| objects and model_versions | SELECT, INSERT, UPDATE | |
| feedback | SELECT, UPDATE(review_status, reviewed_by, reviewed_at) | |
| scan_history | SELECT | See the scan, prediction and confidence behind a correction |

Neither app_api nor app_admin has DDL rights. The `../database/setup/tests/test-modify-privileges.sql` checks the privileges for app_api.

#### Sensitive information

| Field | Protection |
| -------------- | --------------- |
| users.password_hash | Hash before insert |
| users.email | Personal data, not included in the scan_history view |
| users.role | Can't be changed by app_api or app_admin |
| scans.image_path | Path generated |
| feedback.review_status, reviewed_by, reviewed_at | Only writable by app_admin and app_owner |
| Personal data on deletion | Deleting a user will delete their scans, predictions and feedback |

## Tables

All tables use InnoDB with `utf8mb4` for Unicode, rare symbols and emoji support. It's also what they recommend in the MySQL Reference Manual.

### Users

| Column | Type | Note |
| --------------- | --------------- | --------------- |
| id | BIGINT UNSIGNED | PK |
| email | VARCHAR(255) | Unique, case insensitive, must look like an email. |
| password_hash | VARCHAR(255) | Password hash |
| display_name | VARCHAR(100) | Optional |
| role | ENUM('user', 'admin') | Default is 'user'. The API can't change it |
| created_at | TIMESTAMP | N/A |
| updated_at | TIMESTAMP | Refreshes on every update |

### Objects

| Column | Type | Note |
| --------------- | --------------- | --------------- |
| id | BIGINT UNSIGNED | PK |
| label | VARCHAR(100) | Unique. Has to match the class name the model outputs. In the example I've used 'eevee-snorlax-gx-sm-p-297' |
| display_name | VARCHAR(100) | Name of the card shown in the app. I'll use the previous example 'Eevee & Snorlax GX' |
| category | VARCHAR(100) | Optional, example used 'Pokemon Card' |
| description | TEXT | Optional |
| attributes | JSON | Details like set, number, illustrator, etc. |
| created_at | TIMESTAMP | N/A |

### Model versions

| Column | Type | Note |
| --------------- | --------------- | --------------- |
| id | BIGINT UNSIGNED | PK |
| name | VARCHAR(100) | |
| version | VARCHAR(50) | name and version, unique together |
| description | TEXT | Optional |
| artifact_path | VARCHAR(500) | Where the model is stored |
| accuracy | DECIMAL(5, 4) | Optional, from 0 to 1 |
| metrics | JSON | Default {} |
| confidence_threshold | DECIMAL(5, 4) | Default `0.7`, from 0 to 1. Anything below 0.7 would be "low confidence" |
| is_active | BOOLEAN | At most, a single row can be active. This is enforced by the unique key. |
| active_flag | TINYINT | Generated 1 when active, if inactive set it to NULL. The unique key is on this column. |
| released_at | TIMESTAMP | N/A |

### Scans

| Column | Type | Note |
| --------------- | --------------- | --------------- |
| id | BIGINT UNSIGNED | PK |
| user_id | BIGINT UNSIGNED | FK -> users.id (Cascades on delete) |
| image_path | VARCHAR(500) | The server should generate the path |
| image_mime_type | ENUM | `image/png`, `image/jpeg` or `image/webp` |
| image_size_bytes | INT UNSIGNED | Must be above 0 |
| status | ENUM('pending', 'completed', 'failed') | Default is pending |
| created_at | TIMESTAMP | Indexed with user_id |

### Predictions

Rows aren't edited after inserts.

| Column | Type | Note |
| --------------- | --------------- | --------------- |
| id | BIGINT UNSIGNED | PK |
| scan_id | BIGINT UNSIGNED | FK -> scans.id (Cascades on delete) |
| object_id | BIGINT UNSIGNED | FK -> objects.id (Restrict on delete) |
| model_version_id | BIGINT UNSIGNED | FK -> model_versions.id (Restrict on delete) |
| confidence | DECIMAL(5, 4) | From 0 to 1 |
| rank_position | SMALLINT UNSIGNED | Above or equal to 1. Unique per scan_id and model_version_id together. Each model ranks a scan's guesses. |
| created_at | TIMESTAMP | N/A |

Restrict on objects and model versions keeps the old predictions, can't delete a card or model if it's tied to a prediction.

### Feedback

| Column | Type | Note |
| --------------- | --------------- | --------------- |
| id | BIGINT UNSIGNED | PK |
| prediction_id | BIGINT UNSIGNED | FK -> predictions.id (Cascades on delete) |
| user_id | BIGINT UNSIGNED | FK -> users.id (Cascades on delete). One feedback per user per prediction |
| is_correct | BOOLEAN | N/A |
| corrected_object_id | BIGINT UNSIGNED | FK -> objects.id (Restrict on delete). Only allowed when is_correct is false. |
| comment | VARCHAR(1000) | Optional |
| review_status | ENUM('pending', 'approved', 'rejected') | Default 'pending' |
| reviewed_by | BIGINT UNSIGNED | FK -> users.id (Set to null on delete) |
| reviewed_at | TIMESTAMP | N/A |
| created_at | TIMESTAMP | Indexed with review_status |

## View

### Scan History

One row per scan for the history. If a scan was predicted by several models, only the newest top ranked prediction will appear. Scans without a prediction or feedback will still appear, but with NULL.

`SELECT * FROM scan_history WHERE user_id = 1 ORDER BY scanned_at DESC;`