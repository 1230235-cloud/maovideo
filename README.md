# DriveStream

Cross-platform native streaming app (Android, Windows, and Linux) backed by **Google Drive** (read-only media storage) and **Supabase** (Auth, PostgreSQL + RLS, and Edge Functions).

## Architecture Overview

- **Google Drive API v3**: Stores all movie, series, and external subtitle files. Accessed via a Google Cloud Service Account with strictly read-only (`Viewer`) permissions on a single shared media folder.
- **Supabase**: Handles open user registration, user profiles/roles, catalog metadata (enriched via TMDB), watch progress, watchlists, and two Edge Functions:
  - `get-stream-session`: Issues short-lived (1h) read-only Google Drive access tokens to active authenticated users so video streams directly from Google Drive to the native player.
  - `sync-drive-catalog`: Admin-only scanner that indexes `/Peliculas` and `/Series` from Google Drive and fetches Spanish metadata from TMDB.
- **Flutter Client (`app/`, Phase 3+)**: Native Android (`.apk`), Windows (`.exe`), and Linux app powered by `media_kit` (`libmpv`) for Direct Play and Netflix-style offline downloads.

## Phase 1 & 2 Setup (Cloud Backend)

### 1. Google Cloud & Google Drive
1. Create a free project in [Google Cloud Console](https://console.cloud.google.com/).
2. Enable **Google Drive API**.
3. Create a **Service Account** under *IAM & Admin -> Service Accounts*, and generate a **JSON key**.
4. In your Google Drive, create a root folder (e.g., `Mi_Catalogo_Streaming`) with two subfolders:
   - `Peliculas`
   - `Series`
5. Share `Mi_Catalogo_Streaming` with the Service Account email (`...@...iam.gserviceaccount.com`) as **Viewer (Lector)**.
6. Copy the root folder ID from its URL (`https://drive.google.com/drive/folders/<ROOT_FOLDER_ID>`).

### 2. TMDB API Key
1. Create a free account at [themoviedb.org](https://www.themoviedb.org/) and request an API Key (v3).

### 3. Supabase Database & Edge Functions
1. Create a free project at [supabase.com](https://supabase.com/).
2. Run [`supabase/migrations/20261213000000_initial_schema.sql`](supabase/migrations/20261213000000_initial_schema.sql) in the Supabase SQL Editor (or via `supabase db push`).
3. Configure Edge Function secrets in Supabase (`Project Settings -> Edge Functions -> Secrets` or via Supabase CLI):
   ```bash
   supabase secrets set \
     GOOGLE_SERVICE_ACCOUNT_JSON='{"type":"service_account",...}' \
     GOOGLE_DRIVE_ROOT_FOLDER_ID='your-root-folder-id' \
     TMDB_API_KEY='your-tmdb-api-key'
   ```
4. Deploy the Edge Functions:
   ```bash
   supabase functions deploy get-stream-session
   supabase functions deploy sync-drive-catalog
   ```
5. After registering your own user account in the app (or via Supabase Auth), promote yourself to administrator in the SQL Editor:
   ```sql
   update public.profiles
   set role = 'admin'
   where email = 'your-email@example.com';
   ```

## Local Verification (Backend)

```bash
deno test supabase/functions/_shared/filename_parser_test.ts
deno check supabase/functions/get-stream-session/index.ts supabase/functions/sync-drive-catalog/index.ts
```

## Running & Building the Flutter App (`app/`)

Pass your public Supabase URL and publishable/anon key via `--dart-define`:

### Linux Desktop
```bash
cd app
flutter run -d linux \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```

### Android Release APK (`.apk`)
```bash
cd app
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```
Output: `app/build/app/outputs/flutter-apk/app-release.apk`

### Windows Desktop (`.exe` — run on a Windows machine with Visual Studio C++ Desktop workload)
```bash
cd app
flutter build windows --release \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```
Output: `app/build/windows/x64/runner/Release/`

