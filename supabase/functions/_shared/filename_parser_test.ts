import {
  isSubtitleFile,
  isVideoFile,
  parseEpisodeNumbers,
  parseSeasonFolderNumber,
  parseSubtitleMetadata,
  parseTitleAndYear,
} from "./filename_parser.ts";

function assertEquals<T>(actual: T, expected: T, message?: string): void {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  if (a !== b) {
    throw new Error(`${message ?? "Assertion failed"}: expected ${b}, got ${a}`);
  }
}

Deno.test("parseTitleAndYear parses standard movie folder and release names", () => {
  assertEquals(parseTitleAndYear("Inception (2010).mkv"), {
    title: "Inception",
    year: 2010,
  });

  assertEquals(parseTitleAndYear("The.Matrix.1999.1080p.BluRay.x264.mp4"), {
    title: "The Matrix",
    year: 1999,
  });

  assertEquals(parseTitleAndYear("Dune Part Two (2024) [1080p Dual].mkv"), {
    title: "Dune Part Two",
    year: 2024,
  });

  assertEquals(parseTitleAndYear("Breaking Bad"), {
    title: "Breaking Bad",
    year: null,
  });
});

Deno.test("parseSeasonFolderNumber detects English, Spanish, and Specials", () => {
  assertEquals(parseSeasonFolderNumber("Season 01"), 1);
  assertEquals(parseSeasonFolderNumber("Temporada 2"), 2);
  assertEquals(parseSeasonFolderNumber("S03"), 3);
  assertEquals(parseSeasonFolderNumber("Especiales"), 0);
  assertEquals(parseSeasonFolderNumber("Extras"), null);
});

Deno.test("parseEpisodeNumbers detects SxxExx, 1x02, and fallback seasons", () => {
  assertEquals(parseEpisodeNumbers("Breaking Bad - S01E02.mkv"), {
    seasonNumber: 1,
    episodeNumber: 2,
  });

  assertEquals(parseEpisodeNumbers("Lost.2x14.720p.mp4"), {
    seasonNumber: 2,
    episodeNumber: 14,
  });

  assertEquals(parseEpisodeNumbers("05 - Finale.mkv", 3), {
    seasonNumber: 3,
    episodeNumber: 5,
  });

  assertEquals(parseEpisodeNumbers("Capitulo 07.mkv", 2), {
    seasonNumber: 2,
    episodeNumber: 7,
  });
});

Deno.test("file type and subtitle metadata helpers work accurately", () => {
  assertEquals(isVideoFile("movie.mkv"), true);
  assertEquals(isVideoFile("movie.es.srt"), false);
  assertEquals(isSubtitleFile("movie.es.srt"), true);

  assertEquals(parseSubtitleMetadata("Inception (2010).latino.srt"), {
    baseName: "inception (2010)",
    languageCode: "es-419",
    label: "Español (Latino)",
  });

  assertEquals(parseSubtitleMetadata("Inception (2010).srt"), {
    baseName: "inception (2010)",
    languageCode: "und",
    label: "Subtítulos",
  });
});
