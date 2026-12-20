# DriveStream

Aplicación nativa multiplataforma de streaming de películas y series (**Android**, **Windows** y **Linux**) respaldada por **Google Drive** (almacenamiento multimedia de solo lectura) y **Supabase** (autenticación, base de datos PostgreSQL con RLS y Edge Functions).

## Resumen de la arquitectura

- **Google Drive API v3**: almacena todos los archivos de video y subtítulos externos. Se accede mediante una Service Account de Google Cloud con permisos estrictos de **solo lectura (Lector)** sobre una única carpeta compartida.
- **Supabase**: gestiona el registro libre de usuarios, perfiles/roles, metadatos del catálogo (enriquecidos con TMDB), progreso de visualización ("Seguir viendo"), "Mi Lista" y dos Edge Functions:
  - `get-stream-session`: entrega tokens efímeros (1 hora, solo lectura) a usuarios activos para reproducir y descargar directamente desde los servidores de Google Drive.
  - `sync-drive-catalog`: escáner exclusivo para administradores que recorre `/Peliculas` y `/Series` en Google Drive y descarga carátulas, sinopsis y episodios en español desde TMDB.
- **Cliente Flutter (`app/`)**: aplicación nativa para Android (`.apk`), Windows (`.exe`) y Linux con reproductor `media_kit` (`libmpv`) para reproducción directa (MKV/MP4, múltiples audios y subtítulos) y descargas internas sin conexión.

---

## Paso 1: Configurar Google Cloud y Google Drive

1. Ingresa a [Google Cloud Console](https://console.cloud.google.com/) e inicia sesión con tu cuenta de Google.
2. Crea un proyecto nuevo gratuito (por ejemplo, `drivestream`).
3. En el menú lateral ve a **APIs y servicios -> Biblioteca**, busca **Google Drive API** y haz clic en **Habilitar**.
4. Ve a **IAM y administración -> Cuentas de servicio (Service Accounts)** y haz clic en **Crear cuenta de servicio**:
   - Nombre: `drivestream-reader` (no hace falta asignar roles de proyecto en los pasos opcionales).
   - Haz clic en **Listo**.
5. Abre la cuenta de servicio recién creada, entra a la pestaña **Claves (Keys)** -> **Agregar clave -> Crear clave nueva -> JSON**. Se descargará un archivo `.json` a tu equipo (guárdalo en un lugar seguro y nunca lo subas a Git).
6. Copia el correo de la Service Account (`client_email` dentro del JSON, termina en `@...iam.gserviceaccount.com`).
7. En tu **Google Drive**, crea una carpeta raíz (por ejemplo, `Mi_Catalogo_Streaming`) y dentro crea dos subcarpetas:
   - `Peliculas`
   - `Series`
8. Haz clic derecho sobre `Mi_Catalogo_Streaming` -> **Compartir**, pega el correo de la Service Account y asígnale el rol **Lector** (sin necesidad de notificar).
9. Abre la carpeta `Mi_Catalogo_Streaming` en el navegador y copia el **ID de la carpeta** desde la URL:
   - Ejemplo: en `https://drive.google.com/drive/folders/1AbCdEfGhIjKlMnOpQrStUvWxYz`, el ID es `1AbCdEfGhIjKlMnOpQrStUvWxYz`.

---

## Paso 2: Obtener una API Key gratuita de TMDB

1. Crea una cuenta gratuita en [themoviedb.org](https://www.themoviedb.org/).
2. Ve a **Configuración -> API** y solicita una clave de desarrollador (uso personal).
3. Copia la **Clave de API (v3 auth)**.

---

## Paso 3: Configurar Supabase (Base de datos y Edge Functions)

1. Crea una cuenta y un proyecto gratuito en [supabase.com](https://supabase.com/).
2. Una vez creado el proyecto, abre **SQL Editor** en el panel izquierdo, pega el contenido completo de [`supabase/migrations/20261213000000_initial_schema.sql`](supabase/migrations/20261213000000_initial_schema.sql) y haz clic en **Run**.
3. En **Project Settings -> API**, copia:
   - **Project URL** (`SUPABASE_URL`)
   - **Publishable / anon key** (`SUPABASE_ANON_KEY`)
4. Configura los secretos de las Edge Functions en **Project Settings -> Edge Functions -> Secrets** (o mediante Supabase CLI):
   - `GOOGLE_SERVICE_ACCOUNT_JSON`: el contenido completo en una sola línea del archivo `.json` descargado en el Paso 1.
   - `GOOGLE_DRIVE_ROOT_FOLDER_ID`: el ID de la carpeta `Mi_Catalogo_Streaming`.
   - `TMDB_API_KEY`: la clave de API v3 de TMDB.
5. Despliega las dos Edge Functions desde la carpeta raíz del proyecto con Supabase CLI:
   ```bash
   npx supabase login
   npx supabase link --project-ref TU_PROJECT_REF
   npx supabase functions deploy get-stream-session
   npx supabase functions deploy sync-drive-catalog
   ```
6. Registra tu usuario desde la aplicación (o desde **Authentication -> Users** en Supabase) y luego conviértelo en Administrador ejecutando esto en el **SQL Editor**:
   ```sql
   update public.profiles
   set role = 'admin'
   where email = 'tu-correo@ejemplo.com';
   ```

---

## Paso 4: Ejecutar y compilar la aplicación Flutter (`app/`)

Pasa tu `SUPABASE_URL` y `SUPABASE_ANON_KEY` mediante `--dart-define`:

### Escritorio en Linux
```bash
cd app
flutter run -d linux \
  --dart-define=SUPABASE_URL=https://TU-PROYECTO.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=TU_SUPABASE_ANON_KEY
```

### Android (`.apk` instalable)
```bash
cd app
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://TU-PROYECTO.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=TU_SUPABASE_ANON_KEY
```
Archivo generado: `app/build/app/outputs/flutter-apk/app-release.apk`

### Windows (`.exe` — ejecutar en una PC con Windows y Visual Studio C++ Desktop)
```bash
cd app
flutter build windows --release \
  --dart-define=SUPABASE_URL=https://TU-PROYECTO.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=TU_SUPABASE_ANON_KEY
```
Carpeta generada: `app/build/windows/x64/runner/Release/`

---

## Verificación local del backend

```bash
deno test supabase/functions/_shared/filename_parser_test.ts
deno check supabase/functions/get-stream-session/index.ts supabase/functions/sync-drive-catalog/index.ts
```
