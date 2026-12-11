// Sends push notifications when someone you follow publishes. Called by four Database Webhooks (INSERT on `checkins`, `super_posts`, `cigar_changes` and `user_events`).
// Secrets: WEBHOOK_SECRET (any long random text; the same value goes in the webhook header `x-webhook-secret`).
import { createClient } from 'npm:@supabase/supabase-js@2';

type Loc = 'en' | 'pt' | 'es';
const TEXT: Record<Loc, { checkin: (n: string, c: string) => string; superTitle: (n: string) => string }> = {
  en: { checkin: (n, c) => `${n} checked in ${c}`, superTitle: (n) => `${n} posted a Super Post` },
  pt: { checkin: (n, c) => `${n} fez check-in: ${c}`, superTitle: (n) => `${n} publicou um Super Post` },
  es: { checkin: (n, c) => `${n} hizo check-in: ${c}`, superTitle: (n) => `${n} publicó un Super Post` },
};

Deno.serve(async (req) => {
  if (req.headers.get('x-webhook-secret') !== Deno.env.get('WEBHOOK_SECRET')) return new Response('forbidden', { status: 403 });
  const payload = await req.json();
  if (payload.type !== 'INSERT') return new Response('ignored');
  const rec = payload.record;
  const table: string = payload.table;
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);

  // Progress: badge earned, level reached, status change of a cigar you follow. Goes only to the person concerned.
  if (table === 'user_events') {
    const { data: me } = await db.from('profiles').select('locale, notify_progress').eq('id', rec.user_id).maybeSingle();
    if (!me || !me.notify_progress) return new Response('off');
    const l = ((me.locale ?? 'en') as Loc);
    const { data: toks } = await db.from('push_tokens').select('token').eq('user_id', rec.user_id);
    if (!toks?.length) return new Response('no tokens');
    const LV: Record<Loc, string[]> = {
      en: ['Newcomer', 'Apprentice', 'Aficionado', 'Connoisseur', 'Master', 'Legend'],
      pt: ['Iniciante', 'Aprendiz', 'Aficionado', 'Conhecedor', 'Mestre', 'Lenda'],
      es: ['Novato', 'Aprendiz', 'Aficionado', 'Conocedor', 'Maestro', 'Leyenda'],
    };
    let title = ''; let body: string | undefined; let url = '/points';
    if (rec.kind === 'level') {
      const n = Math.max(1, Math.min(6, Number(rec.ref)));
      const T = { en: 'New level reached!', pt: 'Novo nível alcançado!', es: '¡Nuevo nivel alcanzado!' };
      title = T[l]; body = `${LV[l][n - 1]} (${n}/6)`;
    } else if (rec.kind === 'badge') {
      const { data: b } = await db.from('badges').select('label_en, label_pt, label_es').eq('code', rec.ref).maybeSingle();
      const T = { en: 'New badge earned!', pt: 'Nova badge conquistada!', es: '¡Nueva insignia conseguida!' };
      title = T[l]; body = b ? (b as Record<string, string>)[`label_${l}`] : undefined; url = '/points';
    } else {
      const { data: c } = await db.from('cigars').select('line, vitola, brand:brands(name)').eq('id', rec.ref).maybeSingle();
      const name = [(c?.brand as { name?: string } | null)?.name, c?.line, c?.vitola].filter(Boolean).join(' ');
      const ST: Record<Loc, Record<string, string>> = {
        en: { limited: 'is now a limited edition', discontinued: 'was discontinued', regular: 'is now a regular production cigar' },
        pt: { limited: 'agora é edição limitada', discontinued: 'foi descontinuado', regular: 'agora é de linha regular' },
        es: { limited: 'ahora es edición limitada', discontinued: 'fue descontinuado', regular: 'ahora es de línea regular' },
      };
      title = `${name} ${ST[l][rec.detail] ?? ''}`.trim(); url = `/cigar/${rec.ref}`;
    }
    const msgs = toks.map((tk) => ({ to: tk.token, sound: 'default', channelId: 'social', data: { url }, title, body }));
    await fetch('https://exp.host/--/api/v2/push/send', {
      method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json' }, body: JSON.stringify(msgs),
    }).catch(() => null);
    return new Response(`progress ${msgs.length}`);
  }

  // Cigar added or edited: tell the moderators (admins), except the person who made the change.
  if (table === 'cigar_changes') {
    const { data: cigar } = await db.from('cigars').select('line, vitola, brand:brands(name)').eq('id', rec.cigar_id).maybeSingle();
    const name = [(cigar?.brand as { name?: string } | null)?.name, cigar?.line, cigar?.vitola].filter(Boolean).join(' ');
    const { data: admins } = await db.from('profiles').select('id, locale').eq('is_admin', true).neq('id', rec.changed_by ?? '00000000-0000-0000-0000-000000000000');
    if (!admins?.length) return new Response('no moderators');
    const { data: toks } = await db.from('push_tokens').select('token, user_id').in('user_id', admins.map((a) => a.id));
    const loc = new Map(admins.map((a) => [a.id, (a.locale ?? 'en') as Loc]));
    const MOD: Record<Loc, { added: string; edited: string }> = {
      en: { added: 'New cigar to review', edited: 'Cigar edited' },
      pt: { added: 'Charuto novo para revisar', edited: 'Charuto editado' },
      es: { added: 'Puro nuevo para revisar', edited: 'Puro editado' },
    };
    const msgs = (toks ?? []).map((tk) => ({
      to: tk.token, sound: 'default', channelId: 'social', data: { url: '/admin' },
      title: MOD[loc.get(tk.user_id) ?? 'en'][rec.kind === 'added' ? 'added' : 'edited'], body: name || undefined,
    }));
    for (let i = 0; i < msgs.length; i += 100) {
      await fetch('https://exp.host/--/api/v2/push/send', {
        method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json' }, body: JSON.stringify(msgs.slice(i, i + 100)),
      }).catch(() => null);
    }
    return new Response(`moderators ${msgs.length}`);
  }

  const { data: author } = await db.from('profiles').select('id, username, display_name, account_type, creator_status').eq('id', rec.user_id).single();
  if (!author) return new Response('no author');
  const isCreator = author.account_type === 'manufacturer' || author.creator_status === 'verified';
  const isSuper = table === 'super_posts';
  if (table === 'checkins' && rec.visibility === 'private') return new Response('private');

  let cigarName = '';
  let url = '/';
  if (table === 'checkins') {
    const { data: c } = await db.from('cigars').select('line, brand:brands(name)').eq('id', rec.cigar_id).single();
    cigarName = [(c?.brand as { name?: string } | null)?.name, c?.line].filter(Boolean).join(' ');
    url = `/checkin/${rec.id}`;
  } else {
    url = `/user/${author.username}`;
  }

  // followers who want this kind of notification
  const { data: rows } = await db.from('follows').select('follower_id, follower:profiles!follows_follower_id_fkey(locale, notify_friends, notify_creators)').eq('followee_id', author.id);
  const wanted = (rows ?? []).filter((r) => {
    const f = r.follower as unknown as { notify_friends: boolean; notify_creators: boolean } | null;
    if (!f) return false;
    return isSuper || isCreator ? f.notify_creators : f.notify_friends;
  });
  if (!wanted.length) return new Response('nobody');
  const { data: tokens } = await db.from('push_tokens').select('token, user_id').in('user_id', wanted.map((r) => r.follower_id));
  const localeOf = new Map(wanted.map((r) => [r.follower_id, ((r.follower as unknown as { locale: Loc }).locale ?? 'en') as Loc]));

  const name = author.display_name || author.username;
  const messages = (tokens ?? []).map((t) => {
    const l = TEXT[localeOf.get(t.user_id) ?? 'en'];
    return {
      to: t.token, sound: 'default', channelId: 'social', data: { url },
      title: isSuper ? l.superTitle(name) : l.checkin(name, cigarName),
      body: isSuper ? String(rec.body).slice(0, 140) : undefined,
    };
  });
  for (let i = 0; i < messages.length; i += 100) {
    await fetch('https://exp.host/--/api/v2/push/send', {
      method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json' }, body: JSON.stringify(messages.slice(i, i + 100)),
    }).catch(() => null);
  }
  return new Response(`sent ${messages.length}`);
});
