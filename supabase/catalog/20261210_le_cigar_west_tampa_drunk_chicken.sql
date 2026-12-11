-- Long Ash — catalog additions (Dec 10, 2026): Le Cigar (incl. Trip do Tabaco 2025), West Tampa Tobacco Co., Drunk Chicken.
-- Idempotent: reuses a brand that already exists (by name prefix) and skips a cigar that already exists
-- (same brand + line + vitola after removing accents/spaces/case). Run in the Supabase SQL editor.
-- Sources: matafinatabacaria.com product pages (Le Cigar), halfwheel (West Tampa), drunkchickencigars.com. Blank fields were not published.

set search_path = public, extensions, pg_temp;
create or replace function pg_temp.norm(t text) returns text language sql stable as $$ select regexp_replace(lower(unaccent(coalesce(t,''))), '[^a-z0-9]+', '', 'g') $$;
create or replace function pg_temp.brand_id(p_canon text, p_like text, p_country text, p_site text) returns uuid language plpgsql as $$
declare b uuid;
begin
  select id into b from public.brands where lower(unaccent(name)) like p_like order by created_at limit 1;
  if b is null then
    insert into public.brands (name, country, website, approved) values (p_canon, p_country, p_site, true) returning id into b;
  end if;
  return b;
end $$;

create or replace function pg_temp.add_cigar(p_brand uuid, p_line text, p_vitola text, p_len numeric, p_ring int, p_wrapper text, p_binder text, p_filler text,
  p_country text, p_factory text, p_strength public.strength_level, p_status public.cigar_status, p_shape text) returns void language plpgsql as $$
begin
  if exists (select 1 from public.cigars c where c.brand_id = p_brand and pg_temp.norm(c.line) = pg_temp.norm(p_line) and pg_temp.norm(c.vitola) = pg_temp.norm(p_vitola)) then
    return;
  end if;
  insert into public.cigars (brand_id, line, vitola, shape, length_in, ring_gauge, wrapper, binder, filler, country, factory, strength, status, approved)
  values (p_brand, p_line, p_vitola, p_shape, p_len, p_ring, p_wrapper, p_binder, p_filler, p_country, p_factory, p_strength, p_status, true);
end $$;

do $$
declare
  b_le_cigar uuid := pg_temp.brand_id('Le Cigar', 'le cigar%', 'BR', 'https://www.leiteealves.com.br');
  b_west_tampa uuid := pg_temp.brand_id('West Tampa Tobacco Co.', 'west tampa%', 'NI', 'https://westtampatobacco.com');
  b_drunk_chicken uuid := pg_temp.brand_id('Drunk Chicken Cigars', 'drunk chicken%', 'US', 'https://drunkchickencigars.com');
begin
  perform pg_temp.add_cigar(b_le_cigar, 'San Andres', 'Graduado', 5.12, 58, 'San Andrés (México)', 'Mata Fina', 'Mata Fina, Criollo Mata Norte', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, 'parejo');
  perform pg_temp.add_cigar(b_le_cigar, 'San Andres', 'Senior', 6.42, 45, 'San Andrés (México)', 'Mata Fina', 'Mata Fina, Criollo Mata Norte', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Non Plus Ultra', 'Robusto', 4.92, 46, null, null, null, 'BR', 'Leite & Alves, Cachoeira (BA)', 'full'::public.strength_level, 'limited'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Medium Filler', 'Figurado', 4.53, 42, 'Brasil', 'Brasil', 'Brasil', 'BR', 'Leite & Alves, Cachoeira (BA)', 'mild'::public.strength_level, 'regular'::public.cigar_status, 'figurado');
  perform pg_temp.add_cigar(b_le_cigar, 'Corona Especial', 'Corona Especial', 5.51, 48, 'Brasil', 'Brasil', 'Brasil', 'BR', 'Leite & Alves, Cachoeira (BA)', 'mild'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Criollo', 'Torpedo', 5.91, 50, 'Criollo Brasil', 'Mata Fina', 'Havana 2000', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, 'torpedo');
  perform pg_temp.add_cigar(b_le_cigar, 'Criollo', 'Robusto', 4.72, 46, 'Criollo Brasil', 'Mata Fina', 'Havana 2000', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Havana', 'Robusto', 4.92, 48, null, null, null, 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Habano Equador', 'Robusto', 4.92, 48, 'Habano Equador', null, null, 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'San Andres', 'Robusto', 4.92, 48, 'San Andrés (México)', null, null, 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Graduado', 'Graduado', 5.12, 58, null, null, null, 'BR', 'Leite & Alves, Cachoeira (BA)', 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Graduado Maduro', 'Graduado', 5.12, 58, null, null, null, 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Habano', 'Toro', 5.91, 52, 'Habano Equador', 'Havana Brasil', 'Mata Fina 2017, Criollo 2019', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Habano', 'Gordito', 4.41, 55, 'Habano Equador', 'Havana Brasil', 'Mata Fina 2017, Criollo 2019', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Havana', 'Junior', 5.71, 46, 'Havana Brasil', 'Bahia Brasil', 'Bahia Brasil', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Havana', 'Senior', 6.3, 46, 'Havana Brasil', 'Bahia Brasil', 'Bahia Brasil', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Maduro', 'Toro', 5.83, 50, 'Arapiraca', 'Besuki', 'Mata Fina, Criollo Mata Norte', 'BR', 'Leite & Alves, Cachoeira (BA)', 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Maduro', 'Robusto', 4.88, 50, 'Arapiraca', 'Besuki', 'Mata Fina, Criollo Mata Norte', 'BR', 'Leite & Alves, Cachoeira (BA)', null, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Trip do Tabaco 2025 Leopoldina', 'Robusto', null, null, 'Sumatra', 'Havana BR', 'Criollo, Burley', 'BR', 'Leite & Alves, Cachoeira (BA)', null, 'limited'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Trip do Tabaco 2025 União Bahia', 'Robusto', null, null, 'Pennsylvania', 'Burley', 'Mata Fina, Piloto Cubano', 'BR', 'Leite & Alves, Cachoeira (BA)', null, 'limited'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Trip do Tabaco 2025 La Fera', 'Robusto', null, null, 'Arapiraca PN', 'Havana BR', 'Criollo, Olor Dominicano', 'BR', 'Leite & Alves, Cachoeira (BA)', null, 'limited'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_le_cigar, 'Trip do Tabaco 2025 Tabaqueiro', 'Robusto', null, null, 'Connecticut Ecuador', 'Havana BR', 'Olor Dominicano, Burley', 'BR', 'Leite & Alves, Cachoeira (BA)', null, 'limited'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'White', 'Robusto', 5, 50, 'Ecuadorian Habano', 'Nicaraguan', 'Nicaraguan (Condega, Estelí)', 'NI', 'Garmendia Cigar Co.', 'mild'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'White', 'Toro', 6, 52, 'Ecuadorian Habano', 'Nicaraguan', 'Nicaraguan (Condega, Estelí)', 'NI', 'Garmendia Cigar Co.', 'mild'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'White', 'Gigante', 6, 60, 'Ecuadorian Habano', 'Nicaraguan', 'Nicaraguan (Condega, Estelí)', 'NI', 'Garmendia Cigar Co.', 'mild'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'Black', 'Robusto', 5, 50, 'Ecuadorian Habano', 'Nicaraguan (Ometepe)', 'Nicaraguan (Condega, Estelí)', 'NI', 'Garmendia Cigar Co.', 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'Black', 'Toro', 6, 52, 'Ecuadorian Habano', 'Nicaraguan (Ometepe)', 'Nicaraguan (Condega, Estelí)', 'NI', 'Garmendia Cigar Co.', 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'Black', 'Gigante', 6, 60, 'Ecuadorian Habano', 'Nicaraguan (Ometepe)', 'Nicaraguan (Condega, Estelí)', 'NI', 'Garmendia Cigar Co.', 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  -- Red (Mexican San Andres wrapper, Nicaraguan binder/filler; sizes from Famous Smoke, blend from Cigar Inspector); Red Maduro robusto from a UK retailer page
  perform pg_temp.add_cigar(b_west_tampa, 'Red', 'Robusto', 5, 50, 'Mexican San Andres', 'Nicaraguan', 'Nicaraguan', 'NI', 'Garmendia Cigar Co.', 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'Red', 'Toro', 6, 52, 'Mexican San Andres', 'Nicaraguan', 'Nicaraguan', 'NI', 'Garmendia Cigar Co.', 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'Red', 'Gigante', 6, 60, 'Mexican San Andres', 'Nicaraguan', 'Nicaraguan', 'NI', 'Garmendia Cigar Co.', 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'Red Maduro', 'Robusto', 5, 50, 'Mexican San Andres', 'Nicaraguan (Condega)', 'Nicaraguan (Condega, Estelí)', 'NI', 'Garmendia Cigar Co.', 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_west_tampa, 'Devil Crab', 'Double Perfecto', 4.5, 60, null, null, null, 'NI', 'Garmendia Cigar Co.', null, 'limited'::public.cigar_status, 'perfecto');
  -- Drunk Chicken: sizes from drunkchickencigars.com and Halfwheel (PCA 2021). Their site lists Toro 6x52 / 5x54 inconsistently; 6x52 used.
  -- fixes for rows of an earlier version of this file
  update public.cigars set vitola = 'Torpedo', shape = 'torpedo' where brand_id = b_drunk_chicken and line = 'Fat Hen' and vitola = 'Toro' and length_in = 6 and ring_gauge = 52;
  update public.cigars set wrapper = 'Connecticut', binder = 'Ecuador', filler = 'Nicaragua', strength = 'mild' where brand_id = b_drunk_chicken and line = 'Sweet Dreams' and wrapper is null;
  perform pg_temp.add_cigar(b_drunk_chicken, 'Original', 'Gordo', 6, 60, 'Mexican', 'Ecuador', 'Nicaragua', 'US', null, null, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Original', 'Lancero', 7.5, 38, 'Mexican', 'Ecuador', 'Nicaragua', 'US', null, null, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Original', 'Robusto', 5.5, 50, 'Mexican', 'Ecuador', 'Nicaragua', 'US', null, null, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Mother Clucker', 'Gordo', 6, 60, 'Nicaragua Habano', 'Ecuador', 'Ecuador, Nicaragua', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Mother Clucker', 'Robusto', 5.5, 50, 'Nicaragua Habano', 'Ecuador', 'Ecuador, Nicaragua', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Mother Clucker', 'Toro', 6, 52, 'Nicaragua Habano', 'Ecuador', 'Ecuador, Nicaragua', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Mother Clucker', 'Box Press Robusto', 5.5, 50, 'Nicaragua Habano', 'Ecuador', 'Ecuador, Nicaragua', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Living the Dream', 'Lancero', 7.5, 38, 'Habano', 'Ecuadorian', 'Dominican', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Living the Dream', 'Robusto', 5.5, 50, 'Habano', 'Ecuadorian', 'Dominican', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Living the Dream', 'Toro', 6, 52, 'Habano', 'Ecuadorian', 'Dominican', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Egg-Treme', 'Robusto', 5, 50, 'Nicaragua Habano', 'Ecuador', 'Dominican, Nicaragua', 'US', null, null, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Fat Hen', 'Gordo', 6, 60, 'Nicaragua Habano', 'Ecuador', 'Dominican, Ecuador', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Fat Hen', 'Shorty Torpedo', 4, 60, 'Nicaragua Habano', 'Ecuador', 'Dominican, Ecuador', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, 'torpedo');
  perform pg_temp.add_cigar(b_drunk_chicken, 'Fat Hen', 'Torpedo', 6, 52, 'Nicaragua Habano', 'Ecuador', 'Dominican, Ecuador', 'US', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, 'torpedo');
  perform pg_temp.add_cigar(b_drunk_chicken, 'Sweet Dreams', 'Robusto', 5.5, 50, 'Connecticut', 'Ecuador', 'Nicaragua', 'US', null, 'mild'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_drunk_chicken, 'Sweet Dreams', 'Lancero', 7.5, 38, 'Connecticut', 'Ecuador', 'Nicaragua', 'US', null, 'mild'::public.strength_level, 'regular'::public.cigar_status, null);
end $$;
