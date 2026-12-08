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
