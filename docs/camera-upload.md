# Camera upload to `POST /api/identify` (Story #15)

The Scan screen uploads the captured card photo to the Dart API
(`auth_server`), which checks the JWT, validates the image and returns a
structured identification result. The app then opens the Identification
Result screen (Story #9) with the photo and the result.

## Run it

1. Start the API (from the repo root). Use your own long random secret:

   ```bash
   JWT_SECRET=<long-random-secret> dart run auth_server/bin/server.dart
   ```

   It listens on port 8080 (set `PORT` to change it).

2. Run the app:

   ```bash
   flutter run
   ```

   On Android (a real phone or the emulator), forward the port first so the
   app's `localhost:8080` reaches the server on your computer. Run it again
   whenever the phone is re-plugged:

   ```bash
   adb reverse tcp:8080 tcp:8080
   flutter run
   ```

3. Tap **Start Scanning** (as a guest, or after logging in), take a photo and tap
   **Find Card**. The Result screen opens with your photo and the server's
   answer. Until the ML model is served, the server returns `unclassified`,
   which the app shows as **Unknown card, 0%**.

`IdentifyResult.toScanResult()` copies only the display fields (name and
confidence) into the Result screen's `ScanResult`; the server's id stays in
the API layer.

## API contract

`POST /api/identify` with a `multipart/form-data` body that has exactly one
field, `image`. `Authorization: Bearer <jwt>` is optional: guests scan
without it (Story #48), but a token that is sent must be valid. Guest
requests are limited to 10 a minute per IP address.

| Status | `error.code`             | When |
|--------|--------------------------|------|
| 200    | (none, `success: true`)  | Valid JPEG / PNG / WebP up to 5 MB |
| 400    | `INVALID_UPLOAD`, `IMAGE_REQUIRED` | Missing, extra or malformed parts |
| 401    | `AUTH_INVALID`           | An invalid or expired token, or a non-Bearer `Authorization` header |
| 413    | `FILE_TOO_LARGE`         | Image over 5 MB |
| 415    | `INVALID_FILE`, `UNSUPPORTED_MEDIA_TYPE` | Not an image (checked by its bytes), or not multipart |
| 429    | `RATE_LIMITED`           | A guest (no token) sent more than 10 scans in a minute |

The client's filename is ignored, so an upload cannot choose a path on the
server. With a database, a signed-in user's photo and result are saved and
`data.scanId` is the new scan's id; otherwise it is `null`. Guest photos are
only held in memory. See [Saving scans](database.md#saving-scans-story-55).

## Test it

```bash
flutter test test/ auth_server/test/identify_test.dart
```

- `test/identify_api_test.dart`: the app's upload client (multipart and
  token, client-side checks, error handling, response parsing, mapping to
  the Result screen).
- `auth_server/test/identify_test.dart`: the endpoint (auth, format, size,
  path traversal and the response shape).
