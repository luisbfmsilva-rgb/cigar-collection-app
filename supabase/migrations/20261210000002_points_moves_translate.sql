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

