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
