import { File, Paths } from 'expo-file-system';
import * as Sharing from 'expo-sharing';
import { Platform } from 'react-native';
import { humidorExportRows, humidorMovementsAll } from './api';
import { readyDate, restDaysLeft } from './humidorMath';
import type { Humidor } from './types';

const isoDay = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

/** Quotes a value for CSV (semicolons and quotes inside the text are kept intact). */
function cell(v: unknown) {
  if (v == null) return '';
  const s = String(v);
  return /[",\n\r;]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

function toCsv(header: string[], rows: unknown[][]) {
  // Comma-separated, UTF-8 with BOM so Excel and Google Sheets read accents correctly.
  return '﻿' + [header, ...rows].map((r) => r.map(cell).join(',')).join('\r\n') + '\r\n';
}

const slug = (s: string) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'humidor';

/** One row per lot with the full cigar specification, stock, dates, price and notes. */
export async function stockCsv(humidor: Humidor) {
  const lots = await humidorExportRows(humidor.id);
  const header = ['humidor', 'brand', 'line', 'vitola', 'shape', 'length_in', 'ring_gauge', 'wrapper', 'wrapper_shade', 'binder', 'filler',
    'country', 'factory', 'strength', 'barcodes', 'quantity', 'acquired_on', 'rest_started_on', 'rest_days', 'ready_on', 'ready_now',
    'currency', 'price_each', 'lot_value', 'notes'];
  const rows = lots.map((l) => {
    const c = l.cigar;
    return [humidor.name, c?.brand?.name, c?.line, c?.vitola, c?.shape, c?.length_in, c?.ring_gauge, c?.wrapper, c?.wrapper_shade, c?.binder,
      c?.filler, c?.country, c?.factory, c?.strength, (c?.barcodes ?? []).join(' '), l.quantity, l.acquired_on, l.rest_started_on, l.rest_days,
      isoDay(readyDate(l)), restDaysLeft(l) <= 0 ? 'yes' : 'no', humidor.currency ?? 'USD', l.price_each, l.price_each != null ? Math.round(l.quantity * Number(l.price_each) * 100) / 100 : '', l.notes];
  });
  return toCsv(header, rows);
}

/** Every stock movement of the humidor, oldest first. */
export async function movementsCsv(humidor: Humidor) {
  const mv = await humidorMovementsAll(humidor.id);
  const header = ['humidor', 'date', 'type', 'quantity', 'brand', 'line', 'reason', 'origin'];
  const rows = mv.map((m) => [humidor.name, m.moved_on, m.kind === 'in' ? 'in' : 'out', m.quantity, m.item?.cigar?.brand?.name, m.item?.cigar?.line, m.reason,
    m.source === 'checkin' ? 'check-in' : m.source === 'initial' ? 'purchase' : 'manual']);
  return toCsv(header, rows);
}

/** Writes the CSV to a temporary file and opens the phone's share sheet (save to Files, Drive, e-mail…). */
export async function shareCsv(humidor: Humidor, kind: 'stock' | 'movements') {
  const text = kind === 'stock' ? await stockCsv(humidor) : await movementsCsv(humidor);
  const name = `long-ash-${slug(humidor.name)}-${kind === 'stock' ? 'estoque' : 'movimentos'}-${isoDay(new Date())}.csv`;
  if (Platform.OS === 'web') {
    const url = URL.createObjectURL(new Blob([text], { type: 'text/csv;charset=utf-8' }));
    const a = document.createElement('a');
    a.href = url; a.download = name; a.click();
    URL.revokeObjectURL(url);
    return;
  }
  const file = new File(Paths.cache, name);
  file.create({ overwrite: true });
  file.write(text);
  if (!(await Sharing.isAvailableAsync())) throw new Error('SHARING_UNAVAILABLE');
  await Sharing.shareAsync(file.uri, { mimeType: 'text/csv', UTI: 'public.comma-separated-values-text', dialogTitle: name });
}
