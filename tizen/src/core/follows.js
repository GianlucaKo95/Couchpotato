// Roadmap AP-3.5 – "Team folgen": words you follow ("Bayern", "Formel 1", "Tatort"), per profile,
// the same household entry as on the Fire TV ("couchpotato" → "follow" + profile). They fill the row
// "Heute live" and set reminders by themselves; without any, the row shows the big sports.
import { model } from './model.js';
import { guide } from './guide.js';
import { reminders } from './reminders.js';

export const DEFAULTS = ['Bundesliga', 'Champions League', 'Europa League', 'DFB-Pokal', 'Länderspiel', 'Formel 1', 'Handball', 'Darts', 'Boxen', 'NFL'];
const key = () => 'follow' + (model.profile.suffix || '');

export const follows = {
  all() { const v = model.data.json('couchpotato', key()); return Array.isArray(v) ? v.filter((x) => typeof x === 'string' && x.trim()) : []; },
  has(term) { const t = String(term).trim().toLowerCase(); return this.all().some((x) => x.toLowerCase() === t); },
  toggle(term) {
    const t = String(term).trim().slice(0, 40), l = this.all();
    const on = !l.some((x) => x.toLowerCase() === t.toLowerCase());
    model.data.setJSON('couchpotato', key(), on ? l.concat([t]) : l.filter((x) => x.toLowerCase() !== t.toLowerCase()));
    return on;
  },
};

const endOfToday = () => { const d = new Date(); d.setHours(23, 59, 59, 0); return d.getTime(); };

/** Shows matching the words that run now or start until `until`; one per title + start, favourites win. */
export function matching(terms, until = endOfToday(), limit = 30) {
  if (!terms.length) return [];
  const words = terms.map((t) => t.toLowerCase()), now = Date.now();
  const fav = new Set(model.favorites.map((c) => c.id));
  const best = {};
  for (const sid of Object.keys(guide.map)) {
    const id = Number(sid);
    for (const s of guide.ch[guide.map[sid]] || []) {
      if (s[1] <= now || s[0] > until) continue;
      const t = s[2].toLowerCase();
      if (!words.some((w) => t.indexOf(w) >= 0)) continue;
      const k = s[2] + '@' + s[0], old = best[k];
      if (!old || (fav.has(id) && !fav.has(old.id))) best[k] = { id, show: { start: s[0], stop: s[1], title: s[2] } };
    }
  }
  return Object.keys(best).map((k) => best[k]).sort((a, b) => a.show.start - b.show.start).slice(0, limit);
}

export function channelOf(id) {
  const e = model.catalog.entries.find((x) => x.kind === 'l' && x.itemId === id);
  return e ? { id: e.itemId, name: e.name, logo: e.image || null, cat: e.cat || null } : null;
}

/** What you follow gets reminders by itself (next 36 hours, at most 12 at a time). */
export function followReminders() {
  const terms = follows.all();
  if (!terms.length) return;
  const now = Date.now();
  for (const h of matching(terms, now + 36 * 36e5)) {
    if (h.show.start <= now || reminders.all().filter((r) => r.stop > now).length >= 12) continue;
    if (reminders.all().some((r) => (r.ch === h.id || r.title === h.show.title) && r.start === h.show.start)) continue;
    const c = channelOf(h.id);
    if (c) reminders.toggle(c, h.show);
  }
}
