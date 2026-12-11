-- Long Ash — schema for phase 1 (MVP)
-- Run in the Supabase SQL editor, or with `supabase db push`.

create schema if not exists extensions;
create extension if not exists pg_trgm with schema extensions;
create extension if not exists unaccent with schema extensions;

-- ---------------------------------------------------------------------------
-- Enums
-- ---------------------------------------------------------------------------
create type public.strength_level as enum ('mild', 'mild_medium', 'medium', 'medium_full', 'full');
create type public.cigar_status as enum ('regular', 'limited', 'discontinued');
create type public.visibility as enum ('public', 'followers', 'private');
create type public.venue_kind as enum ('shop', 'lounge', 'bar', 'restaurant', 'other');
create type public.pairing_kind as enum ('spirit', 'wine', 'beer', 'coffee', 'non_alcoholic', 'food', 'other');
create type public.target_kind as enum ('checkin', 'club_post', 'comment', 'profile', 'club', 'cigar', 'creator_link');
create type public.club_privacy as enum ('public', 'private');
create type public.club_role as enum ('owner', 'moderator', 'member');
create type public.member_status as enum ('active', 'invited', 'requested');
create type public.humidor_kind as enum ('cabinet', 'desktop', 'tupperdor', 'coolerdor', 'walk_in', 'other');
create type public.reading_source as enum ('manual', 'sensor');
create type public.creator_status as enum ('none', 'pending', 'verified', 'rejected');
create type public.link_kind as enum ('youtube', 'instagram', 'tiktok', 'article', 'podcast', 'other');
create type public.report_status as enum ('open', 'actioned', 'dismissed');
create type public.music_source as enum ('apple_music', 'spotify', 'youtube', 'link');

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create or replace function public.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Profiles
-- ---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username text unique not null check (username ~ '^[a-z0-9_.]{3,24}$'),
  display_name text not null check (char_length(display_name) between 1 and 60),
  avatar_url text,
  bio text check (char_length(bio) <= 300),
  city text,
  country text,                       -- ISO 3166-1 alpha-2
  locale text not null default 'en' check (locale in ('en', 'pt', 'es')),
  is_admin boolean not null default false,
  creator_status public.creator_status not null default 'none',
  creator_headline text check (char_length(creator_headline) <= 80),
  checkin_count int not null default 0,
  unique_cigar_count int not null default 0,
  follower_count int not null default 0,
  following_count int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger profiles_touch before update on public.profiles
  for each row execute function public.touch_updated_at();

-- Private data (only the owner reads it). Birthdate is kept for the 21+ rule.
create table public.private_profiles (
  id uuid primary key references public.profiles (id) on delete cascade,
  birthdate date not null,
  accepted_terms_at timestamptz not null default now(),
  marketing_opt_in boolean not null default false
);

create or replace function public.enforce_age() returns trigger
language plpgsql as $$
begin
  if new.birthdate > (current_date - interval '21 years') then
    raise exception 'AGE_RESTRICTED' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger private_profiles_age before insert or update on public.private_profiles
  for each row execute function public.enforce_age();

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin from public.profiles where id = auth.uid()), false);
$$;

-- Prevent users from promoting themselves.
create or replace function public.protect_profile_flags() returns trigger
language plpgsql as $$
begin
  if not public.is_admin() then
    new.is_admin := old.is_admin;
    new.checkin_count := old.checkin_count;
    new.unique_cigar_count := old.unique_cigar_count;
    new.follower_count := old.follower_count;
    new.following_count := old.following_count;
    -- users may only move none/rejected -> pending (apply); admins verify
    if new.creator_status <> old.creator_status
       and not (new.creator_status = 'pending' and old.creator_status in ('none', 'rejected')) then
      new.creator_status := old.creator_status;
    end if;
  end if;
  return new;
end $$;
create trigger profiles_protect before update on public.profiles
  for each row execute function public.protect_profile_flags();

create or replace function public.protect_profile_insert() returns trigger
language plpgsql as $$
begin
  new.is_admin := false;
  new.creator_status := 'none';
  new.checkin_count := 0; new.unique_cigar_count := 0;
  new.follower_count := 0; new.following_count := 0;
  return new;
end $$;
create trigger profiles_protect_insert before insert on public.profiles
  for each row execute function public.protect_profile_insert();

-- ---------------------------------------------------------------------------
-- Catalog
-- ---------------------------------------------------------------------------
create table public.brands (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  country text,                       -- country of manufacture (ISO alpha-2)
  website text,
  approved boolean not null default false,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.cigars (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands (id) on delete restrict,
  line text not null,                  -- e.g. "1964 Anniversary Series"
  vitola text,                         -- e.g. "Torpedo"
  shape text,                          -- parejo, torpedo, belicoso, perfecto...
  length_in numeric(4, 2) check (length_in between 2 and 12),
  ring_gauge int check (ring_gauge between 20 and 80),
  wrapper text,
  wrapper_shade text,                  -- claro, natural, colorado, maduro, oscuro...
  binder text,
  filler text,
  country text,                        -- ISO alpha-2
  factory text,
  strength public.strength_level,
  status public.cigar_status not null default 'regular',
  barcodes text[] not null default '{}',
  image_url text,
  approved boolean not null default false,
  created_by uuid references public.profiles (id) on delete set null,
  avg_rating numeric(3, 2),
  rating_count int not null default 0,
  avg_score100 numeric(5, 2),
  search_text text,                    -- filled by trigger, used for search
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index cigars_brand_idx on public.cigars (brand_id);
create index cigars_barcodes_idx on public.cigars using gin (barcodes);
create index cigars_search_idx on public.cigars using gin (search_text extensions.gin_trgm_ops);
create index cigars_country_idx on public.cigars (country);
create trigger cigars_touch before update on public.cigars
  for each row execute function public.touch_updated_at();

create or replace function public.cigar_search_text() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare b text;
begin
  select name into b from public.brands where id = new.brand_id;
  new.search_text := lower(unaccent(coalesce(b, '') || ' ' || new.line || ' ' || coalesce(new.vitola, '')
                     || ' ' || coalesce(new.wrapper, '') || ' ' || array_to_string(new.barcodes, ' ')));
  return new;
end $$;
create trigger cigars_search before insert or update on public.cigars
  for each row execute function public.cigar_search_text();

-- Flavor wheel reference
create table public.flavor_families (
  code text primary key,
  position int not null,
  label_en text not null, label_pt text not null, label_es text not null,
  color text not null
);
create table public.flavor_notes (
  code text primary key,
  family text not null references public.flavor_families (code),
  label_en text not null, label_pt text not null, label_es text not null
);

-- ---------------------------------------------------------------------------
-- Venues and events
-- ---------------------------------------------------------------------------
create table public.venues (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  kind public.venue_kind not null default 'shop',
  address text,
  city text,
  region text,
  country text,
  lat double precision,
  lng double precision,
  website text,
  phone text,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
create index venues_geo_idx on public.venues (lat, lng);
create index venues_name_idx on public.venues using gin (lower(name) extensions.gin_trgm_ops);

create table public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) between 2 and 120),
  venue_id uuid references public.venues (id) on delete set null,
  club_id uuid,                         -- FK added after clubs
  starts_on date not null default current_date,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Check-ins
-- ---------------------------------------------------------------------------
create table public.checkins (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  cigar_id uuid not null references public.cigars (id) on delete restrict,
  rating numeric(3, 2) check (rating >= 0.25 and rating <= 5 and (rating * 4) = floor(rating * 4)),
  note text check (char_length(note) <= 2000),
  venue_id uuid references public.venues (id) on delete set null,
  event_id uuid references public.events (id) on delete set null,
  at_home boolean not null default false,
  visibility public.visibility not null default 'public',
  -- music
  music_source public.music_source,
  music_title text,
  music_artist text,
  music_artwork_url text,
  music_preview_url text,
  music_url text,
  -- full review (100 pts)
  score_appearance smallint check (score_appearance between 0 and 15),
  score_draw smallint check (score_draw between 0 and 15),
  score_burn smallint check (score_burn between 0 and 10),
  score_flavor smallint check (score_flavor between 0 and 30),
  score_aroma smallint check (score_aroma between 0 and 10),
  score_overall smallint check (score_overall between 0 and 20),
  score100 smallint generated always as (
    case when score_appearance is not null and score_draw is not null and score_burn is not null
          and score_flavor is not null and score_aroma is not null and score_overall is not null
    then score_appearance + score_draw + score_burn + score_flavor + score_aroma + score_overall end
  ) stored,
  strength smallint check (strength between 1 and 5),
  body smallint check (body between 1 and 5),
  duration_min smallint check (duration_min between 1 and 600),
  toast_count int not null default 0,
  comment_count int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index checkins_user_idx on public.checkins (user_id, created_at desc);
create index checkins_cigar_idx on public.checkins (cigar_id, created_at desc);
create index checkins_created_idx on public.checkins (created_at desc);
create index checkins_venue_idx on public.checkins (venue_id);
create trigger checkins_touch before update on public.checkins
  for each row execute function public.touch_updated_at();

create table public.checkin_photos (
  id uuid primary key default gen_random_uuid(),
  checkin_id uuid not null references public.checkins (id) on delete cascade,
  path text not null,                  -- storage path in bucket checkin-photos
  position smallint not null default 0 check (position between 0 and 4),
  is_band boolean not null default false,
  created_at timestamptz not null default now(),
  unique (checkin_id, position)
);

create table public.checkin_pairings (
  id uuid primary key default gen_random_uuid(),
  checkin_id uuid not null references public.checkins (id) on delete cascade,
  kind public.pairing_kind not null,
  name text not null check (char_length(name) between 1 and 80)
);
create index checkin_pairings_checkin_idx on public.checkin_pairings (checkin_id);

create table public.checkin_flavors (
  checkin_id uuid not null references public.checkins (id) on delete cascade,
  third smallint not null check (third between 0 and 3),  -- 0 = whole cigar
  note text not null references public.flavor_notes (code),
  intensity smallint not null default 2 check (intensity between 1 and 3),
  primary key (checkin_id, third, note)
);

-- Max 5 photos per check-in
create or replace function public.limit_photos() returns trigger
language plpgsql as $$
begin
  if (select count(*) from public.checkin_photos where checkin_id = new.checkin_id) >= 5 then
    raise exception 'MAX_PHOTOS' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger checkin_photos_limit before insert on public.checkin_photos
  for each row execute function public.limit_photos();

-- ---------------------------------------------------------------------------
-- Social graph
-- ---------------------------------------------------------------------------
create table public.follows (
  follower_id uuid not null references public.profiles (id) on delete cascade,
  followee_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, followee_id),
  check (follower_id <> followee_id)
);
create index follows_followee_idx on public.follows (followee_id);

create table public.blocks (
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);

create or replace function public.is_blocked_between(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.blocks
                 where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a));
$$;

create table public.toasts (           -- "likes" ("brindar")
  user_id uuid not null references public.profiles (id) on delete cascade,
  target_kind public.target_kind not null check (target_kind in ('checkin', 'club_post', 'comment')),
  target_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (user_id, target_kind, target_id)
);
create index toasts_target_idx on public.toasts (target_kind, target_id);

create table public.comments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  target_kind public.target_kind not null check (target_kind in ('checkin', 'club_post')),
  target_id uuid not null,
  body text not null check (char_length(body) between 1 and 1000),
  toast_count int not null default 0,
  created_at timestamptz not null default now()
);
create index comments_target_idx on public.comments (target_kind, target_id, created_at);

create table public.saves (
  user_id uuid not null references public.profiles (id) on delete cascade,
  checkin_id uuid not null references public.checkins (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, checkin_id)
);

create table public.wishlist (
  user_id uuid not null references public.profiles (id) on delete cascade,
  cigar_id uuid not null references public.cigars (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, cigar_id)
);

-- ---------------------------------------------------------------------------
-- Clubs
-- ---------------------------------------------------------------------------
create table public.clubs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 3 and 60),
  description text check (char_length(description) <= 500),
  city text,
  country text,
  privacy public.club_privacy not null default 'public',
  avatar_url text,
  cover_url text,
  member_count int not null default 0,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.events add constraint events_club_fk
  foreign key (club_id) references public.clubs (id) on delete set null;

create table public.club_members (
  club_id uuid not null references public.clubs (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  role public.club_role not null default 'member',
  status public.member_status not null default 'active',
  invited_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (club_id, user_id)
);
create index club_members_user_idx on public.club_members (user_id);

create table public.club_posts (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  body text check (char_length(body) <= 2000),
  checkin_id uuid references public.checkins (id) on delete cascade,
  pinned boolean not null default false,
  toast_count int not null default 0,
  comment_count int not null default 0,
  created_at timestamptz not null default now(),
  check (body is not null or checkin_id is not null)
);
create index club_posts_club_idx on public.club_posts (club_id, created_at desc);

create or replace function public.club_role_of(c uuid, u uuid) returns public.club_role
language sql stable security definer set search_path = public as $$
  select role from public.club_members where club_id = c and user_id = u and status = 'active';
$$;

create or replace function public.can_see_club(c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.clubs where id = c and privacy = 'public')
      or exists (select 1 from public.club_members where club_id = c and user_id = auth.uid()
                 and status in ('active', 'invited'));
$$;

-- Owner becomes member on create
create or replace function public.club_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.club_members (club_id, user_id, role, status)
  values (new.id, new.created_by, 'owner', 'active');
  return new;
end $$;
create trigger clubs_after_insert after insert on public.clubs
  for each row execute function public.club_after_insert();

-- Members can only accept their own invite; only owners/moderators change roles or approve requests.
create or replace function public.guard_club_member_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare actor public.club_role;
begin
  if public.is_admin() then return new; end if;
  actor := public.club_role_of(new.club_id, auth.uid());
  if actor in ('owner', 'moderator') then
    if new.role = 'owner' and old.role <> 'owner' and actor <> 'owner' then
      raise exception 'ONLY_OWNER_CAN_TRANSFER' using errcode = 'P0001';
    end if;
    return new;
  end if;
  if new.user_id = auth.uid() and old.status = 'invited' and new.status = 'active' and new.role = old.role then
    return new;
  end if;
  raise exception 'NOT_ALLOWED' using errcode = 'P0001';
end $$;
create trigger club_members_guard before update on public.club_members
  for each row execute function public.guard_club_member_update();

-- ---------------------------------------------------------------------------
-- Humidor
-- ---------------------------------------------------------------------------
create table public.humidors (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 40),
  kind public.humidor_kind not null default 'cabinet',
  capacity int check (capacity > 0),
  target_rh_min numeric(4, 1) not null default 65 check (target_rh_min between 50 and 85),
  target_rh_max numeric(4, 1) not null default 70 check (target_rh_max between 50 and 85),
  created_at timestamptz not null default now(),
  check (target_rh_min <= target_rh_max)
);
create index humidors_user_idx on public.humidors (user_id);

create table public.humidor_items (
  id uuid primary key default gen_random_uuid(),
  humidor_id uuid not null references public.humidors (id) on delete cascade,
  cigar_id uuid not null references public.cigars (id) on delete restrict,
  quantity int not null check (quantity >= 0),
  acquired_on date not null default current_date,
  rest_days int not null default 14 check (rest_days between 0 and 3650),
  price_each numeric(8, 2) check (price_each >= 0),
  notes text check (char_length(notes) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index humidor_items_humidor_idx on public.humidor_items (humidor_id);
create trigger humidor_items_touch before update on public.humidor_items
  for each row execute function public.touch_updated_at();

create table public.humidor_readings (
  id uuid primary key default gen_random_uuid(),
  humidor_id uuid not null references public.humidors (id) on delete cascade,
  rh numeric(4, 1) check (rh between 0 and 100),
  temp_c numeric(4, 1) check (temp_c between -10 and 50),
  source public.reading_source not null default 'manual',
  recorded_at timestamptz not null default now(),
  check (rh is not null or temp_c is not null)
);
create index humidor_readings_idx on public.humidor_readings (humidor_id, recorded_at desc);

create or replace function public.owns_humidor(h uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.humidors where id = h and user_id = auth.uid());
$$;

-- ---------------------------------------------------------------------------
-- Creators
-- ---------------------------------------------------------------------------
create table public.creator_applications (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  channels text not null check (char_length(channels) between 5 and 1000),
  audience text check (char_length(audience) <= 500),
  message text check (char_length(message) <= 1000),
  reviewed_by uuid references public.profiles (id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.creator_links (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind public.link_kind not null,
  url text not null check (url ~ '^https://'),
  title text not null check (char_length(title) between 2 and 140),
  thumbnail_url text,
  cigar_id uuid references public.cigars (id) on delete set null,
  is_sponsored boolean not null default false,
  created_at timestamptz not null default now()
);
create index creator_links_user_idx on public.creator_links (user_id, created_at desc);
create index creator_links_cigar_idx on public.creator_links (cigar_id);

-- ---------------------------------------------------------------------------
-- Badges
-- ---------------------------------------------------------------------------
create table public.badges (
  code text primary key,
  label_en text not null, label_pt text not null, label_es text not null,
  description_en text not null, description_pt text not null, description_es text not null,
  icon text not null default 'ribbon'
);
create table public.user_badges (
  user_id uuid not null references public.profiles (id) on delete cascade,
  badge_code text not null references public.badges (code) on delete cascade,
  earned_at timestamptz not null default now(),
  primary key (user_id, badge_code)
);

-- ---------------------------------------------------------------------------
-- Moderation
-- ---------------------------------------------------------------------------
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid references public.profiles (id) on delete set null,
  target_kind public.target_kind not null,
  target_id uuid not null,
  reason text not null check (char_length(reason) between 3 and 500),
  status public.report_status not null default 'open',
  handled_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Counters, ratings and badges (triggers)
-- ---------------------------------------------------------------------------
create or replace function public.refresh_cigar_stats(c uuid) returns void
language sql security definer set search_path = public as $$
  update public.cigars set
    avg_rating = (select round(avg(rating)::numeric, 2) from public.checkins where cigar_id = c and rating is not null),
    rating_count = (select count(*) from public.checkins where cigar_id = c and rating is not null),
    avg_score100 = (select round(avg(score100)::numeric, 1) from public.checkins where cigar_id = c and score100 is not null)
  where id = c;
$$;

create or replace function public.refresh_user_stats(u uuid) returns void
language sql security definer set search_path = public as $$
  update public.profiles set
    checkin_count = (select count(*) from public.checkins where user_id = u),
    unique_cigar_count = (select count(distinct cigar_id) from public.checkins where user_id = u)
  where id = u;
$$;

create or replace function public.award_badges(u uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  total int; brazil int; countries int; maduro int; reviews int; venues int; pairings int;
begin
  select count(*) into total from checkins where user_id = u;
  select count(*) into brazil from checkins ch join cigars c on c.id = ch.cigar_id
    where ch.user_id = u and c.country = 'BR';
  select count(distinct c.country) into countries from checkins ch join cigars c on c.id = ch.cigar_id
    where ch.user_id = u and c.country is not null;
  select count(*) into maduro from checkins ch join cigars c on c.id = ch.cigar_id
    where ch.user_id = u and c.wrapper_shade ilike 'maduro%';
  select count(*) into reviews from checkins where user_id = u and score100 is not null;
  select count(distinct venue_id) into venues from checkins where user_id = u and venue_id is not null;
  select count(*) into pairings from checkin_pairings p join checkins ch on ch.id = p.checkin_id where ch.user_id = u;

  insert into user_badges (user_id, badge_code)
  select u, b.code from (values
    ('first_light', total >= 1),
    ('ten_sticks', total >= 10),
    ('fifty_sticks', total >= 50),
    ('century', total >= 100),
    ('orgulho_brasileiro', brazil >= 10),
    ('globetrotter', countries >= 5),
    ('maduro_lover', maduro >= 10),
    ('critic', reviews >= 10),
    ('lounge_hopper', venues >= 5),
    ('sommelier', pairings >= 10)
  ) as b(code, ok)
  join badges on badges.code = b.code
  where b.ok
  on conflict do nothing;
end $$;

create or replace function public.checkins_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op in ('INSERT', 'UPDATE') then
    perform refresh_cigar_stats(new.cigar_id);
    perform refresh_user_stats(new.user_id);
    perform award_badges(new.user_id);
  end if;
  if tg_op = 'UPDATE' and old.cigar_id <> new.cigar_id then
    perform refresh_cigar_stats(old.cigar_id);
  end if;
  if tg_op = 'DELETE' then
    perform refresh_cigar_stats(old.cigar_id);
    perform refresh_user_stats(old.user_id);
  end if;
  return null;
end $$;
create trigger checkins_after_change after insert or update or delete on public.checkins
  for each row execute function public.checkins_after_change();

create or replace function public.follows_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare f uuid; e uuid;
begin
  f := coalesce(new.follower_id, old.follower_id);
  e := coalesce(new.followee_id, old.followee_id);
  update profiles set following_count = (select count(*) from follows where follower_id = f) where id = f;
  update profiles set follower_count = (select count(*) from follows where followee_id = e) where id = e;
  return null;
end $$;
create trigger follows_after_change after insert or delete on public.follows
  for each row execute function public.follows_after_change();

create or replace function public.toasts_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare k public.target_kind; t uuid; n int;
begin
  k := coalesce(new.target_kind, old.target_kind);
  t := coalesce(new.target_id, old.target_id);
  select count(*) into n from toasts where target_kind = k and target_id = t;
  if k = 'checkin' then update checkins set toast_count = n where id = t;
  elsif k = 'club_post' then update club_posts set toast_count = n where id = t;
  elsif k = 'comment' then update comments set toast_count = n where id = t;
  end if;
  return null;
end $$;
create trigger toasts_after_change after insert or delete on public.toasts
  for each row execute function public.toasts_after_change();

create or replace function public.comments_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare k public.target_kind; t uuid; n int;
begin
  k := coalesce(new.target_kind, old.target_kind);
  t := coalesce(new.target_id, old.target_id);
  select count(*) into n from comments where target_kind = k and target_id = t;
  if k = 'checkin' then update checkins set comment_count = n where id = t;
  elsif k = 'club_post' then update club_posts set comment_count = n where id = t;
  end if;
  return null;
end $$;
create trigger comments_after_change after insert or delete on public.comments
  for each row execute function public.comments_after_change();

create or replace function public.club_members_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  c := coalesce(new.club_id, old.club_id);
  update clubs set member_count = (select count(*) from club_members where club_id = c and status = 'active')
  where id = c;
  return null;
end $$;
create trigger club_members_after_change after insert or update or delete on public.club_members
  for each row execute function public.club_members_after_change();

-- ---------------------------------------------------------------------------
-- Visibility rule for check-ins
-- ---------------------------------------------------------------------------
create or replace function public.can_see_checkin(owner uuid, vis public.visibility) returns boolean
language sql stable security definer set search_path = public as $$
  select owner = auth.uid()
      or (not public.is_blocked_between(owner, auth.uid())
          and (vis = 'public'
               or (vis = 'followers' and exists (select 1 from public.follows
                                                 where follower_id = auth.uid() and followee_id = owner))));
$$;

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.private_profiles enable row level security;
alter table public.brands enable row level security;
alter table public.cigars enable row level security;
alter table public.flavor_families enable row level security;
alter table public.flavor_notes enable row level security;
alter table public.venues enable row level security;
alter table public.events enable row level security;
alter table public.checkins enable row level security;
alter table public.checkin_photos enable row level security;
alter table public.checkin_pairings enable row level security;
alter table public.checkin_flavors enable row level security;
alter table public.follows enable row level security;
alter table public.blocks enable row level security;
alter table public.toasts enable row level security;
alter table public.comments enable row level security;
alter table public.saves enable row level security;
alter table public.wishlist enable row level security;
alter table public.clubs enable row level security;
alter table public.club_members enable row level security;
alter table public.club_posts enable row level security;
alter table public.humidors enable row level security;
alter table public.humidor_items enable row level security;
alter table public.humidor_readings enable row level security;
alter table public.creator_applications enable row level security;
alter table public.creator_links enable row level security;
alter table public.badges enable row level security;
alter table public.user_badges enable row level security;
alter table public.reports enable row level security;

-- profiles
create policy profiles_read on public.profiles for select to authenticated using (true);
create policy profiles_insert on public.profiles for insert to authenticated with check (id = auth.uid());
create policy profiles_update on public.profiles for update to authenticated
  using (id = auth.uid() or public.is_admin()) with check (id = auth.uid() or public.is_admin());

create policy private_profiles_own on public.private_profiles for all to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- catalog: everyone reads approved items (and their own submissions); anyone signed in may submit
create policy brands_read on public.brands for select to authenticated
  using (approved or created_by = auth.uid() or public.is_admin());
create policy brands_insert on public.brands for insert to authenticated
  with check (created_by = auth.uid() and (not approved or public.is_admin()));
create policy brands_admin on public.brands for update to authenticated using (public.is_admin());

create policy cigars_read on public.cigars for select to authenticated
  using (approved or created_by = auth.uid() or public.is_admin());
create policy cigars_insert on public.cigars for insert to authenticated
  with check (created_by = auth.uid() and (not approved or public.is_admin()));
create policy cigars_admin_update on public.cigars for update to authenticated using (public.is_admin());
create policy cigars_admin_delete on public.cigars for delete to authenticated using (public.is_admin());

create policy flavor_families_read on public.flavor_families for select using (true);
create policy flavor_notes_read on public.flavor_notes for select using (true);
create policy badges_read on public.badges for select using (true);

-- venues / events
create policy venues_read on public.venues for select to authenticated using (true);
create policy venues_insert on public.venues for insert to authenticated with check (created_by = auth.uid());
create policy venues_update on public.venues for update to authenticated
  using (created_by = auth.uid() or public.is_admin());

create policy events_read on public.events for select to authenticated
  using (club_id is null or public.can_see_club(club_id));
create policy events_insert on public.events for insert to authenticated with check (created_by = auth.uid());
create policy events_update on public.events for update to authenticated
  using (created_by = auth.uid() or public.is_admin());

-- check-ins
create policy checkins_read on public.checkins for select to authenticated
  using (public.can_see_checkin(user_id, visibility));
create policy checkins_insert on public.checkins for insert to authenticated with check (user_id = auth.uid());
create policy checkins_update on public.checkins for update to authenticated using (user_id = auth.uid());
create policy checkins_delete on public.checkins for delete to authenticated
  using (user_id = auth.uid() or public.is_admin());

create policy checkin_children_read_photos on public.checkin_photos for select to authenticated
  using (exists (select 1 from public.checkins c where c.id = checkin_id));
create policy checkin_children_write_photos on public.checkin_photos for all to authenticated
  using (exists (select 1 from public.checkins c where c.id = checkin_id and c.user_id = auth.uid()))
  with check (exists (select 1 from public.checkins c where c.id = checkin_id and c.user_id = auth.uid()));

create policy checkin_children_read_pairings on public.checkin_pairings for select to authenticated
  using (exists (select 1 from public.checkins c where c.id = checkin_id));
create policy checkin_children_write_pairings on public.checkin_pairings for all to authenticated
  using (exists (select 1 from public.checkins c where c.id = checkin_id and c.user_id = auth.uid()))
  with check (exists (select 1 from public.checkins c where c.id = checkin_id and c.user_id = auth.uid()));

create policy checkin_children_read_flavors on public.checkin_flavors for select to authenticated
  using (exists (select 1 from public.checkins c where c.id = checkin_id));
create policy checkin_children_write_flavors on public.checkin_flavors for all to authenticated
  using (exists (select 1 from public.checkins c where c.id = checkin_id and c.user_id = auth.uid()))
  with check (exists (select 1 from public.checkins c where c.id = checkin_id and c.user_id = auth.uid()));

-- social
create policy follows_read on public.follows for select to authenticated using (true);
create policy follows_write on public.follows for insert to authenticated
  with check (follower_id = auth.uid() and not public.is_blocked_between(follower_id, followee_id));
create policy follows_delete on public.follows for delete to authenticated
  using (follower_id = auth.uid() or followee_id = auth.uid());

create policy blocks_own on public.blocks for all to authenticated
  using (blocker_id = auth.uid()) with check (blocker_id = auth.uid());

create policy toasts_read on public.toasts for select to authenticated using (true);
create policy toasts_write on public.toasts for insert to authenticated with check (user_id = auth.uid());
create policy toasts_delete on public.toasts for delete to authenticated using (user_id = auth.uid());

create policy comments_read on public.comments for select to authenticated
  using (not public.is_blocked_between(user_id, auth.uid()));
create policy comments_insert on public.comments for insert to authenticated with check (user_id = auth.uid());
create policy comments_delete on public.comments for delete to authenticated
  using (user_id = auth.uid() or public.is_admin()
         or (target_kind = 'checkin' and exists (select 1 from public.checkins c
                                                  where c.id = target_id and c.user_id = auth.uid())));

create policy saves_own on public.saves for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy wishlist_own on public.wishlist for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- clubs
create policy clubs_read on public.clubs for select to authenticated using (true);  -- name/description are discoverable
create policy clubs_insert on public.clubs for insert to authenticated with check (created_by = auth.uid());
create policy clubs_update on public.clubs for update to authenticated
  using (public.club_role_of(id, auth.uid()) in ('owner', 'moderator') or public.is_admin());
create policy clubs_delete on public.clubs for delete to authenticated
  using (public.club_role_of(id, auth.uid()) = 'owner' or public.is_admin());

create policy club_members_read on public.club_members for select to authenticated
  using (public.can_see_club(club_id) or user_id = auth.uid());
-- join a public club, request a private one, or be invited by a moderator
create policy club_members_insert on public.club_members for insert to authenticated
  with check (
    (user_id = auth.uid() and role = 'member' and (
       (status = 'active' and exists (select 1 from public.clubs where id = club_id and privacy = 'public'))
       or status = 'requested'))
    or (status = 'invited' and role = 'member'
        and public.club_role_of(club_id, auth.uid()) in ('owner', 'moderator'))
  );
-- accept an invite (self) or manage members (owner/moderator); transitions checked by trigger
create policy club_members_update on public.club_members for update to authenticated
  using (user_id = auth.uid() or public.club_role_of(club_id, auth.uid()) in ('owner', 'moderator'))
  with check (user_id = auth.uid() or public.club_role_of(club_id, auth.uid()) in ('owner', 'moderator'));
create policy club_members_delete on public.club_members for delete to authenticated
  using (user_id = auth.uid() or public.club_role_of(club_id, auth.uid()) in ('owner', 'moderator'));

create policy club_posts_read on public.club_posts for select to authenticated
  using (public.can_see_club(club_id) and not public.is_blocked_between(user_id, auth.uid()));
create policy club_posts_insert on public.club_posts for insert to authenticated
  with check (user_id = auth.uid() and public.club_role_of(club_id, auth.uid()) is not null);
create policy club_posts_update on public.club_posts for update to authenticated
  using (user_id = auth.uid() or public.club_role_of(club_id, auth.uid()) in ('owner', 'moderator'));
create policy club_posts_delete on public.club_posts for delete to authenticated
  using (user_id = auth.uid() or public.club_role_of(club_id, auth.uid()) in ('owner', 'moderator')
         or public.is_admin());

-- humidor (private to the owner)
create policy humidors_own on public.humidors for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy humidor_items_own on public.humidor_items for all to authenticated
  using (public.owns_humidor(humidor_id)) with check (public.owns_humidor(humidor_id));
create policy humidor_readings_own on public.humidor_readings for all to authenticated
  using (public.owns_humidor(humidor_id)) with check (public.owns_humidor(humidor_id));

-- creators
create policy creator_applications_own on public.creator_applications for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy creator_applications_insert on public.creator_applications for insert to authenticated
  with check (user_id = auth.uid());
create policy creator_applications_update on public.creator_applications for update to authenticated
  using (user_id = auth.uid() or public.is_admin());

create policy creator_links_read on public.creator_links for select to authenticated using (true);
create policy creator_links_write on public.creator_links for insert to authenticated
  with check (user_id = auth.uid()
              and exists (select 1 from public.profiles where id = auth.uid() and creator_status = 'verified'));
create policy creator_links_update on public.creator_links for update to authenticated using (user_id = auth.uid());
create policy creator_links_delete on public.creator_links for delete to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- badges
create policy user_badges_read on public.user_badges for select to authenticated using (true);

-- reports
create policy reports_insert on public.reports for insert to authenticated with check (reporter_id = auth.uid());
create policy reports_read on public.reports for select to authenticated
  using (reporter_id = auth.uid() or public.is_admin());
create policy reports_update on public.reports for update to authenticated using (public.is_admin());

-- ---------------------------------------------------------------------------
-- Read models (views run with the caller's permissions)
-- ---------------------------------------------------------------------------
create view public.cigar_list with (security_invoker = true) as
select c.id, c.brand_id, b.name as brand_name, c.line, c.vitola, c.shape, c.length_in, c.ring_gauge,
       c.wrapper, c.wrapper_shade, c.binder, c.filler, c.country, c.factory, c.strength, c.status,
       c.barcodes, c.image_url, c.approved, c.avg_rating, c.rating_count, c.avg_score100, c.search_text,
       c.created_by
from public.cigars c join public.brands b on b.id = c.brand_id;

create view public.checkin_feed with (security_invoker = true) as
select ch.*,
       p.username, p.display_name, p.avatar_url, p.creator_status,
       c.brand_name, c.line as cigar_line, c.vitola as cigar_vitola, c.wrapper_shade, c.country as cigar_country,
       c.ring_gauge, c.length_in,
       v.name as venue_name, v.city as venue_city, v.region as venue_region,
       e.title as event_title,
       (select coalesce(json_agg(json_build_object('path', ph.path, 'position', ph.position) order by ph.position), '[]'::json)
          from public.checkin_photos ph where ph.checkin_id = ch.id) as photos,
       (select coalesce(json_agg(json_build_object('kind', pa.kind, 'name', pa.name)), '[]'::json)
          from public.checkin_pairings pa where pa.checkin_id = ch.id) as pairings,
       (select coalesce(json_agg(distinct cf.note), '[]'::json)
          from public.checkin_flavors cf where cf.checkin_id = ch.id) as flavor_notes,
       exists (select 1 from public.toasts t where t.target_kind = 'checkin' and t.target_id = ch.id
               and t.user_id = auth.uid()) as toasted_by_me,
       exists (select 1 from public.saves s where s.checkin_id = ch.id and s.user_id = auth.uid()) as saved_by_me
from public.checkins ch
join public.profiles p on p.id = ch.user_id
join public.cigar_list c on c.id = ch.cigar_id
left join public.venues v on v.id = ch.venue_id
left join public.events e on e.id = ch.event_id;

-- Flavor profile of a cigar from the community
create or replace function public.cigar_flavor_profile(c uuid)
returns table (note text, family text, mentions bigint)
language sql stable security definer set search_path = public as $$
  select cf.note, fn.family, count(distinct cf.checkin_id) as mentions
  from checkin_flavors cf
  join checkins ch on ch.id = cf.checkin_id
  join flavor_notes fn on fn.code = cf.note
  where ch.cigar_id = c and ch.visibility = 'public'
  group by cf.note, fn.family
  order by mentions desc
  limit 12;
$$;

create or replace function public.cigar_top_pairings(c uuid)
returns table (kind public.pairing_kind, name text, mentions bigint)
language sql stable security definer set search_path = public as $$
  select pa.kind, initcap(lower(pa.name)), count(*) as mentions
  from checkin_pairings pa join checkins ch on ch.id = pa.checkin_id
  where ch.cigar_id = c and ch.visibility = 'public'
  group by pa.kind, initcap(lower(pa.name))
  order by mentions desc
  limit 6;
$$;

-- Average among people I follow
create or replace function public.cigar_friends_rating(c uuid)
returns table (avg_rating numeric, rating_count bigint)
language sql stable security definer set search_path = public as $$
  select round(avg(ch.rating)::numeric, 2), count(*)
  from checkins ch
  join follows f on f.followee_id = ch.user_id and f.follower_id = auth.uid()
  where ch.cigar_id = c and ch.rating is not null and ch.visibility in ('public', 'followers');
$$;

-- Venues near a point (km)
create or replace function public.nearby_venues(p_lat double precision, p_lng double precision, radius_km double precision default 50)
returns setof public.venues
language sql stable set search_path = public as $$
  select v.* from venues v
  where v.lat is not null and v.lng is not null
    and 6371 * 2 * asin(sqrt(power(sin(radians(v.lat - p_lat) / 2), 2)
        + cos(radians(p_lat)) * cos(radians(v.lat)) * power(sin(radians(v.lng - p_lng) / 2), 2))) <= radius_km
  order by power(v.lat - p_lat, 2) + power(v.lng - p_lng, 2)
  limit 30;
$$;

-- Catalog search (accent and case insensitive)
create or replace function public.search_cigars(q text, max_results int default 30)
returns setof public.cigar_list
language sql stable set search_path = public, extensions as $$
  select * from cigar_list
  where search_text like '%' || lower(unaccent(q)) || '%'
     or similarity(search_text, lower(unaccent(q))) > 0.2
  order by (search_text like lower(unaccent(q)) || '%') desc, similarity(search_text, lower(unaccent(q))) desc,
           rating_count desc
  limit max_results;
$$;

-- Rankings: top rated with a minimum number of ratings
create or replace function public.top_cigars(min_ratings int default 3, country_filter text default null, max_results int default 50)
returns setof public.cigar_list
language sql stable set search_path = public as $$
  select * from cigar_list
  where approved and rating_count >= min_ratings and (country_filter is null or country = country_filter)
  order by avg_rating desc nulls last, rating_count desc
  limit max_results;
$$;

-- Account deletion (required by Apple and Google)
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  delete from auth.users where id = auth.uid();
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- ---------------------------------------------------------------------------
-- Storage buckets
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('checkin-photos', 'checkin-photos', true, 8388608, array['image/jpeg', 'image/png', 'image/webp', 'image/heic']),
  ('avatars', 'avatars', true, 4194304, array['image/jpeg', 'image/png', 'image/webp']),
  ('club-images', 'club-images', true, 8388608, array['image/jpeg', 'image/png', 'image/webp']),
  ('cigar-images', 'cigar-images', true, 8388608, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- Files go under a folder named after the user id: <uid>/<file>
create policy storage_read on storage.objects for select
  using (bucket_id in ('checkin-photos', 'avatars', 'club-images', 'cigar-images'));
create policy storage_insert_own on storage.objects for insert to authenticated
  with check (bucket_id in ('checkin-photos', 'avatars', 'club-images', 'cigar-images')
              and (storage.foldername(name))[1] = auth.uid()::text);
create policy storage_update_own on storage.objects for update to authenticated
  using ((storage.foldername(name))[1] = auth.uid()::text);
create policy storage_delete_own on storage.objects for delete to authenticated
  using ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin());
-- Long Ash — reference data: flavor wheel and badges

insert into public.flavor_families (code, position, label_en, label_pt, label_es, color) values
  ('earthy',  1, 'Earthy',          'Terroso',          'Terroso',           '#8A6A4A'),
  ('woody',   2, 'Woody',           'Amadeirado',       'Amaderado',         '#B88A55'),
  ('spice',   3, 'Spice',           'Especiarias',      'Especias',          '#C46A3A'),
  ('roasted', 4, 'Roasted',         'Torrado',          'Tostado',           '#E3964A'),
  ('sweet',   5, 'Sweet',           'Doce',             'Dulce',             '#D9B26A'),
  ('nutty',   6, 'Nutty',           'Nozes',            'Frutos secos',      '#A98458'),
  ('fruity',  7, 'Fruity',          'Frutado',          'Afrutado',          '#B5584A'),
  ('floral',  8, 'Floral & herbal', 'Floral e herbal',  'Floral y herbal',   '#8FA36A'),
  ('creamy',  9, 'Creamy',          'Cremoso',          'Cremoso',           '#E3D2B0')
on conflict (code) do nothing;

insert into public.flavor_notes (code, family, label_en, label_pt, label_es) values
  ('earth',        'earthy',  'Earth',          'Terra',             'Tierra'),
  ('leather',      'earthy',  'Leather',        'Couro',             'Cuero'),
  ('mushroom',     'earthy',  'Mushroom',       'Cogumelo',          'Hongo'),
  ('hay',          'earthy',  'Hay',            'Feno',              'Heno'),
  ('barnyard',     'earthy',  'Barnyard',       'Curral',            'Establo'),
  ('mineral',      'earthy',  'Mineral',        'Mineral',           'Mineral'),
  ('cedar',        'woody',   'Cedar',          'Cedro',             'Cedro'),
  ('oak',          'woody',   'Oak',            'Carvalho',          'Roble'),
  ('hickory',      'woody',   'Hickory',        'Nogueira',          'Nogal'),
  ('toasted_wood', 'woody',   'Toasted wood',   'Madeira tostada',   'Madera tostada'),
  ('black_pepper', 'spice',   'Black pepper',   'Pimenta-do-reino',  'Pimienta negra'),
  ('red_pepper',   'spice',   'Red pepper',     'Pimenta vermelha',  'Pimienta roja'),
  ('cinnamon',     'spice',   'Cinnamon',       'Canela',            'Canela'),
  ('nutmeg',       'spice',   'Nutmeg',         'Noz-moscada',       'Nuez moscada'),
  ('clove',        'spice',   'Clove',          'Cravo',             'Clavo'),
  ('baking_spice', 'spice',   'Baking spice',   'Especiarias doces', 'Especias dulces'),
  ('coffee',       'roasted', 'Coffee',         'Café',              'Café'),
  ('espresso',     'roasted', 'Espresso',       'Espresso',          'Espresso'),
  ('cocoa',        'roasted', 'Cocoa',          'Cacau',             'Cacao'),
  ('dark_chocolate','roasted','Dark chocolate', 'Chocolate amargo',  'Chocolate amargo'),
  ('toast',        'roasted', 'Toast',          'Pão torrado',       'Pan tostado'),
  ('charred',      'roasted', 'Charred',        'Defumado',          'Ahumado'),
  ('honey',        'sweet',   'Honey',          'Mel',               'Miel'),
  ('caramel',      'sweet',   'Caramel',        'Caramelo',          'Caramelo'),
  ('vanilla',      'sweet',   'Vanilla',        'Baunilha',          'Vainilla'),
  ('molasses',     'sweet',   'Molasses',       'Melaço',            'Melaza'),
  ('brown_sugar',  'sweet',   'Brown sugar',    'Açúcar mascavo',    'Azúcar morena'),
  ('almond',       'nutty',   'Almond',         'Amêndoa',           'Almendra'),
  ('cashew',       'nutty',   'Cashew',         'Castanha de caju',  'Anacardo'),
  ('peanut',       'nutty',   'Peanut',         'Amendoim',          'Cacahuete'),
  ('hazelnut',     'nutty',   'Hazelnut',       'Avelã',             'Avellana'),
  ('walnut',       'nutty',   'Walnut',         'Noz',               'Nuez'),
  ('dried_fruit',  'fruity',  'Dried fruit',    'Frutas secas',      'Frutas secas'),
  ('raisin',       'fruity',  'Raisin',         'Uva-passa',         'Pasa'),
  ('cherry',       'fruity',  'Cherry',         'Cereja',            'Cereza'),
  ('citrus',       'fruity',  'Citrus',         'Cítricos',          'Cítricos'),
  ('fig',          'fruity',  'Fig',            'Figo',              'Higo'),
  ('floral',       'floral',  'Floral',         'Floral',            'Floral'),
  ('herbal',       'floral',  'Herbal',         'Ervas',             'Hierbas'),
  ('tea',          'floral',  'Tea',            'Chá',               'Té'),
  ('grass',        'floral',  'Grass',          'Grama',             'Hierba'),
  ('cream',        'creamy',  'Cream',          'Creme',             'Crema'),
  ('butter',       'creamy',  'Butter',         'Manteiga',          'Mantequilla'),
  ('milk',         'creamy',  'Milk',           'Leite',             'Leche')
on conflict (code) do nothing;

insert into public.badges (code, label_en, label_pt, label_es, description_en, description_pt, description_es, icon) values
  ('first_light', 'First Light', 'Primeira Chama', 'Primera Llama',
   'Your first check-in.', 'Seu primeiro check-in.', 'Tu primer check-in.', 'flame'),
  ('ten_sticks', 'Ten Sticks', 'Dez Charutos', 'Diez Puros',
   '10 check-ins.', '10 check-ins.', '10 check-ins.', 'ribbon'),
  ('fifty_sticks', 'Half Box', 'Meia Caixa', 'Media Caja',
   '50 check-ins.', '50 check-ins.', '50 check-ins.', 'cube'),
  ('century', 'Century Club', 'Clube dos 100', 'Club de los 100',
   '100 check-ins.', '100 check-ins.', '100 check-ins.', 'trophy'),
  ('orgulho_brasileiro', 'Brazilian Pride', 'Orgulho Brasileiro', 'Orgullo Brasileño',
   '10 Brazilian cigars.', '10 charutos brasileiros.', '10 puros brasileños.', 'flag'),
  ('globetrotter', 'Globetrotter', 'Volta ao Mundo', 'Trotamundos',
   'Cigars from 5 countries.', 'Charutos de 5 países.', 'Puros de 5 países.', 'globe'),
  ('maduro_lover', 'Maduro Lover', 'Amante do Maduro', 'Amante del Maduro',
   '10 maduro check-ins.', '10 check-ins de maduro.', '10 check-ins de maduro.', 'moon'),
  ('critic', 'The Critic', 'O Crítico', 'El Crítico',
   '10 full 100-point reviews.', '10 avaliações completas de 100 pontos.', '10 reseñas completas de 100 puntos.', 'create'),
  ('lounge_hopper', 'Lounge Hopper', 'Rato de Tabacaria', 'Recorre Salones',
   'Check-ins at 5 different places.', 'Check-ins em 5 lugares diferentes.', 'Check-ins en 5 lugares distintos.', 'location'),
  ('sommelier', 'Sommelier', 'Sommelier', 'Sommelier',
   '10 pairings logged.', '10 harmonizações registradas.', '10 maridajes registrados.', 'wine')
on conflict (code) do nothing;
-- Long Ash — small additions found while building the app

-- Let a user remove their own half-created profile (used if the 21+ check fails during sign-up).
create policy profiles_delete_own on public.profiles for delete to authenticated using (id = auth.uid());

-- Who is blocked by me (to hide their content in lists that are not covered by RLS views).
create or replace function public.my_blocked_ids() returns setof uuid
language sql stable security definer set search_path = public as $$
  select blocked_id from blocks where blocker_id = auth.uid()
  union
  select blocker_id from blocks where blocked_id = auth.uid();
$$;

-- To make yourself an admin after signing up, run in the SQL editor (the app never allows it):
--   update public.profiles set is_admin = true where username = 'your_username';

-- Any active member may invite people to a club (moderators still approve join requests).
drop policy if exists club_members_insert on public.club_members;
create policy club_members_insert on public.club_members for insert to authenticated
  with check (
    (user_id = auth.uid() and role = 'member' and (
       (status = 'active' and exists (select 1 from public.clubs where id = club_id and privacy = 'public'))
       or status = 'requested'))
    or (status = 'invited' and role = 'member' and invited_by = auth.uid()
        and public.club_role_of(club_id, auth.uid()) is not null)
  );

-- Search uses pg_trgm / unaccent from the extensions schema (Supabase usually grants this already).
grant usage on schema extensions to anon, authenticated;

-- The flag guards must only apply to requests coming from the app (roles anon/authenticated),
-- not to the database's own counter triggers (security definer functions run as the owner).
create or replace function public.protect_profile_flags() returns trigger
language plpgsql as $$
begin
  if current_user in ('anon', 'authenticated') and not public.is_admin() then
    new.is_admin := old.is_admin;
    new.checkin_count := old.checkin_count;
    new.unique_cigar_count := old.unique_cigar_count;
    new.follower_count := old.follower_count;
    new.following_count := old.following_count;
    if new.creator_status <> old.creator_status
       and not (new.creator_status = 'pending' and old.creator_status in ('none', 'rejected')) then
      new.creator_status := old.creator_status;
    end if;
  end if;
  return new;
end $$;

create or replace function public.guard_club_member_update() returns trigger
language plpgsql security invoker as $$
declare actor public.club_role;
begin
  -- internal updates (e.g. invited_by set to null when an account is deleted) and no-op changes
  if current_user not in ('anon', 'authenticated') then return new; end if;
  if new.role = old.role and new.status = old.status then return new; end if;
  if public.is_admin() then return new; end if;
  actor := public.club_role_of(new.club_id, auth.uid());
  if actor in ('owner', 'moderator') then
    if new.role = 'owner' and old.role <> 'owner' and actor <> 'owner' then
      raise exception 'ONLY_OWNER_CAN_TRANSFER' using errcode = 'P0001';
    end if;
    return new;
  end if;
  if new.user_id = auth.uid() and old.status = 'invited' and new.status = 'active' and new.role = old.role then
    return new;
  end if;
  raise exception 'NOT_ALLOWED' using errcode = 'P0001';
end $$;
-- Long Ash v1.1 — account types (Aficionado, Expert, Manufacturer), catalog corrections,
-- brand pages with articles and brand badges. "Verified influencer" stays a separate seal
-- (profiles.creator_status) that any account type can earn.

create type public.account_type as enum ('aficionado', 'expert', 'manufacturer');
create type public.request_status as enum ('pending', 'approved', 'rejected');

alter table public.profiles add column account_type public.account_type not null default 'aficionado';

-- Users cannot change their own account type (only admins / review functions).
create or replace function public.protect_profile_flags() returns trigger
language plpgsql as $$
begin
  if current_user in ('anon', 'authenticated') and not public.is_admin() then
    new.is_admin := old.is_admin;
    new.account_type := old.account_type;
    new.checkin_count := old.checkin_count;
    new.unique_cigar_count := old.unique_cigar_count;
    new.follower_count := old.follower_count;
    new.following_count := old.following_count;
    if new.creator_status <> old.creator_status
       and not (new.creator_status = 'pending' and old.creator_status in ('none', 'rejected')) then
      new.creator_status := old.creator_status;
    end if;
  end if;
  return new;
end $$;

create or replace function public.protect_profile_insert() returns trigger
language plpgsql as $$
begin
  new.is_admin := false;
  new.account_type := 'aficionado';
  new.creator_status := 'none';
  new.checkin_count := 0; new.unique_cigar_count := 0;
  new.follower_count := 0; new.following_count := 0;
  return new;
end $$;

create or replace function public.my_account_type() returns public.account_type
language sql stable security definer set search_path = public as $$
  select account_type from profiles where id = auth.uid();
$$;

-- ---------------------------------------------------------------------------
-- Applications to become Expert or Manufacturer
-- ---------------------------------------------------------------------------
create table public.account_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  requested_type public.account_type not null check (requested_type <> 'aficionado'),
  status public.request_status not null default 'pending',
  experience text check (char_length(experience) <= 1000),   -- expert: background, courses, years
  company text check (char_length(company) <= 120),          -- manufacturer: company name
  brand_names text check (char_length(brand_names) <= 300),  -- manufacturer: brands they make
  website text check (char_length(website) <= 300),
  contact text check (char_length(contact) <= 200),
  message text check (char_length(message) <= 1000),
  reviewed_by uuid references public.profiles (id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index account_applications_one_pending on public.account_applications (user_id) where status = 'pending';
alter table public.account_applications enable row level security;
create policy account_applications_read on public.account_applications for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy account_applications_insert on public.account_applications for insert to authenticated
  with check (user_id = auth.uid() and status = 'pending' and reviewed_by is null);
create policy account_applications_delete on public.account_applications for delete to authenticated
  using ((user_id = auth.uid() and status = 'pending') or public.is_admin());

-- Which manufacturer accounts manage which brands
create table public.brand_managers (
  brand_id uuid not null references public.brands (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (brand_id, user_id)
);
create index brand_managers_user_idx on public.brand_managers (user_id);
alter table public.brand_managers enable row level security;
create policy brand_managers_read on public.brand_managers for select to authenticated using (true);
create policy brand_managers_admin on public.brand_managers for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create or replace function public.is_brand_manager(b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from brand_managers m join profiles p on p.id = m.user_id
    where m.brand_id = b and m.user_id = auth.uid() and p.account_type = 'manufacturer'
  );
$$;

create or replace function public.review_account_application(app uuid, approve boolean, brand_ids uuid[] default '{}')
returns void language plpgsql security definer set search_path = public as $$
declare a account_applications;
begin
  if not is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  select * into a from account_applications where id = app for update;
  if a.id is null or a.status <> 'pending' then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  update account_applications set status = case when approve then 'approved'::request_status else 'rejected'::request_status end,
    reviewed_by = auth.uid(), reviewed_at = now() where id = app;
  if approve then
    update profiles set account_type = a.requested_type where id = a.user_id;
    if a.requested_type = 'manufacturer' then
      insert into brand_managers (brand_id, user_id) select unnest(brand_ids), a.user_id on conflict do nothing;
      update brands set approved = true where id = any (brand_ids);
    end if;
  end if;
end $$;

-- Admins can change anyone's type later (e.g. revoke Expert).
create or replace function public.set_account_type(target uuid, new_type public.account_type)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  update profiles set account_type = new_type where id = target;
  if new_type <> 'manufacturer' then delete from brand_managers where user_id = target; end if;
end $$;

-- ---------------------------------------------------------------------------
-- Catalog: manufacturers edit their own brand's cigars directly
-- ---------------------------------------------------------------------------
create policy cigars_manager_insert on public.cigars for insert to authenticated
  with check (created_by = auth.uid() and public.is_brand_manager(brand_id));
create policy cigars_manager_update on public.cigars for update to authenticated
  using (public.is_brand_manager(brand_id)) with check (public.is_brand_manager(brand_id));

-- Computed / moderation fields are never changed by app users other than admins.
create or replace function public.protect_cigar_fields() returns trigger
language plpgsql as $$
begin
  if current_user in ('anon', 'authenticated') and not public.is_admin() then
    new.brand_id := old.brand_id;
    new.approved := old.approved;
    new.created_by := old.created_by;
    new.avg_rating := old.avg_rating;
    new.rating_count := old.rating_count;
    new.avg_score100 := old.avg_score100;
  end if;
  return new;
end $$;
create trigger cigars_protect before update on public.cigars
  for each row execute function public.protect_cigar_fields();

-- ---------------------------------------------------------------------------
-- Catalog corrections suggested by Experts, approved by moderators
-- ---------------------------------------------------------------------------
create table public.cigar_suggestions (
  id uuid primary key default gen_random_uuid(),
  cigar_id uuid not null references public.cigars (id) on delete cascade,
  author_id uuid references public.profiles (id) on delete set null,
  changes jsonb not null check (jsonb_typeof(changes) = 'object' and changes <> '{}'::jsonb),
  note text check (char_length(note) <= 500),
  status public.request_status not null default 'pending',
  reviewed_by uuid references public.profiles (id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create index cigar_suggestions_status_idx on public.cigar_suggestions (status, created_at);
create index cigar_suggestions_cigar_idx on public.cigar_suggestions (cigar_id);
alter table public.cigar_suggestions enable row level security;
create policy cigar_suggestions_read on public.cigar_suggestions for select to authenticated
  using (author_id = auth.uid() or public.is_admin()
         or public.is_brand_manager((select brand_id from public.cigars where id = cigar_id)));
create policy cigar_suggestions_insert on public.cigar_suggestions for insert to authenticated
  with check (author_id = auth.uid() and status = 'pending' and reviewed_by is null
              and (public.my_account_type() = 'expert' or public.is_admin()));
create policy cigar_suggestions_delete on public.cigar_suggestions for delete to authenticated
  using ((author_id = auth.uid() and status = 'pending') or public.is_admin());

create or replace function public.review_cigar_suggestion(sug uuid, approve boolean)
returns void language plpgsql security definer set search_path = public as $$
declare s cigar_suggestions; ch jsonb;
begin
  if not is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  select * into s from cigar_suggestions where id = sug for update;
  if s.id is null or s.status <> 'pending' then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  ch := s.changes;
  if approve then
    update cigars set
      line          = case when ch ? 'line' and nullif(ch->>'line', '') is not null then ch->>'line' else line end,
      vitola        = case when ch ? 'vitola' then nullif(ch->>'vitola', '') else vitola end,
      shape         = case when ch ? 'shape' then nullif(ch->>'shape', '') else shape end,
      length_in     = case when ch ? 'length_in' then (ch->>'length_in')::numeric else length_in end,
      ring_gauge    = case when ch ? 'ring_gauge' then (ch->>'ring_gauge')::int else ring_gauge end,
      wrapper       = case when ch ? 'wrapper' then nullif(ch->>'wrapper', '') else wrapper end,
      wrapper_shade = case when ch ? 'wrapper_shade' then nullif(ch->>'wrapper_shade', '') else wrapper_shade end,
      binder        = case when ch ? 'binder' then nullif(ch->>'binder', '') else binder end,
      filler        = case when ch ? 'filler' then nullif(ch->>'filler', '') else filler end,
      country       = case when ch ? 'country' then upper(nullif(ch->>'country', '')) else country end,
      factory       = case when ch ? 'factory' then nullif(ch->>'factory', '') else factory end,
      strength      = case when ch ? 'strength' then (nullif(ch->>'strength', ''))::strength_level else strength end,
      status        = case when ch ? 'status' then (ch->>'status')::cigar_status else status end,
      barcodes      = case when ch ? 'barcodes' then array(select jsonb_array_elements_text(ch->'barcodes')) else barcodes end,
      updated_at    = now()
    where id = s.cigar_id;
  end if;
  update cigar_suggestions set status = case when approve then 'approved'::request_status else 'rejected'::request_status end,
    reviewed_by = auth.uid(), reviewed_at = now() where id = sug;
end $$;

-- ---------------------------------------------------------------------------
-- Brand articles (featured in the community feed)
-- ---------------------------------------------------------------------------
create table public.brand_articles (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands (id) on delete cascade,
  author_id uuid references public.profiles (id) on delete set null,
  title text not null check (char_length(title) between 3 and 140),
  body text not null check (char_length(body) between 1 and 8000),
  link_url text check (link_url is null or link_url ~ '^https://'),
  cigar_id uuid references public.cigars (id) on delete set null,
  cover_path text,                      -- storage path in bucket cigar-images
  featured boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index brand_articles_feed_idx on public.brand_articles (featured, created_at desc);
create index brand_articles_brand_idx on public.brand_articles (brand_id, created_at desc);
create trigger brand_articles_touch before update on public.brand_articles
  for each row execute function public.touch_updated_at();
alter table public.brand_articles enable row level security;
create policy brand_articles_read on public.brand_articles for select to authenticated using (true);
create policy brand_articles_insert on public.brand_articles for insert to authenticated
  with check (author_id = auth.uid() and public.is_brand_manager(brand_id));
create policy brand_articles_update on public.brand_articles for update to authenticated
  using (public.is_brand_manager(brand_id) or public.is_admin())
  with check (public.is_brand_manager(brand_id) or public.is_admin());
create policy brand_articles_delete on public.brand_articles for delete to authenticated
  using (public.is_brand_manager(brand_id) or public.is_admin());

-- ---------------------------------------------------------------------------
-- Brand badges: manufacturers create badges and award them to their fans
-- ---------------------------------------------------------------------------
create table public.brand_badges (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 40),
  description text check (char_length(description) <= 200),
  icon text not null default 'ribbon',
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  unique (brand_id, name)
);
create table public.brand_badge_awards (
  badge_id uuid not null references public.brand_badges (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  awarded_by uuid references public.profiles (id) on delete set null,
  message text check (char_length(message) <= 200),
  awarded_at timestamptz not null default now(),
  primary key (badge_id, user_id)
);
create index brand_badge_awards_user_idx on public.brand_badge_awards (user_id, awarded_at desc);
alter table public.brand_badges enable row level security;
alter table public.brand_badge_awards enable row level security;
create policy brand_badges_read on public.brand_badges for select to authenticated using (true);
create policy brand_badges_write on public.brand_badges for insert to authenticated
  with check (created_by = auth.uid() and public.is_brand_manager(brand_id));
create policy brand_badges_update on public.brand_badges for update to authenticated
  using (public.is_brand_manager(brand_id) or public.is_admin());
create policy brand_badges_delete on public.brand_badges for delete to authenticated
  using (public.is_brand_manager(brand_id) or public.is_admin());
create policy brand_badge_awards_read on public.brand_badge_awards for select to authenticated using (true);
create policy brand_badge_awards_insert on public.brand_badge_awards for insert to authenticated
  with check (awarded_by = auth.uid()
              and public.is_brand_manager((select brand_id from public.brand_badges where id = badge_id)));
create policy brand_badge_awards_delete on public.brand_badge_awards for delete to authenticated
  using (public.is_admin() or public.is_brand_manager((select brand_id from public.brand_badges where id = badge_id)));

-- The people who smoke a brand the most (public check-ins only), for manufacturers to reward.
create or replace function public.brand_top_fans(b uuid, max_results int default 30)
returns table (user_id uuid, username text, display_name text, avatar_url text, account_type public.account_type,
               creator_status public.creator_status, checkins bigint, unique_cigars bigint, avg_rating numeric, last_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.username, p.display_name, p.avatar_url, p.account_type, p.creator_status,
         count(*), count(distinct ch.cigar_id), round(avg(ch.rating), 2), max(ch.created_at)
  from checkins ch
  join cigars c on c.id = ch.cigar_id
  join profiles p on p.id = ch.user_id
  where c.brand_id = b and ch.visibility = 'public'
    and p.id not in (select * from my_blocked_ids())
  group by p.id
  order by count(*) desc, avg(ch.rating) desc nulls last
  limit least(max_results, 100);
$$;

-- ---------------------------------------------------------------------------
-- Feed view: expose the author's account type
-- ---------------------------------------------------------------------------
create or replace view public.checkin_feed with (security_invoker = true) as
select ch.*,
       p.username, p.display_name, p.avatar_url, p.creator_status,
       c.brand_name, c.line as cigar_line, c.vitola as cigar_vitola, c.wrapper_shade, c.country as cigar_country,
       c.ring_gauge, c.length_in,
       v.name as venue_name, v.city as venue_city, v.region as venue_region,
       e.title as event_title,
       (select coalesce(json_agg(json_build_object('path', ph.path, 'position', ph.position) order by ph.position), '[]'::json)
          from public.checkin_photos ph where ph.checkin_id = ch.id) as photos,
       (select coalesce(json_agg(json_build_object('kind', pa.kind, 'name', pa.name)), '[]'::json)
          from public.checkin_pairings pa where pa.checkin_id = ch.id) as pairings,
       (select coalesce(json_agg(distinct cf.note), '[]'::json)
          from public.checkin_flavors cf where cf.checkin_id = ch.id) as flavor_notes,
       exists (select 1 from public.toasts t where t.target_kind = 'checkin' and t.target_id = ch.id
               and t.user_id = auth.uid()) as toasted_by_me,
       exists (select 1 from public.saves s where s.checkin_id = ch.id and s.user_id = auth.uid()) as saved_by_me,
       p.account_type
from public.checkins ch
join public.profiles p on p.id = ch.user_id
join public.cigar_list c on c.id = ch.cigar_id
left join public.venues v on v.id = ch.venue_id
left join public.events e on e.id = ch.event_id;

-- Reports can now also point at brand articles.
alter type public.target_kind add value if not exists 'brand_article';

-- Band (anilha) recognition log + barcode knowledge: reference barcodes, user-confirmed links.

-- ---------------------------------------------------------------------------
-- Band scans: each photo, what the AI read, what the user confirmed. This is the training set.
-- ---------------------------------------------------------------------------
create table public.band_scans (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  photo_path text,
  ai jsonb,
  candidate_ids uuid[] not null default '{}',
  chosen_cigar_id uuid references public.cigars(id) on delete set null,
  outcome text not null default 'pending' check (outcome in ('pending', 'confirmed', 'other', 'none')),
  created_at timestamptz not null default now()
);
create index band_scans_user_idx on public.band_scans (user_id, created_at desc);
alter table public.band_scans enable row level security;
create policy band_scans_select on public.band_scans for select to authenticated using (user_id = auth.uid() or public.is_admin());
create policy band_scans_insert on public.band_scans for insert to authenticated with check (user_id = auth.uid());
create policy band_scans_update on public.band_scans for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy band_scans_delete on public.band_scans for delete to authenticated using (user_id = auth.uid());

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('band-photos', 'band-photos', false, 8388608, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy band_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'band-photos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy band_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'band-photos' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
create policy band_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'band-photos' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

-- ---------------------------------------------------------------------------
-- Reference barcodes (e.g. the California unflavored tobacco list): code -> product name + maker
-- ---------------------------------------------------------------------------
create table public.barcode_catalog (
  code text primary key,              -- digits only, leading zeros removed
  name text not null,
  maker text,
  source text not null default 'utl_ca'
);
create index barcode_catalog_prefix_idx on public.barcode_catalog (left(code, 7));
alter table public.barcode_catalog enable row level security;
create policy barcode_catalog_read on public.barcode_catalog for select to authenticated using (true);

-- ---------------------------------------------------------------------------
-- User-confirmed links between a scanned code and a catalog cigar
-- ---------------------------------------------------------------------------
create table public.barcode_links (
  code text not null,                 -- digits only, leading zeros removed
  cigar_id uuid not null references public.cigars(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  trusted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (code, cigar_id, user_id)
);
create index barcode_links_code_idx on public.barcode_links (code);
alter table public.barcode_links enable row level security;
create policy barcode_links_read on public.barcode_links for select to authenticated using (true);
create policy barcode_links_insert on public.barcode_links for insert to authenticated with check (user_id = auth.uid());

-- A link is trusted at once when it comes from an admin, an expert or the brand's own manufacturer account.
create or replace function public.set_barcode_link_trust() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.code := ltrim(regexp_replace(new.code, '\D', '', 'g'), '0');
  new.user_id := auth.uid();
  new.trusted := public.is_admin()
    or public.my_account_type() = 'expert'
    or public.is_brand_manager((select brand_id from cigars where id = new.cigar_id));
  return new;
end $$;
create trigger barcode_links_trust before insert on public.barcode_links
  for each row execute function public.set_barcode_link_trust();

-- Cigars whose barcode matches: official list on the cigar, or a link confirmed by a trusted account or two different users.
create or replace function public.find_cigars_by_barcode(p_code text)
returns setof public.cigar_list
language sql stable set search_path = public as $$
  with c as (select ltrim(regexp_replace(p_code, '\D', '', 'g'), '0') as code)
  select cl.* from cigar_list cl, c
  where exists (select 1 from unnest(cl.barcodes) b where ltrim(regexp_replace(b, '\D', '', 'g'), '0') = c.code)
     or cl.id in (select cigar_id from barcode_links l where l.code = c.code
                  group by cigar_id having bool_or(trusted) or count(distinct user_id) >= 2)
  limit 5;
$$;

-- What we know about a code that is not linked yet: product name and maker (exact), or just the maker (same prefix).
create or replace function public.barcode_info(p_code text)
returns table (name text, maker text, exact boolean)
language sql stable set search_path = public as $$
  with c as (select ltrim(regexp_replace(p_code, '\D', '', 'g'), '0') as code)
  (select b.name, b.maker, true from barcode_catalog b, c where b.code = c.code limit 1)
  union all
  (select null::text, b.maker, false from barcode_catalog b, c
   where left(b.code, 7) = left(c.code, 7) and b.maker is not null
     and not exists (select 1 from barcode_catalog x where x.code = c.code)
   group by b.maker order by count(*) desc limit 1);
$$;

-- Candidate cigars for an AI reading of a band: brand/line/vitola text, best matches first.
create or replace function public.match_band(p_brand text, p_line text, p_vitola text)
returns setof public.cigar_list
language sql stable set search_path = public, extensions as $$
  with q as (
    select lower(unaccent(trim(concat_ws(' ', p_brand, p_line, p_vitola)))) as full_q,
           lower(unaccent(trim(concat_ws(' ', p_brand, p_line)))) as bl_q
  )
  select cl.* from cigar_list cl, q
  where q.full_q <> '' and (cl.search_text like '%' || q.bl_q || '%' or similarity(cl.search_text, q.full_q) > 0.15)
  order by (cl.search_text like '%' || q.bl_q || '%') desc, similarity(cl.search_text, q.full_q) desc, cl.rating_count desc
  limit 8;
$$;

grant execute on function public.find_cigars_by_barcode(text), public.barcode_info(text), public.match_band(text, text, text) to authenticated;

-- Longer pairing names (coffee: drink · method · roast · origin · extras) and "most paired with" grouped by the first part.
alter table public.checkin_pairings drop constraint if exists checkin_pairings_name_check;
alter table public.checkin_pairings add constraint checkin_pairings_name_check check (char_length(name) between 1 and 140);

create or replace function public.cigar_top_pairings(c uuid)
returns table (kind public.pairing_kind, name text, mentions bigint)
language sql stable security definer set search_path = public as $$
  select pa.kind, initcap(lower(split_part(pa.name, ' · ', 1))), count(*) as mentions
  from checkin_pairings pa join checkins ch on ch.id = pa.checkin_id
  where ch.cigar_id = c and ch.visibility = 'public'
  group by pa.kind, initcap(lower(split_part(pa.name, ' · ', 1)))
  order by mentions desc
  limit 6;
$$;

-- Boveda packs inside a humidor, with a replacement interval the user can change.
create table public.humidor_boveda (
  id uuid primary key default gen_random_uuid(),
  humidor_id uuid not null references public.humidors (id) on delete cascade,
  size_g smallint not null check (size_g in (8, 32, 60, 320)),
  rh smallint not null default 69 check (rh in (62, 65, 69, 72, 75, 84)),
  quantity smallint not null default 1 check (quantity between 1 and 50),
  installed_on date not null default current_date,
  replace_after_days int not null default 90 check (replace_after_days between 7 and 730),
  created_at timestamptz not null default now()
);
create index humidor_boveda_humidor_idx on public.humidor_boveda (humidor_id);
alter table public.humidor_boveda enable row level security;
create policy humidor_boveda_own on public.humidor_boveda for all to authenticated
  using (public.owns_humidor(humidor_id)) with check (public.owns_humidor(humidor_id));

-- Super posts (one highlighted post a day for verified influencers and manufacturers) and push notifications.

alter type public.target_kind add value if not exists 'super_post';

-- Notification preferences
alter table public.profiles
  add column if not exists notify_friends boolean not null default true,   -- check-ins from people I follow
  add column if not exists notify_creators boolean not null default true;  -- posts from followed influencers / manufacturers

-- Who may publish a super post
create or replace function public.can_super_post() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select account_type = 'manufacturer' or creator_status = 'verified' from profiles where id = auth.uid()), false);
$$;

create table public.super_posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  photo_path text,
  cigar_id uuid references public.cigars (id) on delete set null,
  post_day date not null default ((now() at time zone 'America/New_York')::date),
  created_at timestamptz not null default now(),
  unique (user_id, post_day)   -- one per day
);
create index super_posts_recent_idx on public.super_posts (created_at desc);
alter table public.super_posts enable row level security;

-- The day is always decided by the server
create or replace function public.super_post_defaults() returns trigger
language plpgsql as $$
begin
  new.post_day := (now() at time zone 'America/New_York')::date;
  new.created_at := now();
  return new;
end $$;
create trigger super_posts_defaults before insert on public.super_posts
  for each row execute function public.super_post_defaults();

create policy super_posts_read on public.super_posts for select to authenticated using (true);
create policy super_posts_insert on public.super_posts for insert to authenticated
  with check (user_id = auth.uid() and public.can_super_post());
create policy super_posts_delete on public.super_posts for delete to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- Super posts of the people I follow (and mine) from the last 48 hours, with author info
create or replace function public.feed_super_posts()
returns table (id uuid, user_id uuid, body text, photo_path text, cigar_id uuid, created_at timestamptz,
               username text, display_name text, avatar_url text, account_type public.account_type, creator_status public.creator_status)
language sql stable security invoker set search_path = public as $$
  select sp.id, sp.user_id, sp.body, sp.photo_path, sp.cigar_id, sp.created_at,
         p.username, p.display_name, p.avatar_url, p.account_type, p.creator_status
  from super_posts sp join profiles p on p.id = sp.user_id
  where sp.created_at > now() - interval '48 hours'
    and (sp.user_id = auth.uid() or exists (select 1 from follows f where f.follower_id = auth.uid() and f.followee_id = sp.user_id))
    and not exists (select 1 from blocks b where (b.blocker_id = auth.uid() and b.blocked_id = sp.user_id) or (b.blocker_id = sp.user_id and b.blocked_id = auth.uid()))
  order by sp.created_at desc
  limit 20;
$$;
grant execute on function public.feed_super_posts(), public.can_super_post() to authenticated;

-- Push tokens (one per device)
create table public.push_tokens (
  token text primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  platform text,
  updated_at timestamptz not null default now()
);
create index push_tokens_user_idx on public.push_tokens (user_id);
alter table public.push_tokens enable row level security;
create policy push_tokens_own on public.push_tokens for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
-- "Fã de" badges: the brands a user says they like, shown on their profile.
-- Only the brand NAME is shown (no logos), so no brand authorization is needed.
create table if not exists public.fan_brands (
  user_id uuid not null references public.profiles (id) on delete cascade,
  brand_id uuid not null references public.brands (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, brand_id)
);
alter table public.fan_brands enable row level security;
drop policy if exists fan_brands_read on public.fan_brands;
create policy fan_brands_read on public.fan_brands for select to authenticated using (true);
drop policy if exists fan_brands_write on public.fan_brands;
create policy fan_brands_write on public.fan_brands for insert to authenticated with check (user_id = auth.uid());
drop policy if exists fan_brands_delete on public.fan_brands;
create policy fan_brands_delete on public.fan_brands for delete to authenticated using (user_id = auth.uid());

create or replace function public.fan_brands_limit() returns trigger
language plpgsql as $$
begin
  if (select count(*) from public.fan_brands where user_id = new.user_id) >= 8 then
    raise exception 'FAN_BRANDS_LIMIT';
  end if;
  return new;
end $$;
drop trigger if exists fan_brands_limit on public.fan_brands;
create trigger fan_brands_limit before insert on public.fan_brands
  for each row execute function public.fan_brands_limit();
-- Subscriptions (via RevenueCat webhook) and plan limits.
-- Free: 5 AI band reads per month, 1 humidor, cannot create clubs. Pro: 100 AI reads per month, unlimited humidors, clubs.
-- Barcode scans never use AI and are unlimited for everyone.

create table if not exists public.plan_limits (
  plan text primary key check (plan in ('free', 'pro')),
  ai_scans_month int not null,
  max_humidors int,            -- null = unlimited
  can_create_clubs boolean not null
);
insert into public.plan_limits (plan, ai_scans_month, max_humidors, can_create_clubs) values
  ('free', 5, 1, false),
  ('pro', 100, null, true)
on conflict (plan) do nothing;
alter table public.plan_limits enable row level security;
drop policy if exists plan_limits_read on public.plan_limits;
create policy plan_limits_read on public.plan_limits for select to authenticated using (true);

-- Written only by the revenuecat-webhook edge function (service role); users can read their own row.
create table if not exists public.subscriptions (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  product_id text,
  store text,
  entitlement_active boolean not null default false,
  current_period_end timestamptz,
  will_renew boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table public.subscriptions enable row level security;
drop policy if exists subscriptions_read_own on public.subscriptions;
create policy subscriptions_read_own on public.subscriptions for select to authenticated using (user_id = auth.uid());

-- 'pro' for paying subscribers and for accounts that get everything by role (manufacturers, verified creators, admins).
create or replace function public.plan_of(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from subscriptions s where s.user_id = p_user and s.entitlement_active
                 and (s.current_period_end is null or s.current_period_end > now())) then 'pro'
    when exists (select 1 from profiles p where p.id = p_user
                 and (p.is_admin or p.account_type = 'manufacturer' or p.creator_status = 'verified')) then 'pro'
    else 'free'
  end;
$$;

-- Start of the current monthly quota period (calendar month, America/New_York).
create or replace function public.quota_period_start() returns timestamptz
language sql stable as $$
  select date_trunc('month', now() at time zone 'America/New_York') at time zone 'America/New_York';
$$;

-- What the app shows: plan, AI reads used this month and the limit.
create or replace function public.my_plan() returns table (plan text, ai_limit int, ai_used int, resets_at timestamptz, max_humidors int, can_create_clubs boolean, via_subscription boolean)
language sql stable security definer set search_path = public as $$
  with me as (select auth.uid() as id), pl as (select plan_of((select id from me)) as plan)
  select pl.plan, l.ai_scans_month,
    (select count(*)::int from band_scans b where b.user_id = (select id from me) and b.created_at >= quota_period_start()),
    (quota_period_start() at time zone 'America/New_York' + interval '1 month') at time zone 'America/New_York',
    l.max_humidors, l.can_create_clubs,
    exists (select 1 from subscriptions s where s.user_id = (select id from me) and s.entitlement_active
            and (s.current_period_end is null or s.current_period_end > now()))
  from pl join plan_limits l on l.plan = pl.plan;
$$;
grant execute on function public.my_plan() to authenticated;

-- Server-side limits for new humidors and clubs.
create or replace function public.enforce_humidor_limit() returns trigger
language plpgsql security definer set search_path = public as $$
declare lim int;
begin
  select l.max_humidors into lim from plan_limits l where l.plan = plan_of(new.user_id);
  if lim is not null and (select count(*) from humidors h where h.user_id = new.user_id) >= lim then
    raise exception 'PLAN_LIMIT_HUMIDORS';
  end if;
  return new;
end $$;
drop trigger if exists humidor_limit on public.humidors;
create trigger humidor_limit before insert on public.humidors for each row execute function public.enforce_humidor_limit();

create or replace function public.enforce_club_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not (select l.can_create_clubs from plan_limits l where l.plan = plan_of(new.created_by)) then
    raise exception 'PLAN_LIMIT_CLUBS';
  end if;
  return new;
end $$;
drop trigger if exists club_limit on public.clubs;
create trigger club_limit before insert on public.clubs for each row execute function public.enforce_club_limit();

-- Global switch: while 'pro_for_all' = 'true', every user gets Pro limits (alpha / test phase).
-- Turn off when the app goes public:
--   update public.app_settings set value = 'false' where key = 'pro_for_all';
create table if not exists public.app_settings (
  key text primary key,
  value text not null
);
alter table public.app_settings enable row level security;  -- no policies: only security-definer functions read it
insert into public.app_settings (key, value) values ('pro_for_all', 'true') on conflict (key) do nothing;

create or replace function public.plan_of(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from app_settings a where a.key = 'pro_for_all' and a.value = 'true') then 'pro'
    when exists (select 1 from subscriptions s where s.user_id = p_user and s.entitlement_active
                 and (s.current_period_end is null or s.current_period_end > now())) then 'pro'
    when exists (select 1 from profiles p where p.id = p_user
                 and (p.is_admin or p.account_type = 'manufacturer' or p.creator_status = 'verified')) then 'pro'
    else 'free'
  end;
$$;
-- Open posts: any user can post text + optional photo + optional YouTube/Vimeo link (max 3 per day, New York time).
-- Stored in club_posts with club_id = NULL, so toasts, comments, counters and reports keep working unchanged.
-- Also: Super Posts may now be long (the app truncates the display with "see more").

alter table public.club_posts alter column club_id drop not null;
alter table public.club_posts
  add column if not exists photo_path text,
  add column if not exists video_url text,
  add column if not exists post_day date;

alter table public.club_posts drop constraint if exists club_posts_check;
alter table public.club_posts add constraint club_posts_content_check
  check (body is not null or checkin_id is not null or photo_path is not null or video_url is not null);
alter table public.club_posts add constraint club_posts_video_check
  check (video_url is null or video_url ~* '^https://(www\.|m\.)?(youtube\.com|youtu\.be|vimeo\.com)/[^\s]+$');
create index if not exists club_posts_open_idx on public.club_posts (created_at desc) where club_id is null;

-- Daily limit (3) for open posts, decided by the server
create or replace function public.open_post_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare today date := (now() at time zone 'America/New_York')::date; n int;
begin
  if new.club_id is null then
    if new.checkin_id is not null then raise exception 'OPEN_POST_INVALID'; end if;
    new.post_day := today;
    select count(*) into n from club_posts where club_id is null and user_id = new.user_id and post_day = today;
    if n >= 3 then raise exception 'POST_LIMIT_DAY'; end if;
  end if;
  return new;
end $$;
drop trigger if exists club_posts_open_guard on public.club_posts;
create trigger club_posts_open_guard before insert on public.club_posts
  for each row execute function public.open_post_guard();

-- Policies: open posts are readable by everyone (except blocked pairs); anyone can create their own
drop policy if exists club_posts_read on public.club_posts;
create policy club_posts_read on public.club_posts for select to authenticated
  using ((club_id is null or public.can_see_club(club_id)) and not public.is_blocked_between(user_id, auth.uid()));
drop policy if exists club_posts_insert on public.club_posts;
create policy club_posts_insert on public.club_posts for insert to authenticated
  with check (user_id = auth.uid() and (club_id is null or public.club_role_of(club_id, auth.uid()) is not null));

-- Super Posts: allow long text (display is truncated in the app)
alter table public.super_posts drop constraint if exists super_posts_body_check;
alter table public.super_posts add constraint super_posts_body_check check (char_length(body) between 1 and 5000);
-- Long Ash — stock movements, richer tastings, duplicate-cigar tools (Dec 10, 2026)
-- Safe to run once in the Supabase SQL editor (after the 20261209 migrations).

-- ---------------------------------------------------------------------------
-- 1. Humidor stock movements
--    humidor_items stays "one row per lot" (acquired date, price, rest time).
--    Its quantity is now the sum of that lot's movements, so a wrong entry can
--    be fixed by editing the movement.
-- ---------------------------------------------------------------------------
alter table public.humidor_items add column if not exists rest_started_on date;
update public.humidor_items set rest_started_on = acquired_on where rest_started_on is null;
alter table public.humidor_items alter column rest_started_on set default current_date;
alter table public.humidor_items alter column rest_started_on set not null;

create table if not exists public.humidor_movements (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.humidor_items (id) on delete cascade,
  humidor_id uuid not null references public.humidors (id) on delete cascade,
  kind text not null check (kind in ('in', 'out')),
  quantity int not null check (quantity between 1 and 1000),
  moved_on date not null default current_date,
  reason text check (char_length(reason) <= 200),
  source text not null default 'manual' check (source in ('initial', 'manual', 'checkin')),
  checkin_id uuid references public.checkins (id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists humidor_movements_item_idx on public.humidor_movements (item_id, moved_on desc, created_at desc);
create index if not exists humidor_movements_humidor_idx on public.humidor_movements (humidor_id, moved_on desc);
alter table public.humidor_movements enable row level security;
drop policy if exists humidor_movements_own on public.humidor_movements;
create policy humidor_movements_own on public.humidor_movements for all to authenticated
  using (public.owns_humidor(humidor_id)) with check (public.owns_humidor(humidor_id));

-- The humidor of a movement is always the humidor of its lot (the client cannot choose another one).
create or replace function public.movement_before() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select humidor_id into new.humidor_id from public.humidor_items where id = new.item_id;
  if new.humidor_id is null then raise exception 'ITEM_NOT_FOUND' using errcode = 'P0001'; end if;
  return new;
end $$;
drop trigger if exists humidor_movements_before on public.humidor_movements;
create trigger humidor_movements_before before insert or update on public.humidor_movements
  for each row execute function public.movement_before();

-- Rest ("estabilização") clock of a lot: the purchase day, or the latest manual entry, whichever is later.
create or replace function public.lot_rest_start(it uuid, acquired date) returns date
language sql stable security definer set search_path = public as $$
  select greatest(acquired, coalesce((select max(moved_on) from public.humidor_movements
                                       where item_id = it and kind = 'in' and source = 'manual'), acquired));
$$;

-- Quantity of a lot = entries − exits. A new entry restarts the rest clock.
create or replace function public.movement_after() returns trigger
language plpgsql security definer set search_path = public as $$
declare it uuid; q int;
begin
  for it in
    select distinct x from unnest(array[
      case when tg_op <> 'INSERT' then old.item_id end,
      case when tg_op <> 'DELETE' then new.item_id end]) as x
    where x is not null
  loop
    select coalesce(sum(case kind when 'in' then quantity else -quantity end), 0) into q
      from public.humidor_movements where item_id = it;
    if q < 0 then raise exception 'NEGATIVE_STOCK' using errcode = 'P0001'; end if;
    perform set_config('longash.stock', 'on', true);
    update public.humidor_items set quantity = q, rest_started_on = public.lot_rest_start(it, acquired_on) where id = it;
    perform set_config('longash.stock', 'off', true);
  end loop;
  -- editing the date of the first entry corrects the purchase date
  if tg_op = 'UPDATE' and new.source = 'initial' and new.moved_on is distinct from old.moved_on then
    update public.humidor_items set acquired_on = new.moved_on where id = new.item_id and acquired_on <> new.moved_on;
  end if;
  return null;
end $$;
drop trigger if exists humidor_movements_after on public.humidor_movements;
create trigger humidor_movements_after after insert or update or delete on public.humidor_movements
  for each row execute function public.movement_after();

-- Every new lot gets its first movement automatically (dated on the purchase day).
create or replace function public.item_before_insert() returns trigger
language plpgsql as $$
begin
  new.rest_started_on := new.acquired_on;
  return new;
end $$;
drop trigger if exists humidor_items_before_insert on public.humidor_items;
create trigger humidor_items_before_insert before insert on public.humidor_items
  for each row execute function public.item_before_insert();

create or replace function public.item_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.quantity > 0 then
    insert into public.humidor_movements (item_id, humidor_id, kind, quantity, moved_on, source)
    values (new.id, new.humidor_id, 'in', new.quantity, new.acquired_on, 'initial');
  end if;
  return null;
end $$;
drop trigger if exists humidor_items_after_insert on public.humidor_items;
create trigger humidor_items_after_insert after insert on public.humidor_items
  for each row execute function public.item_after_insert();

-- Backfill: one "initial" entry per existing lot (before the guard below is switched on).
insert into public.humidor_movements (item_id, humidor_id, kind, quantity, moved_on, source)
select i.id, i.humidor_id, 'in', i.quantity, i.acquired_on, 'initial'
from public.humidor_items i
where i.quantity > 0 and not exists (select 1 from public.humidor_movements m where m.item_id = i.id);

create or replace function public.item_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.acquired_on is distinct from old.acquired_on then
    new.rest_started_on := public.lot_rest_start(new.id, new.acquired_on);
  end if;
  return new;
end $$;
drop trigger if exists humidor_items_before_update on public.humidor_items;
create trigger humidor_items_before_update before update on public.humidor_items
  for each row execute function public.item_before_update();

create or replace function public.item_after_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.acquired_on is distinct from old.acquired_on then
    update public.humidor_movements set moved_on = new.acquired_on
      where item_id = new.id and source = 'initial' and moved_on <> new.acquired_on;
  end if;
  return null;
end $$;
drop trigger if exists humidor_items_after_update on public.humidor_items;
create trigger humidor_items_after_update after update on public.humidor_items
  for each row execute function public.item_after_update();

-- From now on the app cannot change a quantity directly, only through movements.
create or replace function public.item_guard_quantity() returns trigger
language plpgsql as $$
begin
  if new.quantity is distinct from old.quantity
     and coalesce(current_setting('longash.stock', true), 'off') <> 'on'
     and auth.uid() is not null then
    raise exception 'USE_MOVEMENTS' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists humidor_items_guard on public.humidor_items;
create trigger humidor_items_guard before update on public.humidor_items
  for each row execute function public.item_guard_quantity();

-- ---------------------------------------------------------------------------
-- 2. Richer tasting: pairing per third, cold draw, cut and lighting
-- ---------------------------------------------------------------------------
alter table public.checkin_pairings add column if not exists thirds smallint[] not null default '{}';
alter table public.checkin_pairings drop constraint if exists checkin_pairings_thirds_check;
alter table public.checkin_pairings add constraint checkin_pairings_thirds_check
  check (thirds <@ array[1, 2, 3]::smallint[]);

-- Flavor notes now also exist for the cold draw (third = 4, "before lighting").
alter table public.checkin_flavors drop constraint if exists checkin_flavors_third_check;
alter table public.checkin_flavors add constraint checkin_flavors_third_check check (third between 0 and 4);

alter table public.checkins add column if not exists cold_draw_flow text;
alter table public.checkins add column if not exists cold_draw_note text;
alter table public.checkins add column if not exists cut_type text;
alter table public.checkins add column if not exists light_method text;
alter table public.checkins drop constraint if exists checkins_cold_draw_flow_check;
alter table public.checkins add constraint checkins_cold_draw_flow_check check (cold_draw_flow in ('tight', 'ideal', 'loose'));
alter table public.checkins drop constraint if exists checkins_cold_draw_note_check;
alter table public.checkins add constraint checkins_cold_draw_note_check check (char_length(cold_draw_note) <= 300);
alter table public.checkins drop constraint if exists checkins_cut_type_check;
alter table public.checkins add constraint checkins_cut_type_check check (char_length(cut_type) <= 60);
alter table public.checkins drop constraint if exists checkins_light_method_check;
alter table public.checkins add constraint checkins_light_method_check check (char_length(light_method) <= 60);

-- ---------------------------------------------------------------------------
-- 3. Duplicate cigars (admin only): find them, and merge one into another
--    without losing any user's check-ins, humidor stock, wishlist or scans.
-- ---------------------------------------------------------------------------
create or replace function public.cigar_duplicate_candidates()
returns table (
  group_key text, group_size int, cigar_id uuid, brand text, line text, vitola text, length_in numeric, ring_gauge int,
  wrapper text, country text, barcodes text[], checkins bigint, humidor_lots bigint, approved boolean, created_at timestamptz
)
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  return query
  with k as (
    select c.*, b.name as brand_name,
           regexp_replace(lower(unaccent(b.name || '|' || c.line || '|' || coalesce(c.vitola, ''))), '[^a-z0-9|]+', '', 'g') as gkey
    from public.cigars c join public.brands b on b.id = c.brand_id
  ), g as (
    select gkey, count(*) as n from k group by gkey having count(*) > 1
  )
  select k.gkey, g.n::int, k.id, k.brand_name, k.line, k.vitola, k.length_in, k.ring_gauge, k.wrapper, k.country, k.barcodes,
         (select count(*) from public.checkins ch where ch.cigar_id = k.id),
         (select count(*) from public.humidor_items hi where hi.cigar_id = k.id),
         k.approved, k.created_at
  from k join g using (gkey)
  order by k.gkey, k.created_at;
end $$;

create or replace function public.merge_cigars(keep uuid, drop_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare moved_checkins int; moved_lots int; u uuid;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  if keep = drop_id then raise exception 'SAME_CIGAR' using errcode = 'P0001'; end if;
  if not exists (select 1 from public.cigars where id = keep) or not exists (select 1 from public.cigars where id = drop_id) then
    raise exception 'CIGAR_NOT_FOUND' using errcode = 'P0001';
  end if;

  update public.checkins set cigar_id = keep where cigar_id = drop_id;
  get diagnostics moved_checkins = row_count;
  update public.humidor_items set cigar_id = keep where cigar_id = drop_id;
  get diagnostics moved_lots = row_count;

  -- keys that would collide with a row the user already has on the kept cigar
  delete from public.wishlist w where w.cigar_id = drop_id
    and exists (select 1 from public.wishlist x where x.user_id = w.user_id and x.cigar_id = keep);
  update public.wishlist set cigar_id = keep where cigar_id = drop_id;
  delete from public.barcode_links b where b.cigar_id = drop_id
    and exists (select 1 from public.barcode_links x where x.code = b.code and x.user_id = b.user_id and x.cigar_id = keep);
  update public.barcode_links set cigar_id = keep where cigar_id = drop_id;

  update public.creator_links set cigar_id = keep where cigar_id = drop_id;
  update public.super_posts set cigar_id = keep where cigar_id = drop_id;
  update public.brand_articles set cigar_id = keep where cigar_id = drop_id;
  update public.band_scans set chosen_cigar_id = keep where chosen_cigar_id = drop_id;
  update public.band_scans set candidate_ids = array_replace(candidate_ids, drop_id, keep) where drop_id = any (candidate_ids);

  -- the kept cigar inherits barcodes and any specification it was missing
  update public.cigars k set
    barcodes = (select coalesce(array_agg(distinct x), '{}') from unnest(k.barcodes || d.barcodes) x),
    length_in = coalesce(k.length_in, d.length_in), ring_gauge = coalesce(k.ring_gauge, d.ring_gauge),
    wrapper = coalesce(k.wrapper, d.wrapper), wrapper_shade = coalesce(k.wrapper_shade, d.wrapper_shade),
    binder = coalesce(k.binder, d.binder), filler = coalesce(k.filler, d.filler), country = coalesce(k.country, d.country),
    image_url = coalesce(k.image_url, d.image_url)
  from public.cigars d where k.id = keep and d.id = drop_id;

  delete from public.cigars where id = drop_id;

  perform public.refresh_cigar_stats(keep);
  for u in select distinct user_id from public.checkins where cigar_id = keep loop
    perform public.refresh_user_stats(u);
  end loop;
  return jsonb_build_object('kept', keep, 'removed', drop_id, 'checkins_moved', moved_checkins, 'humidor_lots_moved', moved_lots);
end $$;

revoke all on function public.merge_cigars(uuid, uuid) from public, anon;
revoke all on function public.cigar_duplicate_candidates() from public, anon;
grant execute on function public.merge_cigars(uuid, uuid) to authenticated;
grant execute on function public.cigar_duplicate_candidates() to authenticated;
-- Long Ash — Dec 10, 2026 (part 2)
-- Several cuts per cigar, coconut + note suggestions, humidor currency, moving cigars between humidors,
-- moderator alerts, points program + shop (Pro months and badges), post translations cache.
-- Run once in the Supabase SQL editor, after 20261210000001.

-- ---------------------------------------------------------------------------
-- 1. Several cuts during one smoke: [{"thirds":[1],"cut":"straight"},{"thirds":[2,3],"cut":"v_cut"}]
-- ---------------------------------------------------------------------------
alter table public.checkins add column if not exists cut_plan jsonb not null default '[]'::jsonb;
alter table public.checkins drop constraint if exists checkins_cut_plan_check;
alter table public.checkins add constraint checkins_cut_plan_check
  check (jsonb_typeof(cut_plan) = 'array' and jsonb_array_length(cut_plan) <= 6);

-- ---------------------------------------------------------------------------
-- 2. Flavor notes: coconut, and users can suggest new ones
-- ---------------------------------------------------------------------------
insert into public.flavor_notes (code, family, label_en, label_pt, label_es) values
  ('coconut', 'sweet', 'Coconut', 'Coco', 'Coco')
on conflict (code) do nothing;

create table if not exists public.flavor_suggestions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  label text not null check (char_length(label) between 2 and 40),
  family text references public.flavor_families (code),
  status text not null default 'pending' check (status in ('pending', 'accepted', 'rejected')),
  created_at timestamptz not null default now()
);
alter table public.flavor_suggestions enable row level security;
drop policy if exists flavor_suggestions_insert on public.flavor_suggestions;
create policy flavor_suggestions_insert on public.flavor_suggestions for insert to authenticated
  with check (user_id = auth.uid() and status = 'pending');
drop policy if exists flavor_suggestions_read on public.flavor_suggestions;
create policy flavor_suggestions_read on public.flavor_suggestions for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
drop policy if exists flavor_suggestions_admin on public.flavor_suggestions;
create policy flavor_suggestions_admin on public.flavor_suggestions for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists flavor_suggestions_admin_del on public.flavor_suggestions;
create policy flavor_suggestions_admin_del on public.flavor_suggestions for delete to authenticated
  using (public.is_admin());

-- ---------------------------------------------------------------------------
-- 3. Currency per humidor
-- ---------------------------------------------------------------------------
alter table public.humidors add column if not exists currency text not null default 'USD';
alter table public.humidors drop constraint if exists humidors_currency_check;
alter table public.humidors add constraint humidors_currency_check
  check (currency in ('USD', 'BRL', 'EUR', 'GBP', 'CAD', 'MXN', 'CHF', 'JPY', 'CUP', 'DOP', 'NIO', 'HNL'));

-- ---------------------------------------------------------------------------
-- 4. Move cigars between humidors
--    The source lot gets an "out" movement; the destination gets its own lot (same cigar, price, purchase date)
--    with an "in" movement today. The rest clock restarts there, with the days the user chose (default 0).
-- ---------------------------------------------------------------------------
alter table public.humidor_movements drop constraint if exists humidor_movements_source_check;
alter table public.humidor_movements add constraint humidor_movements_source_check
  check (source in ('initial', 'manual', 'checkin', 'move'));

create or replace function public.lot_rest_start(it uuid, acquired date) returns date
language sql stable security definer set search_path = public as $$
  select greatest(acquired, coalesce((select max(moved_on) from public.humidor_movements
                                       where item_id = it and kind = 'in' and source in ('manual', 'move')), acquired));
$$;

create or replace function public.move_lot(p_item uuid, p_dest uuid, p_qty int, p_rest_days int default 0, p_on date default current_date)
returns uuid
language plpgsql security definer set search_path = public as $$
declare src public.humidor_items; new_id uuid; note text;
begin
  select * into src from public.humidor_items where id = p_item;
  if src.id is null or not public.owns_humidor(src.humidor_id) or not public.owns_humidor(p_dest) then
    raise exception 'NOT_ALLOWED' using errcode = 'P0001';
  end if;
  if src.humidor_id = p_dest then raise exception 'SAME_HUMIDOR' using errcode = 'P0001'; end if;
  if p_qty < 1 or p_qty > src.quantity then raise exception 'NEGATIVE_STOCK' using errcode = 'P0001'; end if;
  if p_rest_days < 0 or p_rest_days > 3650 then raise exception 'BAD_REST' using errcode = 'P0001'; end if;

  select 'Moved to ' || h.name into note from public.humidors h where h.id = p_dest;
  insert into public.humidor_movements (item_id, humidor_id, kind, quantity, moved_on, reason, source)
  values (src.id, src.humidor_id, 'out', p_qty, p_on, note, 'move');

  insert into public.humidor_items (humidor_id, cigar_id, quantity, acquired_on, rest_days, price_each, notes)
  values (p_dest, src.cigar_id, 0, src.acquired_on, p_rest_days, src.price_each, src.notes)
  returning id into new_id;
  select 'Moved from ' || h.name into note from public.humidors h where h.id = src.humidor_id;
  insert into public.humidor_movements (item_id, humidor_id, kind, quantity, moved_on, reason, source)
  values (new_id, p_dest, 'in', p_qty, p_on, note, 'move');
  return new_id;
end $$;
revoke all on function public.move_lot(uuid, uuid, int, int, date) from public, anon;
grant execute on function public.move_lot(uuid, uuid, int, int, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Moderator alerts: every cigar added or edited is logged (and pushed to admins by the send-push function)
-- ---------------------------------------------------------------------------
create table if not exists public.cigar_changes (
  id uuid primary key default gen_random_uuid(),
  cigar_id uuid references public.cigars (id) on delete cascade,
  kind text not null check (kind in ('added', 'edited')),
  changed_by uuid references public.profiles (id) on delete set null,
  changed_fields text[] not null default '{}',
  reviewed boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists cigar_changes_open_idx on public.cigar_changes (created_at desc) where not reviewed;
alter table public.cigar_changes enable row level security;
drop policy if exists cigar_changes_admin on public.cigar_changes;
create policy cigar_changes_admin on public.cigar_changes for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create or replace function public.log_cigar_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare f text[] := '{}';
begin
  -- imports and edits made in the SQL editor (no signed-in user) are not logged
  if auth.uid() is null then return null; end if;
  if tg_op = 'INSERT' then
    insert into public.cigar_changes (cigar_id, kind, changed_by) values (new.id, 'added', auth.uid());
    return null;
  end if;
  if new.brand_id is distinct from old.brand_id then f := array_append(f, 'brand'); end if;
  if new.line is distinct from old.line then f := array_append(f, 'line'); end if;
  if new.vitola is distinct from old.vitola then f := array_append(f, 'vitola'); end if;
  if new.length_in is distinct from old.length_in or new.ring_gauge is distinct from old.ring_gauge then f := array_append(f, 'size'); end if;
  if new.wrapper is distinct from old.wrapper or new.binder is distinct from old.binder or new.filler is distinct from old.filler then f := array_append(f, 'blend'); end if;
  if new.country is distinct from old.country then f := array_append(f, 'country'); end if;
  if new.strength is distinct from old.strength then f := array_append(f, 'strength'); end if;
  if new.status is distinct from old.status then f := array_append(f, 'status'); end if;
  if new.barcodes is distinct from old.barcodes then f := array_append(f, 'barcodes'); end if;
  if new.image_url is distinct from old.image_url then f := array_append(f, 'image'); end if;
  if array_length(f, 1) is not null then
    insert into public.cigar_changes (cigar_id, kind, changed_by, changed_fields) values (new.id, 'edited', auth.uid(), f);
  end if;
  return null;
end $$;
drop trigger if exists cigars_log_change on public.cigars;
create trigger cigars_log_change after insert or update on public.cigars
  for each row execute function public.log_cigar_change();

-- ---------------------------------------------------------------------------
-- 6. Points program
--    Everything is configurable by admins: points per action (0 and inactive until you decide),
--    daily cap per action (anti-farming), and the shop (Pro months, badges).
-- ---------------------------------------------------------------------------
create table if not exists public.point_rules (
  action text primary key check (action in ('cigar_added', 'post', 'checkin')),
  points int not null default 0 check (points >= 0),
  daily_cap int check (daily_cap > 0),       -- max rewarded actions per user per day (New York time); null = no cap
  active boolean not null default false,
  label_en text not null, label_pt text not null, label_es text not null
);
insert into public.point_rules (action, points, daily_cap, active, label_en, label_pt, label_es) values
  ('cigar_added', 0, 10, false, 'Add a new cigar (when approved)', 'Cadastrar um charuto novo (quando aprovado)', 'Añadir un puro nuevo (al aprobarse)'),
  ('post',        0, 3,  false, 'Publish a post',                  'Publicar um post',                           'Publicar una publicación'),
  ('checkin',     0, 5,  false, 'Check in a cigar',                'Fazer check-in de um charuto',               'Hacer check-in de un puro')
on conflict (action) do nothing;

create table if not exists public.point_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  action text not null,                     -- a rule action, or 'redeem' / 'adjust'
  points int not null,                      -- positive = earned, negative = spent
  ref_id uuid,                              -- the cigar / post / check-in / reward behind it
  note text,
  created_at timestamptz not null default now(),
  day date not null default ((now() at time zone 'America/New_York')::date)
);
create index if not exists point_ledger_user_idx on public.point_ledger (user_id, created_at desc);
create unique index if not exists point_ledger_once on public.point_ledger (user_id, action, ref_id)
  where ref_id is not null and points > 0;

create table if not exists public.rewards (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('pro_months', 'badge')),
  months int check (months between 1 and 12),
  badge_code text references public.badges (code) on delete cascade,
  cost_points int check (cost_points > 0),         -- null = not sold for points
  price_cents int check (price_cents > 0),         -- null = not sold for money (money purchases go through the store, not built yet)
  active boolean not null default false,
  created_at timestamptz not null default now(),
  check ((kind = 'pro_months' and months is not null and badge_code is null)
      or (kind = 'badge' and badge_code is not null and months is null))
);
insert into public.rewards (kind, months, cost_points, active)
select 'pro_months', 1, 1000, false
where not exists (select 1 from public.rewards where kind = 'pro_months' and months = 1);

-- Granted Pro time (separate from RevenueCat subscriptions, which the webhook rewrites)
create table if not exists public.pro_grants (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  source text not null default 'points',
  created_at timestamptz not null default now()
);
create index if not exists pro_grants_user_idx on public.pro_grants (user_id, ends_at desc);

-- Badges can be sold
alter table public.badges add column if not exists exclusive boolean not null default false;

alter table public.point_rules enable row level security;
alter table public.point_ledger enable row level security;
alter table public.rewards enable row level security;
alter table public.pro_grants enable row level security;
drop policy if exists point_rules_read on public.point_rules;
create policy point_rules_read on public.point_rules for select to authenticated using (true);
drop policy if exists point_rules_admin on public.point_rules;
create policy point_rules_admin on public.point_rules for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists point_ledger_read on public.point_ledger;
create policy point_ledger_read on public.point_ledger for select to authenticated using (user_id = auth.uid() or public.is_admin());
drop policy if exists rewards_read on public.rewards;
create policy rewards_read on public.rewards for select to authenticated using (active or public.is_admin());
drop policy if exists rewards_admin on public.rewards;
create policy rewards_admin on public.rewards for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists pro_grants_read on public.pro_grants;
create policy pro_grants_read on public.pro_grants for select to authenticated using (user_id = auth.uid() or public.is_admin());

-- Granted months count as Pro
create or replace function public.plan_of(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from app_settings a where a.key = 'pro_for_all' and a.value = 'true') then 'pro'
    when exists (select 1 from subscriptions s where s.user_id = p_user and s.entitlement_active
                 and (s.current_period_end is null or s.current_period_end > now())) then 'pro'
    when exists (select 1 from pro_grants g where g.user_id = p_user and g.starts_at <= now() and g.ends_at > now()) then 'pro'
    when exists (select 1 from profiles p where p.id = p_user
                 and (p.is_admin or p.account_type = 'manufacturer' or p.creator_status = 'verified')) then 'pro'
    else 'free'
  end;
$$;

create or replace function public.points_balance(p_user uuid) returns int
language sql stable security definer set search_path = public as $$
  select coalesce(sum(points), 0)::int from public.point_ledger where user_id = p_user;
$$;
create or replace function public.my_points() returns int
language sql stable security definer set search_path = public as $$
  select public.points_balance(auth.uid());
$$;
grant execute on function public.my_points() to authenticated;

-- Gives the points of an action, once per item, respecting the daily cap.
create or replace function public.award_points(p_user uuid, p_action text, p_ref uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r public.point_rules; today date := (now() at time zone 'America/New_York')::date;
begin
  if p_user is null then return; end if;
  select * into r from public.point_rules where action = p_action;
  if r.action is null or not r.active or r.points <= 0 then return; end if;
  if r.daily_cap is not null and
     (select count(*) from public.point_ledger where user_id = p_user and action = p_action and day = today and points > 0) >= r.daily_cap then
    return;
  end if;
  insert into public.point_ledger (user_id, action, points, ref_id) values (p_user, p_action, r.points, p_ref)
  on conflict do nothing;
end $$;

-- Cigar: points when it is approved (so unreviewed junk earns nothing)
create or replace function public.points_for_cigar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.approved and new.created_by is not null and (tg_op = 'INSERT' or not old.approved) then
    perform public.award_points(new.created_by, 'cigar_added', new.id);
  end if;
  return null;
end $$;
drop trigger if exists cigars_points on public.cigars;
create trigger cigars_points after insert or update of approved on public.cigars
  for each row execute function public.points_for_cigar();

create or replace function public.points_for_post() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- club posts that only share a check-in earn nothing (the check-in already did)
  if new.checkin_id is null then perform public.award_points(new.user_id, 'post', new.id); end if;
  return null;
end $$;
drop trigger if exists club_posts_points on public.club_posts;
create trigger club_posts_points after insert on public.club_posts
  for each row execute function public.points_for_post();

create or replace function public.points_for_super_post() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.award_points(new.user_id, 'post', new.id);
  return null;
end $$;
drop trigger if exists super_posts_points on public.super_posts;
create trigger super_posts_points after insert on public.super_posts
  for each row execute function public.points_for_super_post();

create or replace function public.points_for_checkin() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.award_points(new.user_id, 'checkin', new.id);
  return null;
end $$;
drop trigger if exists checkins_points on public.checkins;
create trigger checkins_points after insert on public.checkins
  for each row execute function public.points_for_checkin();

-- Spend points: Pro months or a badge
create or replace function public.redeem_reward(p_reward uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.rewards; me uuid := auth.uid(); bal int; start_at timestamptz;
begin
  if me is null then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  select * into r from public.rewards where id = p_reward and active and cost_points is not null;
  if r.id is null then raise exception 'REWARD_NOT_FOUND' using errcode = 'P0001'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  bal := public.points_balance(me);
  if bal < r.cost_points then raise exception 'NOT_ENOUGH_POINTS' using errcode = 'P0001'; end if;
  if r.kind = 'badge' and exists (select 1 from public.user_badges where user_id = me and badge_code = r.badge_code) then
    raise exception 'ALREADY_OWNED' using errcode = 'P0001';
  end if;

  insert into public.point_ledger (user_id, action, points, ref_id, note) values (me, 'redeem', -r.cost_points, r.id, r.kind);
  if r.kind = 'pro_months' then
    select greatest(now(), coalesce(max(ends_at), now())) into start_at from public.pro_grants where user_id = me;
    insert into public.pro_grants (user_id, starts_at, ends_at, source)
    values (me, start_at, start_at + make_interval(months => r.months), 'points');
  else
    insert into public.user_badges (user_id, badge_code) values (me, r.badge_code);
  end if;
  return jsonb_build_object('balance', bal - r.cost_points, 'kind', r.kind);
end $$;
revoke all on function public.redeem_reward(uuid) from public, anon;
grant execute on function public.redeem_reward(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 7. Translations of user posts (cache; written by the translate-post edge function)
-- ---------------------------------------------------------------------------
create table if not exists public.post_translations (
  kind text not null check (kind in ('club_post', 'super_post')),
  post_id uuid not null,
  lang text not null check (lang in ('en', 'pt', 'es')),
  body text not null,
  requested_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (kind, post_id, lang)
);
alter table public.post_translations enable row level security;   -- no policies: only the edge function (service role) reads/writes

-- ---------------------------------------------------------------------------
-- 8. Admin: accept a suggested flavor note into a family (code = slug of the text; labels start equal, edit later if needed)
-- ---------------------------------------------------------------------------
create or replace function public.accept_flavor_suggestion(p_id uuid, p_family text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare s public.flavor_suggestions; c text;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  select * into s from public.flavor_suggestions where id = p_id and status = 'pending';
  if s.id is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  c := trim(both '_' from regexp_replace(lower(unaccent(s.label)), '[^a-z0-9]+', '_', 'g'));
  if c = '' then raise exception 'BAD_LABEL' using errcode = 'P0001'; end if;
  insert into public.flavor_notes (code, family, label_en, label_pt, label_es) values (c, p_family, s.label, s.label, s.label)
  on conflict (code) do nothing;
  update public.flavor_suggestions set status = 'accepted', family = p_family where id = p_id;
  return c;
end $$;
revoke all on function public.accept_flavor_suggestion(uuid, text) from public, anon;
grant execute on function public.accept_flavor_suggestion(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 9. Duplicate tools also work from the Supabase SQL editor (no signed-in user there). Signed-in users still need to be admins.
-- ---------------------------------------------------------------------------
create or replace function public.cigar_duplicate_candidates()
returns table (
  group_key text, group_size int, cigar_id uuid, brand text, line text, vitola text, length_in numeric, ring_gauge int,
  wrapper text, country text, barcodes text[], checkins bigint, humidor_lots bigint, approved boolean, created_at timestamptz
)
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if auth.uid() is not null and not public.is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  return query
  with k as (
    select c.*, b.name as brand_name,
           regexp_replace(lower(unaccent(b.name || '|' || c.line || '|' || coalesce(c.vitola, ''))), '[^a-z0-9|]+', '', 'g') as gkey
    from public.cigars c join public.brands b on b.id = c.brand_id
  ), g as (
    select gkey, count(*) as n from k group by gkey having count(*) > 1
  )
  select k.gkey, g.n::int, k.id, k.brand_name, k.line, k.vitola, k.length_in, k.ring_gauge, k.wrapper, k.country, k.barcodes,
         (select count(*) from public.checkins ch where ch.cigar_id = k.id),
         (select count(*) from public.humidor_items hi where hi.cigar_id = k.id),
         k.approved, k.created_at
  from k join g using (gkey)
  order by k.gkey, k.created_at;
end $$;

create or replace function public.merge_cigars(keep uuid, drop_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare moved_checkins int; moved_lots int; u uuid;
begin
  if auth.uid() is not null and not public.is_admin() then raise exception 'NOT_ALLOWED' using errcode = 'P0001'; end if;
  if keep = drop_id then raise exception 'SAME_CIGAR' using errcode = 'P0001'; end if;
  if not exists (select 1 from public.cigars where id = keep) or not exists (select 1 from public.cigars where id = drop_id) then
    raise exception 'CIGAR_NOT_FOUND' using errcode = 'P0001';
  end if;

  update public.checkins set cigar_id = keep where cigar_id = drop_id;
  get diagnostics moved_checkins = row_count;
  update public.humidor_items set cigar_id = keep where cigar_id = drop_id;
  get diagnostics moved_lots = row_count;

  -- keys that would collide with a row the user already has on the kept cigar
  delete from public.wishlist w where w.cigar_id = drop_id
    and exists (select 1 from public.wishlist x where x.user_id = w.user_id and x.cigar_id = keep);
  update public.wishlist set cigar_id = keep where cigar_id = drop_id;
  delete from public.barcode_links b where b.cigar_id = drop_id
    and exists (select 1 from public.barcode_links x where x.code = b.code and x.user_id = b.user_id and x.cigar_id = keep);
  update public.barcode_links set cigar_id = keep where cigar_id = drop_id;

  update public.creator_links set cigar_id = keep where cigar_id = drop_id;
  update public.super_posts set cigar_id = keep where cigar_id = drop_id;
  update public.brand_articles set cigar_id = keep where cigar_id = drop_id;
  update public.band_scans set chosen_cigar_id = keep where chosen_cigar_id = drop_id;
  update public.band_scans set candidate_ids = array_replace(candidate_ids, drop_id, keep) where drop_id = any (candidate_ids);

  -- the kept cigar inherits barcodes and any specification it was missing
  update public.cigars k set
    barcodes = (select coalesce(array_agg(distinct x), '{}') from unnest(k.barcodes || d.barcodes) x),
    length_in = coalesce(k.length_in, d.length_in), ring_gauge = coalesce(k.ring_gauge, d.ring_gauge),
    wrapper = coalesce(k.wrapper, d.wrapper), wrapper_shade = coalesce(k.wrapper_shade, d.wrapper_shade),
    binder = coalesce(k.binder, d.binder), filler = coalesce(k.filler, d.filler), country = coalesce(k.country, d.country),
    image_url = coalesce(k.image_url, d.image_url)
  from public.cigars d where k.id = keep and d.id = drop_id;

  delete from public.cigars where id = drop_id;

  perform public.refresh_cigar_stats(keep);
  for u in select distinct user_id from public.checkins where cigar_id = keep loop
    perform public.refresh_user_stats(u);
  end loop;
  return jsonb_build_object('kept', keep, 'removed', drop_id, 'checkins_moved', moved_checkins, 'humidor_lots_moved', moved_lots);
end $$;


-- ==== 20261211000001_badges_points_seed.sql ====
-- Long Ash — Dec 11, 2026: more badges (earned automatically + exclusive ones for the points shop).
-- Safe to run more than once. Does NOT turn the points program on (see supabase/ativar_pontos.sql for the proposed values).

-- ---------------------------------------------------------------------------
-- 1. New badges
-- ---------------------------------------------------------------------------
insert into public.badges (code, label_en, label_pt, label_es, description_en, description_pt, description_es, icon, exclusive) values
  -- earned automatically
  ('cataloger',      'Cataloger',        'Catalogador',        'Catalogador',
   'Added a cigar that was approved.', 'Cadastrou um charuto que foi aprovado.', 'Añadió un puro que fue aprobado.', 'library', false),
  ('curator',        'Curator',          'Curador',            'Curador',
   '10 approved cigars added.', '10 charutos cadastrados e aprovados.', '10 puros añadidos y aprobados.', 'albums', false),
  ('storyteller',    'Storyteller',      'Contador de Histórias', 'Narrador',
   '10 posts published.', '10 posts publicados.', '10 publicaciones.', 'chatbubbles', false),
  ('brand_explorer', 'Brand Explorer',   'Explorador de Marcas', 'Explorador de Marcas',
   'Cigars from 10 different brands.', 'Charutos de 10 marcas diferentes.', 'Puros de 10 marcas distintas.', 'compass', false),
  ('full_spectrum',  'Full Spectrum',    'Espectro Completo',  'Espectro Completo',
   'Smoked every strength, from mild to full.', 'Fumou todas as forças, de suave a encorpado.', 'Fumó todas las fuerzas, de suave a pleno.', 'speedometer', false),
  ('flavor_hunter',  'Flavor Hunter',    'Caçador de Sabores', 'Cazador de Sabores',
   '15 different flavor notes found on the wheel.', '15 notas diferentes encontradas na roda.', '15 notas distintas en la rueda.', 'color-palette', false),
  ('humidor_keeper', 'Humidor Keeper',   'Guardião do Umidor', 'Guardián del Humidor',
   '25 cigars in your humidors.', '25 charutos nos seus umidores.', '25 puros en tus humidores.', 'file-tray-full', false),
  -- exclusive: points shop (or, later, store purchase)
  ('founder',        'Founder',          'Fundador',           'Fundador',
   'Part of the Long Ash alpha. Never sold.', 'Fez parte do alpha do Long Ash. Não é vendido.', 'Parte del alpha de Long Ash. No se vende.', 'star', true),
  ('long_ash',       'Long Ash',         'Cinza Longa',        'Ceniza Larga',
   'The perfect long ash.', 'A cinza longa perfeita.', 'La ceniza larga perfecta.', 'sparkles', true),
  ('golden_band',    'Golden Band',      'Anilha Dourada',     'Vitola Dorada',
   'A golden band on your profile.', 'Uma anilha dourada no seu perfil.', 'Una vitola dorada en tu perfil.', 'medal', true),
  ('ember',          'Ember',            'Brasa Viva',         'Brasa Viva',
   'For those who keep the ember alive.', 'Para quem mantém a brasa acesa.', 'Para quien mantiene la brasa viva.', 'bonfire', true),
  ('baron',          'Tobacco Baron',    'Barão do Tabaco',    'Barón del Tabaco',
   'The rarest badge in the shop.', 'O selo mais raro da loja.', 'La insignia más rara de la tienda.', 'diamond', true)
on conflict (code) do nothing;

-- Shop entries: inactive and without a price until you decide (admin > Points tab)
insert into public.rewards (kind, badge_code, cost_points, active)
select 'badge', b.code, null, false from public.badges b
where b.exclusive and b.code <> 'founder'
  and not exists (select 1 from public.rewards r where r.badge_code = b.code);

-- ---------------------------------------------------------------------------
-- 2. Automatic badges: the old ones plus the new ones
-- ---------------------------------------------------------------------------
create or replace function public.award_badges(u uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  total int; brazil int; countries int; maduro int; reviews int; venues int; pairings int;
  added int; posts int; brands int; strengths int; notes int; stock int;
begin
  select count(*) into total from checkins where user_id = u;
  select count(*) into brazil from checkins ch join cigars c on c.id = ch.cigar_id
    where ch.user_id = u and c.country = 'BR';
  select count(distinct c.country) into countries from checkins ch join cigars c on c.id = ch.cigar_id
    where ch.user_id = u and c.country is not null;
  select count(*) into maduro from checkins ch join cigars c on c.id = ch.cigar_id
    where ch.user_id = u and c.wrapper_shade ilike 'maduro%';
  select count(*) into reviews from checkins where user_id = u and score100 is not null;
  select count(distinct venue_id) into venues from checkins where user_id = u and venue_id is not null;
  select count(*) into pairings from checkin_pairings p join checkins ch on ch.id = p.checkin_id where ch.user_id = u;
  select count(*) into added from cigars where created_by = u and approved;
  select (select count(*) from club_posts where user_id = u and checkin_id is null)
       + (select count(*) from super_posts where user_id = u) into posts;
  select count(distinct c.brand_id) into brands from checkins ch join cigars c on c.id = ch.cigar_id where ch.user_id = u;
  select count(distinct c.strength) into strengths from checkins ch join cigars c on c.id = ch.cigar_id
    where ch.user_id = u and c.strength is not null;
  select count(distinct f.note) into notes from checkin_flavors f join checkins ch on ch.id = f.checkin_id where ch.user_id = u;
  select coalesce(sum(i.quantity), 0) into stock from humidor_items i join humidors h on h.id = i.humidor_id where h.user_id = u;

  insert into user_badges (user_id, badge_code)
  select u, b.code from (values
    ('first_light', total >= 1),
    ('ten_sticks', total >= 10),
    ('fifty_sticks', total >= 50),
    ('century', total >= 100),
    ('orgulho_brasileiro', brazil >= 10),
    ('globetrotter', countries >= 5),
    ('maduro_lover', maduro >= 10),
    ('critic', reviews >= 10),
    ('lounge_hopper', venues >= 5),
    ('sommelier', pairings >= 10),
    ('cataloger', added >= 1),
    ('curator', added >= 10),
    ('storyteller', posts >= 10),
    ('brand_explorer', brands >= 10),
    ('full_spectrum', strengths >= 5),
    ('flavor_hunter', notes >= 15),
    ('humidor_keeper', stock >= 25)
  ) as b(code, ok)
  join badges on badges.code = b.code
  where b.ok
  on conflict do nothing;
end $$;

-- Badges that depend on more than check-ins are checked when the cigar is approved / a post is published
create or replace function public.points_for_cigar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.approved and new.created_by is not null and (tg_op = 'INSERT' or not old.approved) then
    perform public.award_points(new.created_by, 'cigar_added', new.id);
    perform public.award_badges(new.created_by);
  end if;
  return null;
end $$;

create or replace function public.points_for_post() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.checkin_id is null then
    perform public.award_points(new.user_id, 'post', new.id);
    perform public.award_badges(new.user_id);
  end if;
  return null;
end $$;

create or replace function public.points_for_super_post() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.award_points(new.user_id, 'post', new.id);
  perform public.award_badges(new.user_id);
  return null;
end $$;

-- Back-fill: people who already qualify get the new automatic badges now
do $$
declare u uuid;
begin
  for u in select id from public.profiles loop perform public.award_badges(u); end loop;
end $$;
-- Progress notifications: badge earned, points level reached, status change of a cigar in your wishlist/humidor.
-- Pushed by the send-push function through a Database Webhook on `user_events` (INSERT).

alter table public.profiles add column if not exists notify_progress boolean not null default true;

create table if not exists public.user_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('badge', 'level', 'cigar_status')),
  ref text not null,            -- badge code, level number, or cigar id
  detail text,                  -- cigar_status: new status
  created_at timestamptz not null default now()
);
create index if not exists user_events_user_idx on public.user_events (user_id, created_at desc);
alter table public.user_events enable row level security;
drop policy if exists user_events_own on public.user_events;
create policy user_events_own on public.user_events for select to authenticated using (user_id = auth.uid());

-- Levels from lifetime points earned (spending in the shop does not lower the level).
create or replace function public.level_for(p int) returns int language sql immutable as $$
  select case when p >= 10000 then 6 when p >= 4000 then 5 when p >= 1500 then 4 when p >= 500 then 3 when p >= 100 then 2 else 1 end
$$;

create or replace function public.my_level() returns table (level int, lifetime int, next_at int)
language sql stable security definer set search_path = public as $$
  with s as (select coalesce(sum(points) filter (where points > 0), 0)::int as p from public.point_ledger where user_id = auth.uid())
  select public.level_for(p), p,
         case public.level_for(p) when 1 then 100 when 2 then 500 when 3 then 1500 when 4 then 4000 when 5 then 10000 else null end
  from s
$$;
grant execute on function public.my_level() to authenticated;

-- badge earned
create or replace function public.ev_badge() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.badge_code <> 'founder' then
    insert into public.user_events (user_id, kind, ref) values (new.user_id, 'badge', new.badge_code);
  end if;
  return null;
end $$;
drop trigger if exists user_badges_event on public.user_badges;
create trigger user_badges_event after insert on public.user_badges for each row execute function public.ev_badge();

-- level reached
create or replace function public.ev_level() returns trigger language plpgsql security definer set search_path = public as $$
declare after_p int; before_p int;
begin
  if new.points <= 0 then return null; end if;
  select coalesce(sum(points), 0) into after_p from public.point_ledger where user_id = new.user_id and points > 0;
  before_p := after_p - new.points;
  if public.level_for(after_p) > public.level_for(before_p) then
    insert into public.user_events (user_id, kind, ref) values (new.user_id, 'level', public.level_for(after_p)::text);
  end if;
  return null;
end $$;
drop trigger if exists point_ledger_event on public.point_ledger;
create trigger point_ledger_event after insert on public.point_ledger for each row execute function public.ev_level();

-- status of a cigar changed (e.g. became limited or discontinued): tell people who have it in wishlist or humidor
create or replace function public.ev_cigar_status() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    insert into public.user_events (user_id, kind, ref, detail)
    select distinct u.user_id, 'cigar_status', new.id::text, new.status::text
    from (
      select user_id from public.wishlist where cigar_id = new.id
      union
      select h.user_id from public.humidor_items i join public.humidors h on h.id = i.humidor_id where i.cigar_id = new.id
    ) u
    where u.user_id is distinct from auth.uid();
  end if;
  return null;
end $$;
drop trigger if exists cigars_status_event on public.cigars;
create trigger cigars_status_event after update of status on public.cigars for each row execute function public.ev_cigar_status();
