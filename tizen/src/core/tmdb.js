// TMDB (themoviedb.org) – same rules as Tmdb.kt on the Fire TV: German texts, FSK, cast, rating,
// trailer, "Auch bei". A separate service: these requests never reach the IPTV provider.
// Every answer (also "not found") is kept on the TV, so each title is asked for once.
import { big } from './storage.js';

/* global __CP_TMDB_TOKEN__ */
const TOKEN = typeof __CP_TMDB_TOKEN__ === 'string' ? __CP_TMDB_TOKEN__ : '';
const IMG = 'https://image.tmdb.org/t/p';
const DAY = 864e5;

export const tmdbEnabled = () => TOKEN.length > 0;

/** GET with a timeout (fetch can hang for ever on Samsung TVs); v4 token as Bearer, v3 key as api_key. */
function get(path) {
  return new Promise((resolve, reject) => {
    const v4 = TOKEN.length > 40;
    const url = 'https://api.themoviedb.org/3/' + path + (v4 ? '' : (path.indexOf('?') >= 0 ? '&' : '?') + 'api_key=' + TOKEN);
    const x = new XMLHttpRequest();
    x.open('GET', url);
    x.timeout = 15000;
    x.setRequestHeader('Accept', 'application/json');
    if (v4) x.setRequestHeader('Authorization', 'Bearer ' + TOKEN);
    x.onload = () => {
      if (x.status === 401) return reject(new Error('TMDB-Schlüssel ungültig'));
      if (x.status < 200 || x.status > 299) return reject(new Error('TMDB antwortet mit HTTP ' + x.status));
      try { resolve(JSON.parse(x.responseText)); } catch (e) { reject(e); }
    };
    x.onerror = () => reject(new Error('TMDB nicht erreichbar'));
    x.ontimeout = () => reject(new Error('TMDB antwortet nicht'));
    x.send();
  });
}

const PREFIX = /^\s*(\|[^|]{1,12}\||\[[^\]]{1,12}\]|[A-Z]{2,4}\s*[-:|]\s+)/;
const YEAR = /[([]?\b(19\d\d|20\d\d)\b[)\]]?/;
const NOISE = /[([][^)\]]*[)\]]|\b(4K|UHD|FHD|HD|SD|HEVC|H265|MULTI|DE|GER|GERMAN|OmU|DUAL)\b/gi;

/** "DE - Der Pate (1972) [4K]" → ["Der Pate", "1972"] (same as Tmdb.cleanName) */
export function cleanName(raw) {
  let s = String(raw || '').replace(PREFIX, '');
  const m = s.match(YEAR);
  const year = m ? m[1] : null;
  s = s.replace(new RegExp(YEAR.source, 'g'), ' ').replace(NOISE, ' ');
  s = s.replace(/\s+/g, ' ').trim().replace(/^[-:| ]+|[-:| ]+$/g, '');
  return [s, year];
}

async function search(tv, rawName, year) {
  const [name, nameYear] = cleanName(rawName);
  if (!name) return null;
  const y = year || nameYear;
  const type = tv ? 'tv' : 'movie';
  const q = encodeURIComponent(name);
  const yp = !y ? '' : tv ? '&first_air_date_year=' + y : '&year=' + y;
  let r = (await get(`search/${type}?query=${q}&language=de-DE${yp}`)).results;
  if ((!r || !r.length) && yp) r = (await get(`search/${type}?query=${q}&language=de-DE`)).results;   // year may be off by one
  const first = r && r[0];
  return first && first.id > 0 ? first.id : null;
}

const objs = (a) => (Array.isArray(a) ? a.filter((o) => o && typeof o === 'object') : []);
const s = (v) => (typeof v === 'string' && v.trim() ? v : null);

/** The parts the screens use (small enough to keep for every title). */
export function parse(o, tv) {
  const date = tv ? s(o.first_air_date) : s(o.release_date);
  const credits = o.credits || {};
  const cast = objs(credits.cast).slice(0, 8).map((c) => (s(c.character) ? `${c.name} (${c.character})` : c.name)).filter(Boolean);
  const director = (tv ? objs(o.created_by).map((c) => s(c.name)) : objs(credits.crew).filter((c) => c.job === 'Director').map((c) => s(c.name)))
    .filter(Boolean).slice(0, 2).join(', ') || null;
  let fsk;
  if (tv) {
    const de = objs(o.content_ratings && o.content_ratings.results).find((r) => r.iso_3166_1 === 'DE');
    fsk = de && s(de.rating);
  } else {
    const de = objs(o.release_dates && o.release_dates.results).find((r) => r.iso_3166_1 === 'DE');
    const c = de && objs(de.release_dates).map((r) => s(r.certification)).find(Boolean);
    fsk = c || null;
  }
  fsk = fsk ? fsk.replace(/\D/g, '') || null : null;
  const trailer = objs(o.videos && o.videos.results)
    .filter((v) => v.site === 'YouTube' && (v.type === 'Trailer' || v.type === 'Teaser'))
    .sort((a, b) => (a.iso_639_1 === 'de' ? 0 : 1) - (b.iso_639_1 === 'de' ? 0 : 1))[0];
  const country = tv ? (Array.isArray(o.origin_country) && s(o.origin_country[0])) || null
    : (objs(o.production_countries)[0] || {}).iso_3166_1 || null;
  const runtime = tv ? (Array.isArray(o.episode_run_time) && o.episode_run_time[0]) || 0 : o.runtime || 0;
  return {
    tmdbId: o.id > 0 ? o.id : null, tv,
    plot: s(o.overview), tagline: s(o.tagline),
    genres: objs(o.genres).map((g) => s(g.name)).filter(Boolean),
    year: date && /^\d{4}/.test(date) ? date.slice(0, 4) : null,
    runtimeMin: runtime,
    rating: Math.min(Math.max(Number(o.vote_average) || 0, 0), 10),
    votes: o.vote_count | 0,
    fsk, cast, director, country,
    trailer: trailer ? trailer.key : null,
    backdrop: s(o.backdrop_path) ? IMG + '/w1280' + o.backdrop_path : null,
    poster: s(o.poster_path) ? IMG + '/w500' + o.poster_path : null,
  };
}

const memo = new Map();

/**
 * Details of a catalogue entry ({kind 'm'|'s', itemId, name, year, tmdb}). null = TMDB off or
 * doesn't know it (asked again after a week). Throws when TMDB can't be reached.
 */
export async function details(e) {
  if (!tmdbEnabled()) return null;
  const tv = e.kind === 's';
  const key = `tmdb.${e.kind}_${e.itemId}`;
  if (memo.has(key)) return memo.get(key);
  const cached = await big.get(key);
  if (cached) {
    if (!cached.notFound) { memo.set(key, cached.d); return cached.d; }
    if (Date.now() - cached.at < 7 * DAY) return null;
  }
  const id = e.tmdb || (await search(tv, e.name, e.year));
  if (!id) { await big.set(key, { notFound: true, at: Date.now() }); return null; }
  const append = tv ? 'credits,content_ratings,videos' : 'credits,release_dates,videos';
  const json = await get(`${tv ? 'tv' : 'movie'}/${id}?language=de-DE&append_to_response=${append}&include_video_language=de,en`);
  const d = parse(json, tv);
  await big.set(key, { d, at: Date.now() });
  memo.set(key, d);
  return d;
}

/** Streaming services in Germany that also have it ("Auch bei"); kept 3 days. */
export async function providers(tv, tmdbId) {
  if (!tmdbEnabled() || !tmdbId) return [];
  const key = `tmdbprov.${tv ? 'tv' : 'movie'}_${tmdbId}`;
  const cached = await big.get(key);
  if (cached && Date.now() - cached.at < 3 * DAY) return cached.list;
  const res = await get(`${tv ? 'tv' : 'movie'}/${tmdbId}/watch/providers`);
  const de = res && res.results && res.results.DE;
  const seen = new Set();
  const list = ['flatrate', 'free', 'ads'].reduce((all, k) => all.concat(objs(de && de[k])), [])
    .sort((a, b) => (a.display_priority == null ? 99 : a.display_priority) - (b.display_priority == null ? 99 : b.display_priority))
    .map((p) => s(p.provider_name)).filter((n) => n && !seen.has(n) && seen.add(n));
  await big.set(key, { list, at: Date.now() });
  return list;
}
