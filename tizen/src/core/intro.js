// Roadmap AP-4.2 – where a series' intro is, learned from jumps (same rules and household entry
// "couchpotato" → "intro" as the Fire TV, times in ms): a jump of 20 s – 4 min in the first
// 10 minutes, the same (± 20 s) in two different episodes → the intro is known and offered.
import { model } from './model.js';

export const FIXED_JUMP_MS = 85000;
const all = () => { const o = model.data.json('couchpotato', 'intro'); return o && typeof o === 'object' && !Array.isArray(o) ? o : {}; };

export function introMark(seriesId) {
  const m = all()[String(seriesId)];
  return m ? { from: +m.from || 0, to: +m.to || 0, n: +m.n || 0, ep: m.ep || '' } : null;
}

export function learnedIntro(seriesId) { const m = introMark(seriesId); return m && m.n >= 2 && m.to > m.from ? m : null; }

export function observeIntro(seriesId, episodeKey, from, to) {
  const jump = to - from;
  if (from > 600000 || jump < 20000 || jump > 240000) return;
  const o = all(), old = introMark(seriesId);
  let m;
  if (!old) m = { from, to, n: 1, ep: episodeKey };
  else if (old.ep === episodeKey) m = { from, to, n: old.n, ep: episodeKey };
  else if (Math.abs(old.from - from) <= 20000 && Math.abs(old.to - to) <= 20000) m = { from: Math.round((old.from + from) / 2), to: Math.round((old.to + to) / 2), n: old.n + 1, ep: episodeKey };
  else if (old.n >= 3) m = old;
  else m = { from, to, n: 1, ep: episodeKey };
  o[String(seriesId)] = m;
  model.data.setJSON('couchpotato', 'intro', o);
}
