import * as Notifications from 'expo-notifications';
import { Platform } from 'react-native';
import { readyLots } from './api';
import { cigarTitle } from './format';
import { readyDate } from './humidorMath';

type T = (path: string, params?: Record<string, string | number>) => string;

export type ReminderKind = 'ready' | 'smoking' | 'aging';
const PREF_KEY = (k: ReminderKind) => `longash.remind.${k}`;

/** Reminders are on unless the user turned them off in Settings. */
export function reminderEnabled(kind: ReminderKind) {
  try { return localStorage.getItem(PREF_KEY(kind)) !== 'off'; } catch { return true; }
}
export function setReminderEnabled(kind: ReminderKind, on: boolean) {
  try { localStorage.setItem(PREF_KEY(kind), on ? 'on' : 'off'); } catch { /* ignore */ }
}

async function allowed() {
  if (Platform.OS === 'web') return false;
  const perm = await Notifications.getPermissionsAsync();
  if (perm.granted) return true;
  return (await Notifications.requestPermissionsAsync()).granted;
}

async function ensureChannels() {
  if (Platform.OS !== 'android') return;
  await Notifications.setNotificationChannelAsync('ready', { name: 'Ready to smoke', importance: Notifications.AndroidImportance.DEFAULT });
  await Notifications.setNotificationChannelAsync('aging', { name: 'Aging milestones', importance: Notifications.AndroidImportance.DEFAULT });
  await Notifications.setNotificationChannelAsync('smoking', { name: 'While smoking', importance: Notifications.AndroidImportance.DEFAULT });
}

/** Cancels every scheduled notification of this kind. */
async function cancelKind(kind: ReminderKind) {
  const all = await Notifications.getAllScheduledNotificationsAsync();
  await Promise.all(all
    .filter((n) => (n.content.data as { kind?: string } | undefined)?.kind === kind)
    .map((n) => Notifications.cancelScheduledNotificationAsync(n.identifier).catch(() => null)));
}

/**
 * (Re)creates one reminder per humidor and day on which cigars finish resting, at 9:00.
 * Safe to call again whenever stock changes: it replaces what was scheduled before.
 */
export async function syncReadyReminders(t: T) {
  try {
    if (Platform.OS === 'web') return;
    if (!reminderEnabled('ready')) { await cancelKind('ready'); return; }
    if (!(await allowed())) return;
    await ensureChannels();
    await cancelKind('ready');
    const now = Date.now();
    const groups = new Map<string, { when: Date; humidor: string; names: string[] }>();
    for (const l of await readyLots()) {
      const when = readyDate(l);
      if (when.getTime() <= now) continue;
      const key = `${l.humidor_id}|${when.toDateString()}`;
      const name = l.cigar ? cigarTitle({ brand_name: l.cigar.brand?.name, line: l.cigar.line }) : '—';
      const g = groups.get(key) ?? { when, humidor: l.humidor.name, names: [] };
      if (!g.names.includes(name)) g.names.push(name);
      groups.set(key, g);
    }
    // iOS keeps at most 64 scheduled notifications for the whole app; leave room for Boveda and smoking reminders.
    const next = [...groups.values()].sort((a, b) => a.when.getTime() - b.when.getTime()).slice(0, 30);
    for (const g of next) {
      const body = g.names.length === 1
        ? t('remind.readyOne', { name: g.names[0], humidor: g.humidor })
        : t('remind.readyMany', { n: g.names.length, humidor: g.humidor, names: g.names.slice(0, 3).join(', ') + (g.names.length > 3 ? '…' : '') });
      await Notifications.scheduleNotificationAsync({
        content: { title: t('remind.readyTitle'), body, data: { kind: 'ready', url: '/humidor' } },
        trigger: { type: Notifications.SchedulableTriggerInputTypes.DATE, date: g.when, channelId: 'ready' },
      });
    }
  } catch {
    // reminders are a convenience; the humidor still shows what is ready
  }
}

/** Months a cigar has aged since it was bought, on the day of its next 6-month milestone (6, 12, 18...). */
function agingMilestone(acquiredOn: string, now: Date) {
  const start = new Date(`${acquiredOn}T09:00:00`);
  for (let m = 6; m <= 240; m += 6) {
    const d = new Date(start);
    d.setMonth(d.getMonth() + m);
    if (d.getTime() > now.getTime()) return { months: m, when: d };
  }
  return null;
}

/**
 * One notification per humidor and day for the next 6-month aging milestones of the cigars in stock
 * ("your Padron 1964 has aged 1 year in Humidor A"). Replaces what was scheduled before; safe to call often.
 */
export async function syncAgingReminders(t: T) {
  try {
    if (Platform.OS === 'web') return;
    if (!reminderEnabled('aging')) { await cancelKind('aging'); return; }
    if (!(await allowed())) return;
    await ensureChannels();
    await cancelKind('aging');
    const now = new Date();
    const groups = new Map<string, { when: Date; months: number; humidor: string; names: string[] }>();
    for (const l of await readyLots()) {
      const next = agingMilestone(l.acquired_on, now);
      if (!next) continue;
      const key = `${l.humidor_id}|${next.when.toDateString()}|${next.months}`;
      const name = l.cigar ? cigarTitle({ brand_name: l.cigar.brand?.name, line: l.cigar.line }) : '—';
      const g = groups.get(key) ?? { when: next.when, months: next.months, humidor: l.humidor.name, names: [] };
      if (!g.names.includes(name)) g.names.push(name);
      groups.set(key, g);
    }
    // keep within the 64 notifications iOS allows (ready 30, Boveda, smoking 8)
    const next = [...groups.values()].sort((a, b) => a.when.getTime() - b.when.getTime()).slice(0, 12);
    for (const g of next) {
      const age = g.months % 12 === 0 ? t('remind.ageYears', { n: g.months / 12 }) : t('remind.ageMonths', { n: g.months });
      const body = g.names.length === 1
        ? t('remind.agingOne', { name: g.names[0], humidor: g.humidor, age })
        : t('remind.agingMany', { n: g.names.length, humidor: g.humidor, age, names: g.names.slice(0, 3).join(', ') + (g.names.length > 3 ? '…' : '') });
      await Notifications.scheduleNotificationAsync({
        content: { title: t('remind.agingTitle'), body, data: { kind: 'aging', url: '/humidor' } },
        trigger: { type: Notifications.SchedulableTriggerInputTypes.DATE, date: g.when, channelId: 'aging' },
      });
    }
  } catch {
    // optional
  }
}

const SMOKE_STEP_MIN = 30;
const SMOKE_MAX_REMINDERS = 8; // up to 4 hours

function elapsed(min: number) {
  if (min < 60) return `${min} min`;
  const h = Math.floor(min / 60);
  const m = min % 60;
  return m ? `${h} h ${m} min` : `${h} h`;
}

/** While a cigar is lit: "you have been smoking X for 30 min, what do you think?" every 30 minutes. */
export async function startSmokingReminders(name: string, startedAt: number, t: T) {
  try {
    if (Platform.OS === 'web' || !reminderEnabled('smoking')) return;
    if (!(await allowed())) return;
    await ensureChannels();
    await cancelKind('smoking');
    for (let n = 1; n <= SMOKE_MAX_REMINDERS; n++) {
      const min = n * SMOKE_STEP_MIN;
      const date = new Date(startedAt + min * 60000);
      if (date.getTime() <= Date.now()) continue;
      await Notifications.scheduleNotificationAsync({
        content: {
          title: t('remind.smokingTitle', { time: elapsed(min) }),
          body: t('remind.smokingBody', { name, time: elapsed(min) }),
          data: { kind: 'smoking', url: '/checkin/new' },
        },
        trigger: { type: Notifications.SchedulableTriggerInputTypes.DATE, date, channelId: 'smoking' },
      });
    }
  } catch {
    // optional
  }
}

export async function stopSmokingReminders() {
  try {
    if (Platform.OS === 'web') return;
    await cancelKind('smoking');
  } catch {
    // optional
  }
}
