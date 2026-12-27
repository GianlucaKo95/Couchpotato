// Roadmap AP-2.1 on Samsung – the own programme guide, like EpgStore.kt on the Fire TV:
// the provider's xmltv.php + the epg_channel_id of every channel (2 requests a day, background
// budget; by hand without hourly limit) and the backup guide epgshare01 for German channels
// (separate service, no provider request). Matched by id, then by the cleaned-up name
// ("DE: ZDF HD" / "ZDF.de" → "zdf"); names on screen stay as they are.
//
// Old TVs (2017, Chromium 47) can't hold the 25 MB backup file as one string: it is unpacked and
// parsed piece by piece, and only shows of channels in the catalogue are kept.
import { Gunzip, strToU8 } from 'fflate';
import { gate, LOCK_CODES } from './gate.js';
import { httpGet } from './xtream.js';
import { big, local } from './storage.js';

export const EXTRA_URL = 'https://epgshare01.online/epgshare01/epg_ripper_DE1.xml.gz';
const THIN = 20;
const DAY = 864e5;

const PREFIX = /^\s*(\|[^|]{1,12}\||\[[^\]]{1,12}]|\([^)]{1,12}\)|[A-Z]{2,3}\s*[:|▎•]\s*|[A-Z]{2,3}\s+-\s+)/;
const DOMAIN = /\.(de|at|ch|tv|com|uk|it|fr|tr|nl|be|pl|es)$/i;
const TAGS = /\b(uhd|fhd|hd|sd|4k|8k|hevc|h\.?265|h\.?264|raw|backup|vip|50fps|60fps|1080p|720p)\b/g;
const SUPER = /[ᴴᴰʰᵈᴿᴬᵂᵁˢ]+/g;

/** Same as EpgStore.clean on the Fire TV. */
export function clean(raw) {
  let s = String(raw || '').replace(SUPER, ' ').trim();
  s = s.replace(DOMAIN, '').replace(PREFIX, '').toLowerCase()
    .replace(/ä/g, 'a').replace(/ö/g, 'o').replace(/ü/g, 'u').replace(/ß/g, 'ss');
  s = s.replace(/\([^)]*\)|\[[^\]]*]/g, ' ').replace(TAGS, ' ');
  return s.replace(/[^a-z0-9+]/g, '');
}

function xmltvTime(v) {
  const m = /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)\s*([+-]\d{4})?/.exec(String(v || '').trim());
  if (!m) return 0;
  let t = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]);
  if (m[7]) { const sign = m[7][0] === '-' ? -1 : 1; t -= sign * (Number(m[7].slice(1, 3)) * 60 + Number(m[7].slice(3))) * 60000; }
  return t;
}

const unesc = (s) => s.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#(\d+);/g, (_, n) => String.fromCharCode(+n));

/**
 * XMLTV read in pieces: feed(text) as it arrives, end() at the end. Keeps channels (id, names)
 * and shows from 6 hours back on.
 */
class XmltvReader {
  constructor() { this.buf = ''; this.channels = []; this.index = {}; this.shows = []; this.keepFrom = Date.now() - 6 * 36e5; }
  idx(id) {
    if (this.index[id] == null) { this.index[id] = this.channels.length; this.channels.push({ id, names: [] }); this.shows.push([]); }
    return this.index[id];
  }
  feed(text) {
    this.buf += text;
    const cut = Math.max(this.buf.lastIndexOf('</programme>'), this.buf.lastIndexOf('</channel>'));
    if (cut < 0) { if (this.buf.length > 4e6) this.buf = this.buf.slice(-2e6); return; }
    const end = this.buf.indexOf('>', cut) + 1;
    this.scan(this.buf.slice(0, end));
    this.buf = this.buf.slice(end);
  }
  end() { this.scan(this.buf); this.buf = ''; }
  scan(s) {
    const re = /<channel\s+id="([^"]*)"[^>]*>([\s\S]*?)<\/channel>|<programme\s([^>]*)>([\s\S]*?)<\/programme>/g;
    let m;
    while ((m = re.exec(s))) {
      if (m[1] != null) {
        const c = this.channels[this.idx(unesc(m[1]))];
        const nre = /<display-name[^>]*>([^<]*)<\/display-name>/g;
        let n;
        while ((n = nre.exec(m[2]))) c.names.push(unesc(n[1]).trim());
      } else {
        const a = m[3];
        const ch = /channel="([^"]*)"/.exec(a), st = /start="([^"]*)"/.exec(a), sp = /stop="([^"]*)"/.exec(a);
        const t = /<title[^>]*>([^<]*)<\/title>/.exec(m[4]);
        if (!ch || !st || !sp || !t) continue;
        const stop = xmltvTime(sp[1]);
        if (stop < this.keepFrom) continue;
        this.shows[this.idx(unesc(ch[1]))].push([xmltvTime(st[1]), stop, unesc(t[1]).trim()]);
      }
    }
  }
}

function lookup(r) {
  const exact = {}, byClean = {};
  r.channels.forEach((c, i) => {
    const key = c.id.toLowerCase();
    if (exact[key] == null) exact[key] = i;
    [c.id].concat(c.names).map(clean).filter((k) => k.length >= 2).forEach((k) => {
      const old = byClean[k];
      if (old == null || r.shows[i].length > r.shows[old].length) byClean[k] = i;
    });
  });
  return { exact, byClean };
}

function getBinary(url, timeout) {
  return new Promise((resolve, reject) => {
    const x = new XMLHttpRequest();
    x.open('GET', url, true);
    x.responseType = 'arraybuffer';
    x.timeout = timeout;
    x.onload = () => (x.status >= 200 && x.status < 300 ? resolve(new Uint8Array(x.response)) : reject(new Error('HTTP ' + x.status)));
    x.ontimeout = () => reject(new Error('keine Antwort'));
    x.onerror = () => reject(new Error('nicht erreichbar'));
    x.send();
  });
}

/** The backup guide: unpacked and read in 256 KB pieces. */
async function readExtra() {
  const bytes = await getBinary(EXTRA_URL, 90000);
  const r = new XmltvReader();
  const dec = new TextDecoder('utf-8');
  const gz = new Gunzip((chunk, final) => { r.feed(dec.decode(chunk, { stream: !final })); });
  const step = 262144;
  for (let i = 0; i < bytes.length; i += step) {
    gz.push(bytes.subarray(i, Math.min(i + step, bytes.length)), i + step >= bytes.length);
    if (i % (step * 4) === 0) await new Promise((res) => setTimeout(res, 0));   // let the screen breathe
  }
  r.end();
  return r;
}

export class GuideStore {
  constructor() { this.map = {}; this.ch = []; this.report = null; this.busy = false; this.ready = this.load(); }

  async load() {
    const g = await big.get('guide_v1');
    if (g && g.map) { this.map = g.map; this.ch = g.ch; this.report = g.report || null; }
  }

  get loadedAt() { return this.report ? this.report.at : 0; }
  has(id) { return this.map[id] != null; }
  showsFor(id) {
    const i = this.map[id];
    return i == null ? [] : (this.ch[i] || []).map((s) => ({ start: s[0], stop: s[1], title: s[2] }));
  }

  /**
   * AP-2.7 – search the whole guide: running now first, then by start time; nothing that is over.
   * One channel per guide entry (favourites win over HD/SD twins).
   */
  search(query, prefer) {
    const q = String(query || '').trim().toLowerCase();
    if (q.length < 3) return [];
    const now = Date.now(), streamOf = {};
    for (const sid of Object.keys(this.map)) {
      const gi = this.map[sid], old = streamOf[gi];
      if (old == null || (prefer && prefer.has(Number(sid)) && !prefer.has(old))) streamOf[gi] = Number(sid);
    }
    const hits = [];
    this.ch.forEach((list, gi) => {
      const sid = streamOf[gi];
      if (sid == null) return;
      for (const s of list) if (s[1] > now && s[2].toLowerCase().indexOf(q) >= 0) hits.push({ id: sid, show: { start: s[0], stop: s[1], title: s[2] } });
    });
    return hits.sort((a, b) => ((a.show.start <= now ? 0 : 1) - (b.show.start <= now ? 0 : 1)) || a.show.start - b.show.start).slice(0, 40);
  }

  /** Once a day in the background budget; manual = by hand (no hourly limit). */
  async refresh(model, { manual = false, force = false } = {}) {
    if (this.busy || !model.client) return null;
    if (!force && Date.now() - this.loadedAt < DAY) return null;
    if (!manual && Date.now() - local.get('guideTriedAt', 0) < 3 * 36e5) return null;
    local.set('guideTriedAt', Date.now());
    const channels = model.catalog.entries.filter((e) => e.kind === 'l');
    if (!channels.length) return null;
    this.busy = true;
    try {
      const bg = !manual;
      const client = Object.assign(Object.create(Object.getPrototypeOf(model.client)), model.client, { background: bg });
      const u = encodeURIComponent(client.login.user), p = encodeURIComponent(client.login.password);
      // 1) epg_channel_id of every channel
      const epgIds = {};
      const streams = await client.get(client.api('get_live_streams'), 90000);
      (Array.isArray(streams) ? streams : []).forEach((o) => { if (o && o.epg_channel_id) epgIds[o.stream_id] = String(o.epg_channel_id).trim(); });
      // 2) the provider's guide (raw XML, same brake and lock detection as every request)
      const xml = await gate.run(async () => {
        const res = await httpGet(`${client.base}/xmltv.php?username=${u}&password=${p}`, 90000);
        if (LOCK_CODES.indexOf(res.status) >= 0) { gate.blockNow(); throw new Error('Anbieter sperrt gerade (HTTP ' + res.status + ')'); }
        if (res.status < 200 || res.status >= 300) throw new Error('Programm: HTTP ' + res.status);
        return res;
      }, { background: bg });
      const own = new XmltvReader();
      own.feed(xml.text || ''); own.end();
      // 3) the backup guide (separate service)
      let extra = null, extraError = null;
      try { extra = await readExtra(); } catch (e) { extraError = e.message || String(e); }
      const a = lookup(own), b = extra ? lookup(extra) : null;
      const map = {}, kept = [], keepIdx = {};
      const keep = (src, i, tag) => {
        const k = tag + i;
        if (keepIdx[k] == null) { keepIdx[k] = kept.length; kept.push(src.shows[i].sort((x, y) => x[0] - y[0])); }
        return keepIdx[k];
      };
      let byId = 0, byName = 0, byExtra = 0;
      for (const e of channels) {
        const eid = epgIds[e.itemId];
        let viaId = eid != null ? (a.exact[eid.toLowerCase()] != null ? a.exact[eid.toLowerCase()] : a.byClean[clean(eid)]) : null;
        if (viaId != null && !own.shows[viaId].length) viaId = null;
        let viaName = viaId == null ? a.byClean[clean(e.provName || e.name)] : null;
        if (viaName != null && !own.shows[viaName].length) viaName = null;
        const mine = viaId != null ? viaId : viaName;
        let other = b ? (eid != null && b.exact[eid.toLowerCase()] != null ? b.exact[eid.toLowerCase()] : b.byClean[clean(e.provName || e.name)]) : null;
        if (other != null && !extra.shows[other].length) other = null;
        const ownN = mine != null ? own.shows[mine].length : 0, otherN = other != null ? extra.shows[other].length : 0;
        if (mine != null && (other == null || ownN >= THIN || ownN >= otherN)) { map[e.itemId] = keep(own, mine, 'a'); if (viaId != null) byId++; else byName++; }
        else if (other != null) { map[e.itemId] = keep(extra, other, 'b'); byExtra++; }
      }
      const total = kept.reduce((n, l) => n + l.length, 0);
      const to = kept.reduce((m, l) => Math.max(m, l.length ? l[l.length - 1][1] : 0), 0);
      this.report = { at: Date.now(), bytes: (xml.text || '').length, gc: own.channels.length, xc: extra ? extra.channels.length : 0, shows: total, byId, byName, byExtra, to, xerr: extraError };
      this.map = map; this.ch = kept;
      await big.set('guide_v1', { map, ch: kept, report: this.report });
      return this.report;
    } finally {
      this.busy = false;
    }
  }
}

export const guide = new GuideStore();
export const _test = { XmltvReader, xmltvTime, strToU8 };
