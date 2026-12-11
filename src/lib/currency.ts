/** Currencies a humidor can use for prices. The code is stored on the humidor; amounts are just numbers in that currency. */
export const CURRENCIES = ['USD', 'BRL', 'EUR', 'GBP', 'CAD', 'MXN', 'CHF', 'JPY', 'CUP', 'DOP', 'NIO', 'HNL'] as const;
export type Currency = (typeof CURRENCIES)[number];

const LOCALES = { en: 'en-US', pt: 'pt-BR', es: 'es-ES' } as const;

export function formatMoney(n: number, currency: string | null | undefined, locale: 'en' | 'pt' | 'es') {
  try {
    return n.toLocaleString(LOCALES[locale], { style: 'currency', currency: currency || 'USD' });
  } catch {
    return `${currency ?? 'USD'} ${n.toFixed(2)}`;
  }
}
