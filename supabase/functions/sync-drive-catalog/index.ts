import { corsHeaders, jsonResponse } from "../_shared/cors.ts";
import {
  isSubtitleFile,
  isVideoFile,
  parseEpisodeNumbers,
  parseSeasonFolderNumber,
  parseSubtitleMetadata,
  parseTitleAndYear,
  stripExtension,
} from "../_shared/filename_parser.ts";
import { getGoogleDriveReadOnlyToken } from "../_shared/google_auth.ts";
import {
  authenticateRequest,
  getSupabaseEnv,
  postgrestRequest,
  type SupabaseEnv,
} from "../_shared/supabase_auth.ts";

const DRIVE_FOLDER_MIME = "application/vnd.google-apps.folder";
const TMDB_BASE_URL = "https://api.themoviedb.org/3";
const TMDB_IMAGE_BASE = "https://image.tmdb.org/t/p";

interface DriveFile {
  id: string;
  name: string;
  mimeType: string;
  size?: string;
}

interface TmdbMovieDetail {
  id: number;
  title?: string;
  original_title?: string;
  overview?: string;
  release_date?: string;
  poster_path?: string | null;
  backdrop_path?: string | null;
  genres?: Array<{ id: number; name: string }>;
  vote_average?: number;
  runtime?: number;
}

interface TmdbSeriesDetail {
  id: number;
  name?: string;
  original_name?: string;
  overview?: string;
  first_air_date?: string;
  poster_path?: string | null;
  backdrop_path?: string | null;
  genres?: Array<{ id: number; name: string }>;
  vote_average?: number;
}

interface TmdbSeasonDetail {
  name?: string;
  overview?: string;
  poster_path?: string | null;
  episodes?: Array<{
    episode_number: number;
    name?: string;
    overview?: string;
    still_path?: string | null;
    runtime?: number | null;
  }>;
}

interface SyncRequestBody {
  action?: "sync" | "remap_tmdb" | "search_tmdb";
  mediaItemId?: string;
  tmdbId?: number;
  type?: "movie" | "series" | "anime";
  query?: string;
}

function tmdbImage(path: string | null | undefined, size: string): string | null {
  return path ? `${TMDB_IMAGE_BASE}/${size}${path}` : null;
}

async function listDriveChildren(
  accessToken: string,
  folderId: string,
): Promise<DriveFile[]> {
  const results: DriveFile[] = [];
  let pageToken: string | undefined;

  do {
    const q = `'${folderId}' in parents and trashed = false`;
    const params = new URLSearchParams({
      q,
      fields: "nextPageToken,files(id,name,mimeType,size)",
      pageSize: "200",
      supportsAllDrives: "true",
      includeItemsFromAllDrives: "true",
    });
    if (pageToken) {
      params.set("pageToken", pageToken);
    }

    const res = await fetch(
      `https://www.googleapis.com/drive/v3/files?${params.toString()}`,
      {
        headers: { Authorization: `Bearer ${accessToken}` },
      },
    );

    if (!res.ok) {
      const text = await res.text();
      throw new Error(`Google Drive list failed (${res.status}): ${text}`);
    }

    const data = (await res.json()) as {
      files?: DriveFile[];
      nextPageToken?: string;
    };
    if (data.files) {
      results.push(...data.files);
    }
    pageToken = data.nextPageToken;
  } while (pageToken);

  return results;
}

async function tmdbFetch<T>(
  tmdbApiKey: string,
  path: string,
  params: Record<string, string> = {},
): Promise<T | null> {
  const searchParams = new URLSearchParams({
    api_key: tmdbApiKey,
    language: "es-MX",
    ...params,
  });

  const res = await fetch(`${TMDB_BASE_URL}${path}?${searchParams.toString()}`);
  if (!res.ok) {
    return null;
  }
  return (await res.json()) as T;
}

async function searchTmdbMovie(
  tmdbApiKey: string,
  title: string,
  year: number | null,
): Promise<TmdbMovieDetail | null> {
  const params: Record<string, string> = { query: title };
  if (year) params.year = String(year);

  const search = await tmdbFetch<{ results?: Array<{ id: number }> }>(
    tmdbApiKey,
    "/search/movie",
    params,
  );
  const first = search?.results?.[0];
  if (!first) return null;

  return await tmdbFetch<TmdbMovieDetail>(tmdbApiKey, `/movie/${first.id}`);
}

async function searchTmdbSeries(
  tmdbApiKey: string,
  title: string,
  year: number | null,
): Promise<TmdbSeriesDetail | null> {
  const params: Record<string, string> = { query: title };
  if (year) params.first_air_date_year = String(year);

  const search = await tmdbFetch<{ results?: Array<{ id: number }> }>(
    tmdbApiKey,
    "/search/tv",
    params,
  );
  const first = search?.results?.[0];
  if (!first) return null;

  return await tmdbFetch<TmdbSeriesDetail>(tmdbApiKey, `/tv/${first.id}`);
}

async function upsertSubtitlesForTarget(
  env: SupabaseEnv,
  subtitles: DriveFile[],
  videoBaseName: string,
  target: { mediaItemId?: string; episodeId?: string },
): Promise<void> {
  for (const sub of subtitles) {
    const parsed = parseSubtitleMetadata(sub.name);
    const matchesVideo = parsed.baseName === videoBaseName ||
      subtitles.length === 1;
    if (!matchesVideo) continue;

    await postgrestRequest(
      env,
      "external_subtitles?on_conflict=drive_file_id",
      {
        method: "POST",
        prefer: "resolution=merge-duplicates",
        body: {
          media_item_id: target.mediaItemId ?? null,
          episode_id: target.episodeId ?? null,
          language_code: parsed.languageCode,
          label: parsed.label,
          drive_file_id: sub.id,
        },
      },
    );
  }
}

async function syncMovieFile(
  env: SupabaseEnv,
  tmdbApiKey: string,
  videoFile: DriveFile,
  displaySourceName: string,
  siblingSubtitles: DriveFile[],
): Promise<{ status: "created" | "updated" | "skipped"; title: string }> {
  const existing = await postgrestRequest<
    Array<{ id: string; metadata_locked: boolean; title: string }>
  >(
    env,
    `media_items?drive_file_id=eq.${encodeURIComponent(videoFile.id)}&select=id,metadata_locked,title&limit=1`,
  );

  const existingRow = existing[0];
  const fileSizeBytes = videoFile.size ? Number.parseInt(videoFile.size, 10) : null;

  if (existingRow?.metadata_locked) {
    await postgrestRequest(
      env,
      `media_items?id=eq.${encodeURIComponent(existingRow.id)}`,
      {
        method: "PATCH",
        body: {
          file_size_bytes: fileSizeBytes,
          mime_type: videoFile.mimeType,
        },
      },
    );
    await upsertSubtitlesForTarget(
      env,
      siblingSubtitles,
      stripExtension(videoFile.name).toLowerCase(),
      { mediaItemId: existingRow.id },
    );
    return { status: "skipped", title: existingRow.title };
  }

  const parsed = parseTitleAndYear(displaySourceName);
  const tmdb = await searchTmdbMovie(tmdbApiKey, parsed.title, parsed.year);

  const releaseYear = tmdb?.release_date
    ? Number.parseInt(tmdb.release_date.slice(0, 4), 10)
    : parsed.year;

  const payload = {
    type: "movie",
    tmdb_id: tmdb?.id ?? null,
    title: tmdb?.title || parsed.title,
    original_title: tmdb?.original_title ?? null,
    overview: tmdb?.overview ?? "",
    release_year: Number.isNaN(releaseYear) ? null : releaseYear,
    poster_url: tmdbImage(tmdb?.poster_path, "w500"),
    backdrop_url: tmdbImage(tmdb?.backdrop_path, "w1280"),
    genres: tmdb?.genres?.map((g) => g.name) ?? [],
    rating: tmdb?.vote_average ? Number(tmdb.vote_average.toFixed(1)) : null,
    drive_file_id: videoFile.id,
    file_size_bytes: fileSizeBytes,
    duration_seconds: tmdb?.runtime ? tmdb.runtime * 60 : null,
    mime_type: videoFile.mimeType,
  };

  const saved = await postgrestRequest<Array<{ id: string; title: string }>>(
    env,
    "media_items?on_conflict=drive_file_id&select=id,title",
    {
      method: "POST",
      prefer: "resolution=merge-duplicates,return=representation",
      body: payload,
    },
  );

  const mediaItemId = saved[0]?.id;
  if (mediaItemId) {
    await upsertSubtitlesForTarget(
      env,
      siblingSubtitles,
      stripExtension(videoFile.name).toLowerCase(),
      { mediaItemId },
    );
  }

  return {
    status: existingRow ? "updated" : "created",
    title: payload.title,
  };
}

async function syncSeriesFolder(
  env: SupabaseEnv,
  accessToken: string,
  tmdbApiKey: string,
  seriesFolder: DriveFile,
  mediaType: "series" | "anime" = "series",
): Promise<{ title: string; episodesSynced: number }> {
  const existing = await postgrestRequest<
    Array<{ id: string; tmdb_id: number | null; metadata_locked: boolean; title: string }>
  >(
    env,
    `media_items?drive_folder_id=eq.${encodeURIComponent(seriesFolder.id)}&select=id,tmdb_id,metadata_locked,title&limit=1`,
  );

  const existingRow = existing[0];
  let mediaItemId = existingRow?.id;
  let tmdbId = existingRow?.tmdb_id ?? null;
  let seriesTitle = existingRow?.title ?? seriesFolder.name;

  if (!existingRow || !existingRow.metadata_locked) {
    const parsed = parseTitleAndYear(seriesFolder.name);
    const tmdb = await searchTmdbSeries(tmdbApiKey, parsed.title, parsed.year);
    const releaseYear = tmdb?.first_air_date
      ? Number.parseInt(tmdb.first_air_date.slice(0, 4), 10)
      : parsed.year;

    tmdbId = tmdb?.id ?? tmdbId;
    seriesTitle = tmdb?.name || parsed.title;

    const saved = await postgrestRequest<Array<{ id: string }>>(
      env,
      "media_items?on_conflict=drive_folder_id&select=id",
      {
        method: "POST",
        prefer: "resolution=merge-duplicates,return=representation",
        body: {
          type: mediaType,
          tmdb_id: tmdbId,
          title: seriesTitle,
          original_title: tmdb?.original_name ?? null,
          overview: tmdb?.overview ?? "",
          release_year: Number.isNaN(releaseYear) ? null : releaseYear,
          poster_url: tmdbImage(tmdb?.poster_path, "w500"),
          backdrop_url: tmdbImage(tmdb?.backdrop_path, "w1280"),
          genres: tmdb?.genres?.map((g) => g.name) ?? [],
          rating: tmdb?.vote_average ? Number(tmdb.vote_average.toFixed(1)) : null,
          drive_folder_id: seriesFolder.id,
        },
      },
    );
    mediaItemId = saved[0]?.id;
  }

  if (!mediaItemId) {
    return { title: seriesTitle, episodesSynced: 0 };
  }

  const children = await listDriveChildren(accessToken, seriesFolder.id);
  const seasonFolders = children.filter((c) => c.mimeType === DRIVE_FOLDER_MIME);
  const rootVideos = children.filter((c) => isVideoFile(c.name, c.mimeType));
  const rootSubs = children.filter((c) => isSubtitleFile(c.name));

  let episodesSynced = 0;

  // Group files by season number
  const seasonBuckets = new Map<
    number,
    { folderId: string | null; videos: DriveFile[]; subs: DriveFile[] }
  >();

  for (const folder of seasonFolders) {
    const seasonNum = parseSeasonFolderNumber(folder.name);
    if (seasonNum === null) continue;
    const seasonChildren = await listDriveChildren(accessToken, folder.id);
    const videos = seasonChildren.filter((c) => isVideoFile(c.name, c.mimeType));
    const subs = seasonChildren.filter((c) => isSubtitleFile(c.name));
    seasonBuckets.set(seasonNum, { folderId: folder.id, videos, subs });
  }

  // Also handle flat episode files placed directly in the series folder
  for (const video of rootVideos) {
    const ep = parseEpisodeNumbers(video.name, 1);
    const seasonNum = ep.seasonNumber ?? 1;
    const bucket = seasonBuckets.get(seasonNum) ?? {
      folderId: null,
      videos: [],
      subs: rootSubs,
    };
    bucket.videos.push(video);
    seasonBuckets.set(seasonNum, bucket);
  }

  for (const [seasonNumber, bucket] of seasonBuckets.entries()) {
    const tmdbSeason = tmdbId
      ? await tmdbFetch<TmdbSeasonDetail>(
        tmdbApiKey,
        `/tv/${tmdbId}/season/${seasonNumber}`,
      )
      : null;

    const savedSeasons = await postgrestRequest<Array<{ id: string }>>(
      env,
      "seasons?on_conflict=media_item_id,season_number&select=id",
      {
        method: "POST",
        prefer: "resolution=merge-duplicates,return=representation",
        body: {
          media_item_id: mediaItemId,
          season_number: seasonNumber,
          title: tmdbSeason?.name || `Temporada ${seasonNumber}`,
          overview: tmdbSeason?.overview ?? "",
          poster_url: tmdbImage(tmdbSeason?.poster_path, "w500"),
          drive_folder_id: bucket.folderId,
        },
      },
    );

    const seasonId = savedSeasons[0]?.id;
    if (!seasonId) continue;

    for (const video of bucket.videos) {
      const parsedEp = parseEpisodeNumbers(video.name, seasonNumber);
      if (parsedEp.episodeNumber === null) continue;

      const tmdbEp = tmdbSeason?.episodes?.find(
        (e) => e.episode_number === parsedEp.episodeNumber,
      );

      const savedEpisodes = await postgrestRequest<Array<{ id: string }>>(
        env,
        "episodes?on_conflict=drive_file_id&select=id",
        {
          method: "POST",
          prefer: "resolution=merge-duplicates,return=representation",
          body: {
            season_id: seasonId,
            episode_number: parsedEp.episodeNumber,
            title: tmdbEp?.name || `Episodio ${parsedEp.episodeNumber}`,
            overview: tmdbEp?.overview ?? "",
            still_url: tmdbImage(tmdbEp?.still_path, "w500"),
            drive_file_id: video.id,
            file_size_bytes: video.size ? Number.parseInt(video.size, 10) : null,
            duration_seconds: tmdbEp?.runtime ? tmdbEp.runtime * 60 : null,
            mime_type: video.mimeType,
          },
        },
      );

      const episodeId = savedEpisodes[0]?.id;
      if (episodeId) {
        episodesSynced++;
        await upsertSubtitlesForTarget(
          env,
          bucket.subs,
          stripExtension(video.name).toLowerCase(),
          { episodeId },
        );
      }
    }
  }

  return { title: seriesTitle, episodesSynced };
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    const env = getSupabaseEnv();

    let body: SyncRequestBody = {};
    try {
      body = (await req.json()) as SyncRequestBody;
    } catch {
      body = { action: "sync" };
    }

    const action = body.action ?? "sync";

    const expectedCronSecret = Deno.env.get("CRON_SYNC_SECRET");
    const providedCronSecret = req.headers.get("x-cron-secret");
    const isAuthorizedCron = Boolean(
      expectedCronSecret &&
        providedCronSecret &&
        providedCronSecret === expectedCronSecret &&
        action === "sync",
    );

    if (!isAuthorizedCron) {
      const profile = await authenticateRequest(req, env);

      if (!profile) {
        return jsonResponse({ error: "Unauthorized" }, 401);
      }

      if (profile.role !== "admin" || !profile.is_active) {
        return jsonResponse({ error: "Administrator privileges required" }, 403);
      }
    }

    const tmdbApiKey = Deno.env.get("TMDB_API_KEY");
    if (!tmdbApiKey) {
      return jsonResponse({ error: "Missing TMDB_API_KEY secret" }, 500);
    }

    // Admin helper: search TMDB from the app without exposing TMDB_API_KEY to clients
    if (action === "search_tmdb") {
      if (!body.query || !body.type) {
        return jsonResponse({ error: "query and type are required" }, 400);
      }
      const endpoint = body.type === "movie" ? "/search/movie" : "/search/tv";
      const data = await tmdbFetch<{
        results?: Array<{
          id: number;
          title?: string;
          name?: string;
          release_date?: string;
          first_air_date?: string;
          poster_path?: string | null;
          overview?: string;
        }>;
      }>(tmdbApiKey, endpoint, { query: body.query });

      return jsonResponse({
        results: (data?.results ?? []).slice(0, 10).map((r) => ({
          tmdbId: r.id,
          title: r.title ?? r.name ?? "",
          year: (r.release_date ?? r.first_air_date ?? "").slice(0, 4) || null,
          posterUrl: tmdbImage(r.poster_path, "w342"),
          overview: r.overview ?? "",
        })),
      });
    }

    // Admin helper: lock a media item to a specific TMDB ID
    if (action === "remap_tmdb") {
      if (!body.mediaItemId || !body.tmdbId || !body.type) {
        return jsonResponse(
          { error: "mediaItemId, tmdbId, and type are required" },
          400,
        );
      }

      if (body.type === "movie") {
        const tmdb = await tmdbFetch<TmdbMovieDetail>(
          tmdbApiKey,
          `/movie/${body.tmdbId}`,
        );
        if (!tmdb) {
          return jsonResponse({ error: "TMDB movie not found" }, 404);
        }
        const releaseYear = tmdb.release_date
          ? Number.parseInt(tmdb.release_date.slice(0, 4), 10)
          : null;

        await postgrestRequest(
          env,
          `media_items?id=eq.${encodeURIComponent(body.mediaItemId)}`,
          {
            method: "PATCH",
            body: {
              tmdb_id: tmdb.id,
              metadata_locked: true,
              title: tmdb.title ?? "",
              original_title: tmdb.original_title ?? null,
              overview: tmdb.overview ?? "",
              release_year: releaseYear && !Number.isNaN(releaseYear) ? releaseYear : null,
              poster_url: tmdbImage(tmdb.poster_path, "w500"),
              backdrop_url: tmdbImage(tmdb.backdrop_path, "w1280"),
              genres: tmdb.genres?.map((g) => g.name) ?? [],
              rating: tmdb.vote_average ? Number(tmdb.vote_average.toFixed(1)) : null,
              duration_seconds: tmdb.runtime ? tmdb.runtime * 60 : null,
            },
          },
        );
      } else {
        const tmdb = await tmdbFetch<TmdbSeriesDetail>(
          tmdbApiKey,
          `/tv/${body.tmdbId}`,
        );
        if (!tmdb) {
          return jsonResponse({ error: "TMDB series not found" }, 404);
        }
        const releaseYear = tmdb.first_air_date
          ? Number.parseInt(tmdb.first_air_date.slice(0, 4), 10)
          : null;

        await postgrestRequest(
          env,
          `media_items?id=eq.${encodeURIComponent(body.mediaItemId)}`,
          {
            method: "PATCH",
            body: {
              tmdb_id: tmdb.id,
              metadata_locked: true,
              title: tmdb.name ?? "",
              original_title: tmdb.original_name ?? null,
              overview: tmdb.overview ?? "",
              release_year: releaseYear && !Number.isNaN(releaseYear) ? releaseYear : null,
              poster_url: tmdbImage(tmdb.poster_path, "w500"),
              backdrop_url: tmdbImage(tmdb.backdrop_path, "w1280"),
              genres: tmdb.genres?.map((g) => g.name) ?? [],
              rating: tmdb.vote_average ? Number(tmdb.vote_average.toFixed(1)) : null,
            },
          },
        );
      }

      return jsonResponse({ ok: true });
    }

    // Default action: Full Drive catalog sync
    const rootFolderId = Deno.env.get("GOOGLE_DRIVE_ROOT_FOLDER_ID");
    if (!rootFolderId) {
      return jsonResponse(
        { error: "Missing GOOGLE_DRIVE_ROOT_FOLDER_ID secret" },
        500,
      );
    }

    const { accessToken } = await getGoogleDriveReadOnlyToken();
    const rootChildren = await listDriveChildren(accessToken, rootFolderId);

    const moviesFolder = rootChildren.find(
      (f) =>
        f.mimeType === DRIVE_FOLDER_MIME &&
        ["peliculas", "películas", "movies"].includes(f.name.trim().toLowerCase()),
    );
    const seriesFolder = rootChildren.find(
      (f) =>
        f.mimeType === DRIVE_FOLDER_MIME &&
        ["series", "tv", "shows"].includes(f.name.trim().toLowerCase()),
    );
    const animeFolder = rootChildren.find(
      (f) =>
        f.mimeType === DRIVE_FOLDER_MIME &&
        ["animes", "anime"].includes(f.name.trim().toLowerCase()),
    );

    const summary = {
      moviesSynced: 0,
      seriesSynced: 0,
      animesSynced: 0,
      episodesSynced: 0,
      errors: [] as string[],
    };

    if (moviesFolder) {
      const movieEntries = await listDriveChildren(accessToken, moviesFolder.id);
      const flatSubs = movieEntries.filter((e) => isSubtitleFile(e.name));

      for (const entry of movieEntries) {
        try {
          if (entry.mimeType === DRIVE_FOLDER_MIME) {
            const subEntries = await listDriveChildren(accessToken, entry.id);
            const videos = subEntries.filter((f) => isVideoFile(f.name, f.mimeType));
            const subs = subEntries.filter((f) => isSubtitleFile(f.name));
            if (videos[0]) {
              await syncMovieFile(env, tmdbApiKey, videos[0], entry.name, subs);
              summary.moviesSynced++;
            }
          } else if (isVideoFile(entry.name, entry.mimeType)) {
            await syncMovieFile(env, tmdbApiKey, entry, entry.name, flatSubs);
            summary.moviesSynced++;
          }
        } catch (err) {
          summary.errors.push(
            `Movie "${entry.name}": ${err instanceof Error ? err.message : String(err)}`,
          );
        }
      }
    }

    if (seriesFolder) {
      const showFolders = (await listDriveChildren(accessToken, seriesFolder.id))
        .filter((f) => f.mimeType === DRIVE_FOLDER_MIME);

      for (const show of showFolders) {
        try {
          const res = await syncSeriesFolder(env, accessToken, tmdbApiKey, show, "series");
          summary.seriesSynced++;
          summary.episodesSynced += res.episodesSynced;
        } catch (err) {
          summary.errors.push(
            `Series "${show.name}": ${err instanceof Error ? err.message : String(err)}`,
          );
        }
      }
    }

    if (animeFolder) {
      const animeFolders = (await listDriveChildren(accessToken, animeFolder.id))
        .filter((f) => f.mimeType === DRIVE_FOLDER_MIME);

      for (const anime of animeFolders) {
        try {
          const res = await syncSeriesFolder(env, accessToken, tmdbApiKey, anime, "anime");
          summary.animesSynced++;
          summary.episodesSynced += res.episodesSynced;
        } catch (err) {
          summary.errors.push(
            `Anime "${anime.name}": ${err instanceof Error ? err.message : String(err)}`,
          );
        }
      }
    }

    return jsonResponse({ ok: true, summary });
  } catch (err) {
    const message = err instanceof Error ? err.message : "Internal server error";
    console.error("sync-drive-catalog error:", message);
    return jsonResponse({ error: message }, 500);
  }
});
