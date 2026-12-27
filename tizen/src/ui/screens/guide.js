// Roadmap AP-2.4 on Samsung – TV-Guide like on the Fire TV: channels down, 3 hours across, from
// the own programme guide (core/guide.js, no request). The grid is one focus target with its own
// cursor (channel + point in time): ◀ ▶ previous/next show, ▲ ▼ same time on the next channel,
// OK on a running show = watch, on a later one = reminder (AP-3.3) on/off.
import { h, clear } from '../dom.js';
import { app } from '../app.js';
import * as F from '../focus.js';
import { K } from '../keys.js';
import { model } from '../../core/model.js';
import { guide } from '../../core/guide.js';
import { player } from '../player.js';
import { hhmm } from '../../core/epg.js';
import { reminders } from '../../core/reminders.js';
import { lists } from '../../core/lists.js';

const HOUR = 36e5, SLOT = HOUR / 2, WINDOW = 3 * HOUR;
const ROW_H = 74, ROWS = 8, CH_W = 300, GRID_W = 1920 - 96 * 2 - CH_W;
const floorSlot = (t) => t - (((t % SLOT) + SLOT) % SLOT);
const DAYS = ['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'];

export class GuideScreen {
  constructor() {
    this.filter = 'fav';
    this.row = 0;
    this.t0 = floorSlot(Date.now());
    this.cursor = Date.now();
    this.defaultFid = 'guide-grid';
  }

  get channels() {
    const favs = model.favorites.filter((c) => guide.has(c.id));
    if (this.filter.indexOf(lists.PREFIX) === 0) { const l = lists.get(this.filter.slice(lists.PREFIX.length)); return l ? l.channels.filter((c) => guide.has(c.id)) : []; }
    if (this.filter === 'fav' && favs.length) return favs;
    const ids = {};
    favs.forEach((c) => { ids[c.id] = 1; });
    return favs.concat(model.catalog.entries.filter((e) => e.kind === 'l' && guide.has(e.itemId) && !ids[e.itemId])
      .map((e) => ({ id: e.itemId, name: e.name, logo: e.image || null, cat: e.cat || null })));
  }

  at(c, t) { return guide.showsFor(c.id).find((s) => s.start <= t && s.stop > t) || null; }

  render() {
    const el = clear(this.el);
    el.className = 'screen guide';
    const chans = this.channels;
    this.list = chans;
    this.row = Math.min(this.row, Math.max(0, chans.length - 1));
    const d = new Date(this.t0);
    const pill = (id, label) => h('button.pill.focusable', { class: this.filter === id ? 'on' : '', dataset: { fid: 'gf-' + id }, onclick: () => { this.filter = id; this.row = 0; app.refresh(); } }, label);
    el.append(
      h('div.guide-head', { dataset: { row: 'ghead' } },
        h('h1', null, 'TV-Guide'), h('span.muted', null, `${DAYS[d.getDay()]}, ${d.getDate()}.${d.getMonth() + 1}.`),
        h('div.spacer'), pill('fav', 'Favoriten'), lists.all().map((l) => pill(lists.PREFIX + l.name, l.name)), pill('all', 'Alle mit Programm')),
      this.info = h('div.guide-info'),
      chans.length ? (this.grid = h('div.guide-grid.focusable', { dataset: { fid: 'guide-grid' }, tabIndex: -1 })) : h('p.muted.guide-empty', null,
        guide.loadedAt ? 'Keiner deiner Favoriten hat Programm – „Alle mit Programm“ zeigt die Sender, die eins haben.'
          : 'Noch kein Programm geladen – Einstellungen → IPTV-Zugang → Programm (EPG) → Jetzt laden.'));
    if (chans.length) this.draw();
  }

  draw() {
    const g = clear(this.grid), now = Date.now(), chans = this.list;
    const x = (t) => Math.round((t - this.t0) / WINDOW * GRID_W);
    const first = Math.max(0, Math.min(this.row - 2, chans.length - ROWS));
    const ruler = h('div.guide-ruler');
    for (let k = 0; k < WINDOW / SLOT; k++) ruler.appendChild(h('span', { style: { left: (CH_W + x(this.t0 + k * SLOT)) + 'px' } }, hhmm(this.t0 + k * SLOT)));
    g.appendChild(ruler);
    chans.slice(first, first + ROWS).forEach((c, k) => {
      const i = first + k;
      const row = h('div.guide-row', { class: i === this.row ? 'cur' : '', style: { top: (40 + k * ROW_H) + 'px' } },
        h('div.guide-ch', null, c.name));
      for (const s of guide.showsFor(c.id)) {
        if (s.stop <= this.t0 || s.start >= this.t0 + WINDOW) continue;
        const a = Math.max(s.start, this.t0), b = Math.min(s.stop, this.t0 + WINDOW);
        const sel = i === this.row && s.start <= this.cursor && s.stop > this.cursor;
        const running = s.start <= now && s.stop > now;
        const rem = s.start > now && reminders.has(c.id, s.start);
        row.appendChild(h('div.guide-show', {
          class: (sel ? 'sel ' : '') + (running ? 'run' : ''),
          style: { left: (CH_W + x(a)) + 'px', width: Math.max(4, x(b) - x(a) - 4) + 'px' },
        }, (rem ? '⏰ ' : '') + s.title));
      }
      g.appendChild(row);
    });
    if (now >= this.t0 && now < this.t0 + WINDOW) g.appendChild(h('div.guide-now', { style: { left: (CH_W + x(now)) + 'px' } }));
    // what the cursor is on
    const c = chans[this.row], s = c && this.at(c, this.cursor);
    clear(this.info);
    if (s) {
      const running = s.start <= now && s.stop > now;
      const hint = running ? 'läuft · OK: ansehen' : s.start > now ? (reminders.has(c.id, s.start) ? 'Erinnerung an · OK: aus' : 'OK: erinnern') : 'vorbei';
      this.info.append(h('h2', null, s.title), h('p.muted', null, `${c.name} · ${hhmm(s.start)}–${hhmm(s.stop)} · ${hint}`));
    } else this.info.append(h('p.muted', null, 'Kein Programm zu dieser Zeit'));
  }

  onKey(code) {
    if (!this.grid || F.focused() !== this.grid) return false;
    const chans = this.list, c = chans[this.row];
    if (!c) return false;
    const cur = this.at(c, this.cursor), now = Date.now();
    switch (code) {
      case K.RIGHT:
        this.cursor = Math.min(cur ? cur.stop : this.cursor + SLOT, now + 7 * 864e5);
        if (this.cursor >= this.t0 + WINDOW - SLOT) this.t0 = floorSlot(this.cursor - SLOT);
        break;
      case K.LEFT: {
        const shows = guide.showsFor(c.id), ref = cur ? cur.start : this.cursor;
        let prev = null;
        for (const s of shows) if (s.stop <= ref) prev = s;
        this.cursor = Math.max(prev ? prev.start : this.cursor - SLOT, now - 6 * HOUR);
        if (this.cursor < this.t0) this.t0 = floorSlot(this.cursor);
        break;
      }
      case K.DOWN: if (this.row < chans.length - 1) this.row++; break;
      case K.UP: if (this.row > 0) { this.row--; break; } return false;   // first row: up to the pills
      case K.ENTER:
        if (!cur) return true;
        if (cur.start <= now && cur.stop > now) { player.playLive(chans, c, 'TV-Guide'); return true; }
        if (cur.start > now) {
          const on = reminders.toggle(c, cur);
          app.toast(on ? `Erinnerung: ${cur.title} um ${hhmm(cur.start)}` : 'Erinnerung gelöscht');
        }
        break;
      default: return false;
    }
    this.draw();
    return true;
  }
}
