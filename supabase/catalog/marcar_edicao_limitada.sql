-- Long Ash — marcar charutos já cadastrados como "Edição limitada" (a estrela aparece sozinha no app).

-- 1) Candidatos: nomes que costumam indicar edição limitada. Confira a lista antes de marcar.
select c.id, b.name as marca, c.line as linha, c.vitola, c.status
from public.cigars c join public.brands b on b.id = c.brand_id
where c.status = 'regular'
  and (c.line ~* '(limited|edi[cç][aã]o|edici[oó]n|edition|\mltd\M|\mLE\M|anniversary|aniversário|aniversario|2024|2025|2026|special release|exclusive|exclusivo|trip do tabaco)'
       or c.vitola ~* '(limited|edi[cç][aã]o|ltda)')
order by b.name, c.line;

-- 2) Marcar: troque os ids pelos da lista acima (um por linha) e rode.
-- update public.cigars set status = 'limited' where id in (
--   '00000000-0000-0000-0000-000000000000',
--   '00000000-0000-0000-0000-000000000000'
-- );

-- Ou por nome, de uma vez (exemplo: toda a linha Trip do Tabaco da Le Cigar):
-- update public.cigars set status = 'limited'
-- where brand_id = (select id from public.brands where name ilike 'le cigar') and line ilike 'Trip do Tabaco%';
