/** Recognizes YouTube / Vimeo links so a post can show a preview card (we only store the link, never the video). */
export type VideoLink = { provider: 'youtube' | 'vimeo'; id: string; url: string; thumb: string | null };

export function parseVideo(raw: string | null | undefined): VideoLink | null {
  if (!raw) return null;
  let u: URL;
  try { u = new URL(raw.trim()); } catch { return null; }
  if (u.protocol !== 'https:') return null;
  const host = u.hostname.replace(/^(www\.|m\.)/, '');
  if (host === 'youtu.be') {
    const id = u.pathname.slice(1).split('/')[0];
    return id ? yt(id, u.href) : null;
  }
  if (host === 'youtube.com') {
    const id = u.searchParams.get('v') ?? (/^\/(shorts|embed|live)\/([\w-]+)/.exec(u.pathname)?.[2] ?? '');
    return id ? yt(id, u.href) : null;
  }
  if (host === 'vimeo.com') {
    const id = /\/(\d+)/.exec(u.pathname)?.[1];
    return id ? { provider: 'vimeo', id, url: u.href, thumb: null } : null;
  }
  return null;
}

const yt = (id: string, url: string): VideoLink => ({ provider: 'youtube', id, url, thumb: `https://img.youtube.com/vi/${id}/hqdefault.jpg` });
