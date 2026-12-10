import type { Locale } from '@/i18n';

type Option = { code: string; label: Record<Locale, string> };

/** Common ways to cut a cigar. The user can also write anything else. */
export const CUTS: Option[] = [
  { code: 'straight', label: { en: 'Straight cut', pt: 'Corte reto', es: 'Corte recto' } },
  { code: 'v_cut', label: { en: 'V-cut (wedge)', pt: 'V-cut (cunha)', es: 'V-cut (cuña)' } },
  { code: 'punch', label: { en: 'Punch cut', pt: 'Punch (furo)', es: 'Punch (perforación)' } },
  { code: 'double', label: { en: 'Double guillotine', pt: 'Guilhotina dupla', es: 'Guillotina doble' } },
  { code: 'bite', label: { en: 'Bite', pt: 'Mordida', es: 'Mordida' } },
  { code: 'scissors', label: { en: 'Scissors', pt: 'Tesoura', es: 'Tijeras' } },
  { code: 'pierced', label: { en: 'Pierced (poke)', pt: 'Perfurado', es: 'Perforado' } },
];

/** Common ways to light a cigar. The user can also write anything else. */
export const LIGHTS: Option[] = [
  { code: 'torch1', label: { en: 'Torch · 1 flame', pt: 'Maçarico · 1 chama', es: 'Soplete · 1 llama' } },
  { code: 'torch2', label: { en: 'Torch · 2 flames', pt: 'Maçarico · 2 chamas', es: 'Soplete · 2 llamas' } },
  { code: 'torch3', label: { en: 'Torch · 3 flames', pt: 'Maçarico · 3 chamas', es: 'Soplete · 3 llamas' } },
  { code: 'torch4', label: { en: 'Torch · 4 flames', pt: 'Maçarico · 4 chamas', es: 'Soplete · 4 llamas' } },
  { code: 'cedar', label: { en: 'Cedar spill', pt: 'Cedro', es: 'Cedro' } },
  { code: 'match', label: { en: 'Match', pt: 'Fósforo', es: 'Fósforo' } },
  { code: 'soft', label: { en: 'Soft flame lighter', pt: 'Isqueiro de chama suave', es: 'Encendedor de llama suave' } },
  { code: 'zippo', label: { en: 'Fluid lighter', pt: 'Isqueiro a fluido', es: 'Encendedor de gasolina' } },
];

/** The label to show for a stored value: the preset name, or what the user typed. */
export function optionLabel(list: Option[], value: string | null | undefined, locale: Locale) {
  if (!value) return null;
  return list.find((o) => o.code === value)?.label[locale] ?? value;
}
