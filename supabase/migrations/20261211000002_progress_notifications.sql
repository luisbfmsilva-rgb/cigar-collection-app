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
