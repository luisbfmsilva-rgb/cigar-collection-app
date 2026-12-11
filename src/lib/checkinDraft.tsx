import { createContext, ReactNode, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import type { Cigar, FlavorPick, Music, Pairing, Venue, Visibility } from './types';

export type ReviewScores = Partial<Record<'appearance' | 'draw' | 'burn' | 'flavor' | 'aroma' | 'overall', number>>;

export type CheckinDraft = {
  cigar: Pick<Cigar, 'id' | 'brand_name' | 'line' | 'vitola' | 'wrapper_shade'> | null;
  rating: number | null;
  note: string;
  photos: { uri: string; mime?: string }[];
  venue: Venue | null;
  eventTitle: string;
  atHome: boolean;
  pairings: Pairing[];
  music: Music | null;
  visibility: Visibility;
  scores: ReviewScores;
  strength: number | null;
  body: number | null;
  duration: number | null;
  flavors: FlavorPick[];
  clubId: string | null;
  /**
   * Where the cigar came from: not answered yet, the tobacconist's humidor (stock is not tracked), or one of the user's own
   * humidors (one unit leaves its stock when the check-in is saved).
   */
  stock: { kind: 'unset' | 'shop' | 'humidor'; humidorId: string | null; itemId: string | null };
  /** Cold draw ("fumada a frio"): resistance and a note; the aromas go in `flavors` with third = 4. */
  coldFlow: 'tight' | 'ideal' | 'loose' | null;
  coldNote: string;
  /** One entry per cut made during the smoke. `thirds` empty = the whole cigar. `cut` is a preset code (lib/smokeOptions) or typed text. */
  cutPlan: { thirds: number[]; cut: string }[];
  lightMethod: string;
  /** When the cigar was lit / put out (ms since epoch). Duration is filled from these but stays editable. */
  startedAt: number | null;
  endedAt: number | null;
  /** Set when an already published check-in is being edited. */
  editingId: string | null;
  /** Photos already attached to the edited check-in (kept as they are; new ones are added to `photos`). */
  keptPhotos: number;
};

const empty = (): CheckinDraft => ({
  cigar: null, rating: null, note: '', photos: [], venue: null, eventTitle: '', atHome: false, pairings: [],
  music: null, visibility: 'public', scores: {}, strength: null, body: null, duration: null, flavors: [],
  clubId: null, stock: { kind: 'unset', humidorId: null, itemId: null }, coldFlow: null, coldNote: '', cutPlan: [{ thirds: [], cut: '' }], lightMethod: '',
  startedAt: null, endedAt: null, editingId: null, keptPhotos: 0,
});

const STORAGE_KEY = 'longash.checkin.draft.v1';

/** The unfinished check-in survives closing the app: it is written to local storage on every change. */
function load(): CheckinDraft {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (raw) {
      const d = { ...empty(), ...(JSON.parse(raw) as Partial<CheckinDraft>) };
      if (d.cigar) return d;
    }
  } catch {
    // unreadable draft: start clean
  }
  return empty();
}

type Ctx = {
  draft: CheckinDraft;
  update: (patch: Partial<CheckinDraft>) => void;
  reset: (start?: Partial<CheckinDraft>) => void;
  /** When the draft was last written to the phone (ms), for the "draft saved" hint. */
  savedAt: number | null;
};

const DraftContext = createContext<Ctx | null>(null);

/** Keeps the check-in being written while the user moves between its sub-screens (place, music, review…). */
export function CheckinDraftProvider({ children }: { children: ReactNode }) {
  const [draft, setDraft] = useState<CheckinDraft>(load);
  const [savedAt, setSavedAt] = useState<number | null>(null);
  useEffect(() => {
    try {
      if (draft.cigar) { localStorage.setItem(STORAGE_KEY, JSON.stringify(draft)); setSavedAt(Date.now()); }
      else localStorage.removeItem(STORAGE_KEY);
    } catch {
      // storage full or unavailable: the draft just stays in memory
    }
  }, [draft]);
  const update = useCallback((patch: Partial<CheckinDraft>) => setDraft((d) => ({ ...d, ...patch })), []);
  const reset = useCallback((start?: Partial<CheckinDraft>) => setDraft({ ...empty(), ...start }), []);
  const value = useMemo(() => ({ draft, update, reset, savedAt }), [draft, update, reset, savedAt]);
  return <DraftContext.Provider value={value}>{children}</DraftContext.Provider>;
}

export function useCheckinDraft() {
  const ctx = useContext(DraftContext);
  if (!ctx) throw new Error('useCheckinDraft must be used inside CheckinDraftProvider');
  return ctx;
}

/** Minutes between lighting and putting out the cigar, at least 1. */
export function minutesBetween(start: number, end: number) {
  return Math.max(1, Math.min(600, Math.round((end - start) / 60000)));
}

export function reviewTotal(s: ReviewScores) {
  const keys = ['appearance', 'draw', 'burn', 'flavor', 'aroma', 'overall'] as const;
  if (!keys.every((k) => typeof s[k] === 'number')) return null;
  return keys.reduce((sum, k) => sum + (s[k] ?? 0), 0);
}

export const SCORE_MAX = { appearance: 15, draw: 15, burn: 10, flavor: 30, aroma: 10, overall: 20 } as const;
