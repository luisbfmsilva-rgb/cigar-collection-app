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
