// Search across films, series and channels – in the catalogue on this TV, no request to the provider.
import { h, clear } from '../dom.js';
import { app } from '../app.js';
import { model } from '../../core/model.js';
import { row, posterCard, channelCard } from '../parts.js';
import { field } from '../widgets.js';
import { openEntry } from './actions.js';
import { player } from '../player.js';
import { guide } from '../../core/guide.js';
import { reminders } from '../../core/reminders.js';
import { hhmm } from '../../core/epg.js';
import { follows, followReminders } from '../../core/follows.js';

const DAYS = ['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'];

/** AP-3.5 – follow the word: "Heute live" and reminders by itself. */
function followCard(q, refresh) {
  const on = follows.has(q);
  return h('button.show-card.focusable', {
    dataset: { fid: 'sp-follow' },
    onclick: () => {
      const now = follows.toggle(q);
      if (now) followReminders();
      app.toast(now ? `Du folgst „${q}“ – Erinnerungen kommen von selbst` : `Du folgst „${q}“ nicht mehr`);
      refresh();
    },
  }, h('div.show-title', null, on ? `„${q}“ folgst du` : `„${q}“ folgen`), h('div.sub', null, on ? 'OK: nicht mehr folgen' : 'Heute live + Erinnerungen'));
}

/** AP-2.7 – a show found in the programme guide: running = watch, later = reminder. */
export function showCard(hit, refresh) {
  const e = model.catalog.entries.find((x) => x.kind === 'l' && x.itemId === hit.id);
  const c = e ? { id: e.itemId, name: e.name, logo: e.image || null, cat: e.cat || null } : { id: hit.id, name: '', logo: null, cat: null };
  const s = hit.show, now = Date.now(), d = new Date(s.start);
  const running = s.start <= now;
  const sameDay = new Date().toDateString() === d.toDateString();
  const when = running ? 'läuft jetzt' : sameDay ? 'heute ' + hhmm(s.start) : DAYS[d.getDay()] + ' ' + hhmm(s.start);
  const rem = !running && reminders.has(c.id, s.start);
  return h('button.show-card.focusable', {
    dataset: { fid: 'sp-' + hit.id + '-' + s.start },
    onclick: () => {
      if (running) { player.playLive([c], c, 'Suche'); return; }
      const on = reminders.toggle(c, s);
      app.toast(on ? `Erinnerung: ${s.title} · ${when}` : 'Erinnerung gelöscht');
      refresh();
    },
  }, h('div.show-title', null, (rem ? '⏰ ' : '') + s.title), h('div.sub', null, `${when} · ${c.name}`));
}

export class SearchScreen {
  constructor() { this.query = ''; this.defaultFid = 'q'; this.live = false; }

  /** Left for a title or the player: when you come back much later, the search starts empty. */
  hide() { this.leftAt = Date.now(); }

  render() {
    if (this.leftAt && Date.now() - this.leftAt > 10 * 60e3) { this.query = ''; this.lastFid = null; }
    this.leftAt = 0;
    const el = clear(this.el);
    el.className = 'screen search';
    const res = this.query.trim().length >= 2 ? model.search(this.query) : null;
    const channels = res ? res.l.map((e) => ({ id: e.itemId, name: e.name, logo: e.image, cat: e.cat })) : [];
    const shows = this.query.trim().length >= 3 ? guide.search(this.query, new Set(model.favorites.map((c) => c.id))) : [];
    let timer;
    el.append(
      h('div.search-bar', null, field('Suche', this.query, {
        fid: 'q', placeholder: 'Film, Serie oder Sender',
        onchange: (v) => { this.query = v; clearTimeout(timer); timer = setTimeout(() => this.update(), 400); },
        onsubmit: (v) => { this.query = v; this.update(); },
      })),
      h('div.vscroll.results', { dataset: { sid: 'results', pad: '160' } },
        res ? [
          row('rm', 'Filme', res.m.map((e) => posterCard(e, () => openEntry(e), 'sm-' + e.id))),
          row('rs', 'Serien', res.s.map((e) => posterCard(e, () => openEntry(e), 'ss-' + e.id))),
          row('rl', 'Sender', channels.map((c) => channelCard(c, () => player.playLive(channels, c, 'Suche'), 'sl-' + c.id))),
          row('rp', `Im Programm (${shows.length}) · OK: ansehen oder erinnern`, shows.length ? [followCard(this.query.trim(), () => this.update())].concat(shows.map((x) => showCard(x, () => this.update()))) : []),
          !res.m.length && !res.s.length && !res.l.length && !shows.length ? h('p.muted.pad', null, 'Nichts gefunden.') : null,
        ] : h('p.muted.pad', null, 'OK drücken und mit der Bildschirmtastatur tippen.')));
  }

  update() {
    // keep typing undisturbed: only the results are redrawn
    const old = this.el.querySelector('.results');
    const input = this.el.querySelector('input');
    const keep = document.activeElement === input;
    const scratch = document.createElement('section');
    const saved = this.el;
    this.el = scratch;
    this.render();
    this.el = saved;
    const fresh = scratch.querySelector('.results');
    if (old && fresh) old.replaceWith(fresh);
    if (keep && input) input.focus();
  }
}
