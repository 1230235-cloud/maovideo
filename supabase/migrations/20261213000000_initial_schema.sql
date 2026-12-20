-- DriveStream Initial Database Schema, Security Helpers, Triggers, and RLS Policies

create extension if not exists "pgcrypto";

-- ============================================================================
-- 1. TABLES
-- ============================================================================

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text,
  display_name text not null default '',
  avatar_url text,
  role text not null default 'user' check (role in ('user', 'admin')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.media_items (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('movie', 'series')),
  tmdb_id integer,
  metadata_locked boolean not null default false,
  title text not null,
  original_title text,
  overview text not null default '',
  release_year integer,
  poster_url text,
  backdrop_url text,
  genres text[] not null default '{}',
  rating numeric(3, 1),
  drive_file_id text unique,
  drive_folder_id text unique,
  file_size_bytes bigint,
  duration_seconds integer,
  mime_type text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint media_items_drive_source_check check (
    (type = 'movie' and drive_file_id is not null) or
    (type = 'series' and drive_folder_id is not null)
  )
);

create table public.seasons (
  id uuid primary key default gen_random_uuid(),
  media_item_id uuid not null references public.media_items (id) on delete cascade,
  season_number integer not null check (season_number >= 0),
  title text not null default '',
  overview text not null default '',
  poster_url text,
  drive_folder_id text unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (media_item_id, season_number)
);

create table public.episodes (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references public.seasons (id) on delete cascade,
  episode_number integer not null check (episode_number >= 0),
  title text not null default '',
  overview text not null default '',
  still_url text,
  drive_file_id text not null unique,
  file_size_bytes bigint,
  duration_seconds integer,
  mime_type text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (season_id, episode_number)
);

create table public.external_subtitles (
  id uuid primary key default gen_random_uuid(),
  media_item_id uuid references public.media_items (id) on delete cascade,
  episode_id uuid references public.episodes (id) on delete cascade,
  language_code text not null default 'und',
  label text not null,
  drive_file_id text not null unique,
  created_at timestamptz not null default now(),
  constraint external_subtitles_target_check check (
    (media_item_id is not null and episode_id is null) or
    (media_item_id is null and episode_id is not null)
  )
);

create table public.watch_progress (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  media_item_id uuid not null references public.media_items (id) on delete cascade,
  episode_id uuid references public.episodes (id) on delete cascade,
  position_seconds integer not null default 0 check (position_seconds >= 0),
  duration_seconds integer not null default 0 check (duration_seconds >= 0),
  is_completed boolean not null default false,
  updated_at timestamptz not null default now()
);

create table public.watchlist (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  media_item_id uuid not null references public.media_items (id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (user_id, media_item_id)
);

-- ============================================================================
-- 2. INDEXES
-- ============================================================================

create index idx_media_items_type on public.media_items (type);
create index idx_media_items_genres on public.media_items using gin (genres);
create index idx_media_items_title_lower on public.media_items (lower(title));
create index idx_seasons_media_item on public.seasons (media_item_id, season_number);
create index idx_episodes_season on public.episodes (season_id, episode_number);
create index idx_watch_progress_user_recent on public.watch_progress (user_id, updated_at desc);
create index idx_watchlist_user_recent on public.watchlist (user_id, created_at desc);

-- Partial unique indexes allow clean UPSERT for both movies and episodes
create unique index uq_watch_progress_user_movie
  on public.watch_progress (user_id, media_item_id)
  where episode_id is null;

create unique index uq_watch_progress_user_episode
  on public.watch_progress (user_id, episode_id)
  where episode_id is not null;

-- ============================================================================
-- 3. SECURITY HELPERS & TRIGGERS
-- ============================================================================

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger trg_profiles_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

create trigger trg_media_items_updated_at
  before update on public.media_items
  for each row execute function public.set_updated_at();

create trigger trg_seasons_updated_at
  before update on public.seasons
  for each row execute function public.set_updated_at();

create trigger trg_episodes_updated_at
  before update on public.episodes
  for each row execute function public.set_updated_at();

create or replace function public.is_active_user()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and is_active = true
  );
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and role = 'admin'
      and is_active = true
  );
$$;

-- Automatically create a profile row when a new user registers via Supabase Auth
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  default_name text;
begin
  default_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
    split_part(coalesce(new.email, 'usuario'), '@', 1)
  );

  insert into public.profiles (id, email, display_name, role, is_active)
  values (new.id, new.email, default_name, 'user', true)
  on conflict (id) do nothing;

  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Prevent regular users from escalating their own role or reactivating themselves
create or replace function public.prevent_profile_privilege_escalation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() = 'authenticated' and not public.is_admin() then
    if new.role is distinct from old.role then
      raise exception 'Only administrators can change user roles.';
    end if;
    if new.is_active is distinct from old.is_active then
      raise exception 'Only administrators can change account status.';
    end if;
  end if;
  return new;
end;
$$;

create trigger trg_profiles_prevent_escalation
  before update on public.profiles
  for each row execute function public.prevent_profile_privilege_escalation();

-- ============================================================================
-- 4. ROW LEVEL SECURITY (RLS)
-- ============================================================================

alter table public.profiles enable row level security;
alter table public.media_items enable row level security;
alter table public.seasons enable row level security;
alter table public.episodes enable row level security;
alter table public.external_subtitles enable row level security;
alter table public.watch_progress enable row level security;
alter table public.watchlist enable row level security;

-- PROFILES
create policy "Users can view their own profile"
  on public.profiles for select
  using (auth.uid() = id or public.is_admin());

create policy "Users can update their own profile"
  on public.profiles for update
  using (auth.uid() = id or public.is_admin())
  with check (auth.uid() = id or public.is_admin());

-- MEDIA ITEMS
create policy "Active users can view media items"
  on public.media_items for select
  using (public.is_active_user());

create policy "Admins can manage media items"
  on public.media_items for all
  using (public.is_admin())
  with check (public.is_admin());

-- SEASONS
create policy "Active users can view seasons"
  on public.seasons for select
  using (public.is_active_user());

create policy "Admins can manage seasons"
  on public.seasons for all
  using (public.is_admin())
  with check (public.is_admin());

-- EPISODES
create policy "Active users can view episodes"
  on public.episodes for select
  using (public.is_active_user());

create policy "Admins can manage episodes"
  on public.episodes for all
  using (public.is_admin())
  with check (public.is_admin());

-- EXTERNAL SUBTITLES
create policy "Active users can view external subtitles"
  on public.external_subtitles for select
  using (public.is_active_user());

create policy "Admins can manage external subtitles"
  on public.external_subtitles for all
  using (public.is_admin())
  with check (public.is_admin());

-- WATCH PROGRESS
create policy "Active users can manage their own watch progress"
  on public.watch_progress for all
  using (auth.uid() = user_id and public.is_active_user())
  with check (auth.uid() = user_id and public.is_active_user());

-- WATCHLIST
create policy "Active users can manage their own watchlist"
  on public.watchlist for all
  using (auth.uid() = user_id and public.is_active_user())
  with check (auth.uid() = user_id and public.is_active_user());

-- ============================================================================
-- 5. TABLE & FUNCTION GRANTS FOR AUTHENTICATED ROLE (RLS enforces row access)
-- ============================================================================

grant usage on schema public to authenticated, service_role;
grant execute on function public.is_active_user() to authenticated, service_role;
grant execute on function public.is_admin() to authenticated, service_role;

grant select, update on public.profiles to authenticated;
grant select, insert, update, delete on public.media_items to authenticated;
grant select, insert, update, delete on public.seasons to authenticated;
grant select, insert, update, delete on public.episodes to authenticated;
grant select, insert, update, delete on public.external_subtitles to authenticated;
grant select, insert, update, delete on public.watch_progress to authenticated;
grant select, insert, update, delete on public.watchlist to authenticated;

grant all privileges on all tables in schema public to service_role;
grant all privileges on all sequences in schema public to service_role;
