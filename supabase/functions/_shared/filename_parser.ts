const VIDEO_EXTENSIONS = new Set([
  ".mkv",
  ".mp4",
  ".m4v",
  ".webm",
  ".avi",
  ".mov",
  ".ts",
]);

const SUBTITLE_EXTENSIONS = new Set([
  ".srt",
  ".vtt",
  ".ass",
  ".ssa",
]);

const LANGUAGE_LABELS: Record<string, { code: string; label: string }> = {
  es: { code: "es", label: "Español" },
  spa: { code: "es", label: "Español" },
  esp: { code: "es", label: "Español" },
  lat: { code: "es-419", label: "Español (Latino)" },
  latino: { code: "es-419", label: "Español (Latino)" },
  en: { code: "en", label: "Inglés" },
  eng: { code: "en", label: "Inglés" },
  pt: { code: "pt", label: "Portugués" },
  por: { code: "pt", label: "Portugués" },
  fr: { code: "fr", label: "Francés" },
  ja: { code: "ja", label: "Japonés" },
  jpn: { code: "ja", label: "Japonés" },
};

const RELEASE_NOISE_REGEX =
  /\b(2160p|1080p|720p|480p|4k|uhd|hdr|hdr10|dv|bluray|blu-ray|bdrip|brrip|web-dl|webdl|webrip|hdrip|dvdrip|remux|x264|x265|h264|h265|hevc|av1|aac|ac3|eac3|dts|atmos|truehd|dual|latino|castellano|multi|sub|subs|subtitulado|10bit)\b/gi;

export interface ParsedTitle {
  title: string;
  year: number | null;
}

export interface ParsedEpisode {
  seasonNumber: number | null;
  episodeNumber: number | null;
}

export interface ParsedSubtitle {
  baseName: string;
  languageCode: string;
  label: string;
}

export function getFileExtension(filename: string): string {
  const dotIndex = filename.lastIndexOf(".");
  if (dotIndex <= 0) return "";
  return filename.slice(dotIndex).toLowerCase();
}

export function stripExtension(filename: string): string {
  const dotIndex = filename.lastIndexOf(".");
  if (dotIndex <= 0) return filename;
  return filename.slice(0, dotIndex);
}

export function isVideoFile(filename: string, mimeType?: string): boolean {
  if (VIDEO_EXTENSIONS.has(getFileExtension(filename))) return true;
  if (mimeType && mimeType.startsWith("video/")) return true;
  return false;
}

export function isSubtitleFile(filename: string): boolean {
  return SUBTITLE_EXTENSIONS.has(getFileExtension(filename));
}

export function parseTitleAndYear(rawName: string): ParsedTitle {
  let cleaned = stripExtension(rawName).trim();

  // Extract year from parentheses or brackets first: "Inception (2010)" or "Inception [2010]"
  let year: number | null = null;
  const bracketYearMatch = cleaned.match(/[\(\[]\s*((?:19|20)\d{2})\s*[\)\]]/);
  if (bracketYearMatch) {
    year = Number.parseInt(bracketYearMatch[1], 10);
    cleaned = cleaned.replace(bracketYearMatch[0], " ");
  }

  // Replace dots and underscores with spaces
  cleaned = cleaned.replace(/[._]+/g, " ");

  // Remove bracketed release tags like [1080p] or [Dual Audio]
  cleaned = cleaned.replace(/\[[^\]]*\]/g, " ");

  // If no year yet, check standalone 4-digit year followed by noise or end of string
  if (year === null) {
    const standaloneYear = cleaned.match(/\b((?:19|20)\d{2})\b/);
    if (standaloneYear && standaloneYear.index !== undefined && standaloneYear.index > 0) {
      year = Number.parseInt(standaloneYear[1], 10);
      cleaned = cleaned.slice(0, standaloneYear.index);
    }
  }

  // Strip common quality/codec release tokens
  cleaned = cleaned.replace(RELEASE_NOISE_REGEX, " ");
  cleaned = cleaned.replace(/\s*-\s*$/, "");
  cleaned = cleaned.replace(/\s+/g, " ").trim();

  return {
    title: cleaned || stripExtension(rawName).trim(),
    year,
  };
}

export function parseSeasonFolderNumber(folderName: string): number | null {
  const normalized = folderName.trim().toLowerCase();

  if (normalized === "specials" || normalized === "especiales") {
    return 0;
  }

  const explicitMatch = normalized.match(
    /(?:season|temporada|temp|t|s)\s*0*(\d{1,2})\b/,
  );
  if (explicitMatch) {
    return Number.parseInt(explicitMatch[1], 10);
  }

  const numberOnly = normalized.match(/^0*(\d{1,2})$/);
  if (numberOnly) {
    return Number.parseInt(numberOnly[1], 10);
  }

  return null;
}

export function parseEpisodeNumbers(
  filename: string,
  fallbackSeasonNumber: number | null = null,
): ParsedEpisode {
  const base = stripExtension(filename);

  // S01E02 / s1e2 / S01.E02
  const sxe = base.match(/\bS0*(\d{1,2})[\s._-]*E0*(\d{1,3})\b/i);
  if (sxe) {
    return {
      seasonNumber: Number.parseInt(sxe[1], 10),
      episodeNumber: Number.parseInt(sxe[2], 10),
    };
  }

  // 1x02 / 01x02
  const xFormat = base.match(/\b0*(\d{1,2})x0*(\d{1,3})\b/i);
  if (xFormat) {
    return {
      seasonNumber: Number.parseInt(xFormat[1], 10),
      episodeNumber: Number.parseInt(xFormat[2], 10),
    };
  }

  // Episode 04 / Cap 4 / Episodio 04 / E04
  const epOnly = base.match(/\b(?:episode|episodio|cap|capitulo|ep|e)[\s._-]*0*(\d{1,3})\b/i);
  if (epOnly) {
    return {
      seasonNumber: fallbackSeasonNumber ?? 1,
      episodeNumber: Number.parseInt(epOnly[1], 10),
    };
  }

  // Leading episode number like "01 - Pilot"
  const leadingNum = base.match(/^0*(\d{1,3})[\s._-]+/);
  if (leadingNum) {
    return {
      seasonNumber: fallbackSeasonNumber ?? 1,
      episodeNumber: Number.parseInt(leadingNum[1], 10),
    };
  }

  return {
    seasonNumber: fallbackSeasonNumber,
    episodeNumber: null,
  };
}

export function parseSubtitleMetadata(filename: string): ParsedSubtitle {
  const withoutExt = stripExtension(filename);
  const parts = withoutExt.split(".");

  if (parts.length >= 2) {
    const candidate = parts[parts.length - 1].toLowerCase().trim();
    const mapped = LANGUAGE_LABELS[candidate];
    if (mapped) {
      return {
        baseName: parts.slice(0, -1).join(".").toLowerCase(),
        languageCode: mapped.code,
        label: mapped.label,
      };
    }
  }

  return {
    baseName: withoutExt.toLowerCase(),
    languageCode: "und",
    label: "Subtítulos",
  };
}
