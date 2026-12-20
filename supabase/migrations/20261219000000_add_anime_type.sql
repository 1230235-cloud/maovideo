-- Add 'anime' media type support for the /Animes Drive folder

alter table public.media_items
  drop constraint if exists media_items_type_check;

alter table public.media_items
  add constraint media_items_type_check
  check (type in ('movie', 'series', 'anime'));

alter table public.media_items
  drop constraint if exists media_items_drive_source_check;

alter table public.media_items
  add constraint media_items_drive_source_check
  check (
    (type = 'movie' and drive_file_id is not null) or
    (type = 'series' and drive_folder_id is not null) or
    (type = 'anime' and (drive_folder_id is not null or drive_file_id is not null))
  );
