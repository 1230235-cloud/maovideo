import { corsHeaders, jsonResponse } from "../_shared/cors.ts";
import { getGoogleDriveReadOnlyToken } from "../_shared/google_auth.ts";
import {
  authenticateRequest,
  getSupabaseEnv,
  postgrestRequest,
} from "../_shared/supabase_auth.ts";

interface StreamSessionRequest {
  mediaItemId?: string;
  episodeId?: string;
}

interface MediaRow {
  id: string;
  type: "movie" | "series";
  drive_file_id: string | null;
  file_size_bytes: number | null;
  mime_type: string | null;
}

interface EpisodeRow {
  id: string;
  drive_file_id: string;
  file_size_bytes: number | null;
  mime_type: string | null;
}

interface SubtitleRow {
  id: string;
  language_code: string;
  label: string;
  drive_file_id: string;
}

function buildDriveMediaUrl(fileId: string): string {
  return `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?alt=media`;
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
    const profile = await authenticateRequest(req, env);

    if (!profile) {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }

    if (!profile.is_active) {
      return jsonResponse({ error: "Account is disabled" }, 403);
    }

    const body = (await req.json()) as StreamSessionRequest;
    const { mediaItemId, episodeId } = body;

    if ((!mediaItemId && !episodeId) || (mediaItemId && episodeId)) {
      return jsonResponse(
        { error: "Provide exactly one of mediaItemId or episodeId." },
        400,
      );
    }

    let driveFileId: string | null = null;
    let fileSizeBytes: number | null = null;
    let mimeType: string | null = null;
    let subtitles: SubtitleRow[] = [];

    if (mediaItemId) {
      const items = await postgrestRequest<MediaRow[]>(
        env,
        `media_items?id=eq.${encodeURIComponent(mediaItemId)}&select=id,type,drive_file_id,file_size_bytes,mime_type&limit=1`,
      );
      const item = items[0];
      if (!item || item.type !== "movie" || !item.drive_file_id) {
        return jsonResponse({ error: "Movie not found" }, 404);
      }
      driveFileId = item.drive_file_id;
      fileSizeBytes = item.file_size_bytes;
      mimeType = item.mime_type;

      subtitles = await postgrestRequest<SubtitleRow[]>(
        env,
        `external_subtitles?media_item_id=eq.${encodeURIComponent(mediaItemId)}&select=id,language_code,label,drive_file_id`,
      );
    } else if (episodeId) {
      const episodes = await postgrestRequest<EpisodeRow[]>(
        env,
        `episodes?id=eq.${encodeURIComponent(episodeId)}&select=id,drive_file_id,file_size_bytes,mime_type&limit=1`,
      );
      const episode = episodes[0];
      if (!episode || !episode.drive_file_id) {
        return jsonResponse({ error: "Episode not found" }, 404);
      }
      driveFileId = episode.drive_file_id;
      fileSizeBytes = episode.file_size_bytes;
      mimeType = episode.mime_type;

      subtitles = await postgrestRequest<SubtitleRow[]>(
        env,
        `external_subtitles?episode_id=eq.${encodeURIComponent(episodeId)}&select=id,language_code,label,drive_file_id`,
      );
    }

    const token = await getGoogleDriveReadOnlyToken();

    return jsonResponse({
      driveFileId,
      streamUrl: buildDriveMediaUrl(driveFileId!),
      accessToken: token.accessToken,
      expiresAt: token.expiresAt,
      expiresInSeconds: token.expiresInSeconds,
      fileSizeBytes,
      mimeType,
      externalSubtitles: subtitles.map((sub) => ({
        id: sub.id,
        languageCode: sub.language_code,
        label: sub.label,
        downloadUrl: buildDriveMediaUrl(sub.drive_file_id),
      })),
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : "Internal server error";
    console.error("get-stream-session error:", message);
    return jsonResponse({ error: message }, 500);
  }
});
