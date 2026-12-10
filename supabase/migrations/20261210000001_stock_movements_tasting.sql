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
