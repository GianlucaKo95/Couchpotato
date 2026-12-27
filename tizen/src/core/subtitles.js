// Roadmap AP-4.1 – subtitles from OpenSubtitles through our edge function (key stays on the
// server). Samsung can't load a subtitle file into AVPlay without file access, so the cues are
// shown by the player as its own text (same box as the stream's subtitles). Kept in `big` storage.
import { CONFIG } from './config.js';
import { big } from './storage.js';
import { model } from './model.js';
import { MOVIE, SERIES } from './catalog.js';
import { details } from './tmdb.js';

function post(url, body) {
  return new Promise((resolve, reject) => {
    const x = new XMLHttpRequest();
    x.open('POST', url, true);
    x.timeout = 45000;
    x.setRequestHeader('Content-Type', 'application/json');
    x.setRequestHeader('apikey', CONFIG.supabaseKey);
    x.setRequestHeader('Authorization', 'Bearer ' + CONFIG.supabaseKey);
    x.onload = () => resolve({ status: x.status, text: x.responseText });
    x.onerror = () => reject(new Error('Keine Verbindung'));
    x.ontimeout = () => reject(new Error('Zeitüberschreitung'));
    x.send(JSON.stringify(body));
  });
}

const ts = (v) => { const p = v.trim().replace(',', '.').split(':').map(Number); return p.length === 3 ? p[0] * 3600 + p[1] * 60 + p[2] : p[0] * 60 + p[1]; };

/** WEBVTT → [{s, e, t}] in seconds, sorted. */
export function parseVtt(text) {
  const cues = [];
  for (const block of String(text).replace(/\r/g, '').split(/\n\n+/)) {
    const lines = block.split('\n');
    const i = lines.findIndex((l) => l.indexOf('-->') > 0);
    if (i < 0) continue;
    const m = lines[i].split('-->');
    const s = ts(m[0]), e = ts(m[1].trim().split(/\s+/)[0]);
    const t = lines.slice(i + 1).join('\n').replace(/<[^>]+>/g, '').trim();
    if (t && isFinite(s) && isFinite(e)) cues.push({ s, e, t });
  }
  return cues.sort((a, b) => a.s - b.s);
}

/** Text at time `sec` (binary search). */
export function cueAt(cues, sec) {
  let lo = 0, hi = cues.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1, c = cues[mid];
    if (sec < c.s) hi = mid - 1; else if (sec >= c.e) lo = mid + 1; else return c.t;
  }
  return '';
}

export async function fetchSubtitles(item, lang = 'de') {
  const key = 'subs.' + item.key + '.' + lang;
  const cached = await big.get(key);
  if (cached && cached.vtt) return { cues: parseVtt(cached.vtt), name: cached.name || '' };
  if (!CONFIG.supabaseUrl) throw new Error('Untertitel-Suche nicht eingerichtet');
  const ep = item.kind === 'episode';
  const body = { v: 1, lang, kind: ep ? 'episode' : 'movie', query: item.title };
  const e = ep ? item.seriesId != null && model.entry(SERIES, item.seriesId) : model.entry(MOVIE, item.streamId);
  if (e) {
    try { const d = await details(e); if (d && d.tmdbId) body.tmdb = d.tmdbId; } catch (_) { /* name only */ }
    if (!ep && e.year) body.year = String(e.year);
  }
  if (ep) {
    const m = /S(\d+)\s*E(\d+)/.exec(item.subtitle || '');
    if (!m) throw new Error('Staffel und Folge unbekannt');
    body.season = Number(m[1]); body.episode = Number(m[2]);
  }
  const r = await post(CONFIG.supabaseUrl + '/functions/v1/couchpotato-subtitles', body);
  let o = null;
  try { o = JSON.parse(r.text); } catch (_) { /* below */ }
  if (r.status < 200 || r.status > 299 || !o || !o.vtt) throw new Error((o && o.error) || 'Untertitel-Suche fehlgeschlagen');
  await big.set(key, { vtt: o.vtt, name: o.name || '', at: Date.now() });
  return { cues: parseVtt(o.vtt), name: o.name || '' };
}
