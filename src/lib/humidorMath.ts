import type { HumidorItem } from './types';

/** Days left before a lot is ready to smoke (0 or less = ready). Counts from the last entry, not only from the purchase. */
export function restDaysLeft(item: Pick<HumidorItem, 'rest_started_on' | 'acquired_on' | 'rest_days'>, now = new Date()) {
  const start = new Date(`${item.rest_started_on ?? item.acquired_on}T00:00:00`);
  const age = Math.floor((now.getTime() - start.getTime()) / 86400000);
  return item.rest_days - age;
}

/** Day on which the lot becomes ready, at 9:00 local time. */
export function readyDate(item: Pick<HumidorItem, 'rest_started_on' | 'acquired_on' | 'rest_days'>) {
  const d = new Date(`${item.rest_started_on ?? item.acquired_on}T09:00:00`);
  d.setDate(d.getDate() + item.rest_days);
  return d;
}

/** Total value of the stock: quantity × unit price for the lots that have a price, and how many lots have none. */
export function humidorValue(items: Pick<HumidorItem, 'quantity' | 'price_each'>[]) {
  let total = 0;
  let unpriced = 0;
  for (const i of items) {
    if (i.quantity <= 0) continue;
    if (i.price_each == null) unpriced += 1;
    else total += i.quantity * Number(i.price_each);
  }
  return { total: Math.round(total * 100) / 100, unpriced };
}
