-- Long Ash catalog additions (Dec 10, 2026, part 2): HC Series (Cigars International house brand) and more Fratello lines.
-- Sizes: cigarsinternational.com (HC Series, Fratello), cigardojo.com (Vice Versa). Wrapper/binder/filler left blank where the sources do not say.
-- Idempotent: skips a cigar with the same brand+line+vitola name, or the same size in the same line.
set search_path = public, extensions, pg_temp;
create or replace function pg_temp.norm(t text) returns text language sql stable as $$ select regexp_replace(lower(unaccent(coalesce(t,''))), '[^a-z0-9]+', '', 'g') $$;
create or replace function pg_temp.add_cigar(p_brand uuid, p_line text, p_vitola text, p_len numeric, p_ring int, p_wrapper text, p_binder text, p_filler text,
  p_country text, p_factory text, p_strength public.strength_level, p_status public.cigar_status, p_shape text) returns void language plpgsql as $$
begin
  if exists (select 1 from public.cigars c where c.brand_id = p_brand and pg_temp.norm(c.line) = pg_temp.norm(p_line)
             and (pg_temp.norm(c.vitola) = pg_temp.norm(p_vitola) or (c.ring_gauge = p_ring and abs(c.length_in - p_len) < 0.3))) then
    return;
  end if;
  insert into public.cigars (brand_id, line, vitola, shape, length_in, ring_gauge, wrapper, binder, filler, country, factory, strength, status, approved)
  values (p_brand, p_line, p_vitola, p_shape, p_len, p_ring, p_wrapper, p_binder, p_filler, p_country, p_factory, p_strength, p_status, true);
end $$;

do $$
declare
  b_hc uuid; b_fr uuid;
begin
  select id into b_hc from public.brands where lower(unaccent(name)) like 'hc series%' order by created_at limit 1;
  if b_hc is null then insert into public.brands (name, country, website, approved) values ('HC Series', 'NI', 'https://www.cigarsinternational.com', true) returning id into b_hc; end if;
  select id into b_fr from public.brands where lower(unaccent(name)) like 'fratello%' order by created_at limit 1;
  if b_fr is null then insert into public.brands (name, country, website, approved) values ('Fratello', 'NI', 'https://fratellocigars.com', true) returning id into b_fr; end if;

  perform pg_temp.add_cigar(b_hc, 'Habano Colorado', 'Toro', 6, 52, 'Habano (Nicaragua, Jalapa)', 'Nicaraguan', 'Nicaraguan, Costa Rican, Honduran', 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Habano Colorado', 'Torpedo', 6, 54, 'Habano (Nicaragua, Jalapa)', 'Nicaraguan', 'Nicaraguan, Costa Rican, Honduran', 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Habano Colorado', 'Robusto', 4.7, 52, 'Habano (Nicaragua, Jalapa)', 'Nicaraguan', 'Nicaraguan, Costa Rican, Honduran', 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Habano Colorado', 'Churchill', 7, 48, 'Habano (Nicaragua, Jalapa)', 'Nicaraguan', 'Nicaraguan, Costa Rican, Honduran', 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Habano Colorado', 'Grande', 5.7, 60, 'Habano (Nicaragua, Jalapa)', 'Nicaraguan', 'Nicaraguan, Costa Rican, Honduran', 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Corojo', 'Grande', 6, 60, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Corojo', 'Toro', 6, 52, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Corojo', 'Churchill', 7, 48, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Corojo', 'Belicoso', 6, 54, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Corojo', 'Robusto', 4.7, 52, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Connecticut', 'Toro', 6.5, 52, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Connecticut', 'Robusto', 5, 50, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Connecticut', 'Grande', 6, 60, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Connecticut', 'Torpedo', 6.1, 52, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Connecticut', 'Churchill', 7, 48, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Criollo', 'Toro', 6.5, 52, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Criollo', 'Belicoso', 6, 54, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Criollo', 'Robusto', 4.7, 52, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Criollo', 'Churchill', 7, 48, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Criollo', 'Grande', 5.7, 60, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Shade Grown', 'Toro', 6.5, 52, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Shade Grown', 'Churchill', 7, 50, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Shade Grown', 'Grande', 6, 60, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Shade Grown', 'Robusto', 5.5, 50, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Maduro', 'Toro', 6, 50, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Maduro', 'Churchill', 7, 50, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Maduro', 'Belicoso', 6, 52, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Maduro', 'Robusto', 5, 52, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Maduro', 'Gordo', 6, 58, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Sweets', 'Robusto', 5, 50, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Sweets', 'Toro', 6, 50, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Sweets', 'Churchill', 7, 50, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Sweets', 'Gordo', 6, 60, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Barber Pole', 'Robusto', 5, 50, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Barber Pole', 'Toro', 6, 50, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Barber Pole', 'Churchill', 7, 50, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_hc, 'Barber Pole', 'Gordo', 6, 60, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  -- Fratello Vice Versa: two-ended cigar (mild end / strong end), limited production of 2,000 boxes (La Aurora, Dominican Republic)
  perform pg_temp.add_cigar(b_fr, 'Vice Versa', 'Churchill', 7, 52, 'Habano Ecuador', 'Indonesia', 'Pennsylvania, Nicaragua (Estelí, Condega)', 'DO', 'La Aurora', null, 'limited'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Arlequin', 'Toro', 6, 50, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Arlequin', 'Gordo', 6, 58, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Arlequin', 'Corona Gorda', 5.5, 48, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Arlequin', 'Toro Grande', 6.2, 54, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Arlequin Connecticut', 'Robusto', 5.5, 52, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Arlequin Connecticut', 'Toro Gordo', 6.2, 54, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Sorella', 'Toro', 6, 50, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Navetta Inverso', 'Boxer', 6.25, 52, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Navetta Inverso', 'Robusto', 5.5, 54, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Navetta Inverso', 'Toro Grande', 6.2, 54, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Navetta Inverso', 'Short Corona Gorda', 5.8, 46, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'The Texan', 'Toro', 6, 50, null, null, null, 'NI', null, 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'The Texan', 'Texan', 7.1, 58, null, null, null, 'NI', null, 'full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Bianco', 'II', 6, 50, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Bianco', 'IV', 6.5, 54, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Bianco', 'III', 5, 56, null, null, null, 'NI', null, 'medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Bianco Nero', 'Reserva', 6, 58, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Oro', 'Gordo', 6, 60, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Oro', 'Fuoco', 3.5, 50, null, null, null, 'NI', null, 'mild_medium'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Classico', 'Timacle', 6, 60, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Classico', 'Corona', 5.5, 46, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
  perform pg_temp.add_cigar(b_fr, 'Classico', 'Fuoco', 3.5, 50, null, null, null, 'NI', null, 'medium_full'::public.strength_level, 'regular'::public.cigar_status, null);
end $$;
select b.name, count(*) from cigars c join brands b on b.id=c.brand_id where b.name in ('HC Series','Fratello') group by 1;
