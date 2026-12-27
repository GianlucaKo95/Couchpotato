// Shared building blocks: pictures (provider images go through the brake), poster and card rows.
import { h, icon } from './dom.js';
import { model } from '../core/model.js';
import { gate } from '../core/gate.js';
import { local } from '../core/storage.js';
import { app } from './app.js';
import { askText } from './widgets.js';
import { lists } from '../core/lists.js';

/** Long OK on [el] opens a menu (actions computed when it opens). */
export function holdMenu(el, title, actions) {
  el.dataset.hold = '';
  el.addEventListener('hold', () => app.menu(typeof title === 'function' ? title() : title, actions()));
  return el;
}

/** "Meine Liste" for films and series. */
export const listAction = (e) => (model.onList(e)
  ? ['Von „Meine Liste“ entfernen', () => { model.toggleList(e); app.toast('Von „Meine Liste“ entfernt'); }]
  : ['Zu „Meine Liste“ hinzufügen', () => { model.toggleList(e); app.toast('Zu „Meine Liste“ hinzugefügt'); }]);

/** Favourite channels. */
export const favAction = (c) => (model.isFavorite(c)
  ? ['Aus Favoriten entfernen', () => { model.toggleFavorite(c); app.toast('Aus Favoriten entfernt'); }]
  : ['Zu Favoriten hinzufügen', () => { model.toggleFavorite(c); app.toast('Zu Favoriten hinzugefügt'); }]);

/** AP-2.3 – put a channel into one of your own lists (or a new one). */
export const channelListAction = (c) => ['Zu einer Liste …', () => {
  const all = lists.all();
  app.menu(c.name, all.map((l) => [(l.channels.some((x) => x.id === c.id) ? '✓ ' : '') + l.name, () => {
    const on = lists.toggle(l.name, c);
    app.toast(on ? `In „${l.name}“` : `Aus „${l.name}“ entfernt`);
  }]).concat([['Neue Liste …', async () => {
    const name = await askText('Neue Senderliste', '', 'z. B. Sport, Nachrichten, Kinder');
    if (name && name.trim()) { lists.toggle(name.trim(), c); app.toast(`Liste „${name.trim()}“ angelegt`); }
  }]]));
}];

/** AP-1.8 – own name for a channel (empty = the provider's name again). */
export const renameAction = (c) => ['Umbenennen', async () => {
  const name = await askText('Sender umbenennen', c.name, 'Leer lassen für den Namen des Anbieters');
  if (name == null) return;
  model.renameChannel(c.id, name);
  app.toast(name.trim() ? 'Umbenannt' : 'Name des Anbieters wiederhergestellt');
}];

const allowedImages = new Set();

/** Picture that respects the provider's limits: images from the provider host count against 60/hour. */
export function img(url, cls = '', fallback = null) {
  const box = h('div.pic', { class: cls });
  if (fallback) box.appendChild(fallback);
  if (!url || !/^https?:/.test(url)) return box;
  let host = null;
  try { host = new URL(url).hostname.toLowerCase(); } catch (e) { return box; }
  if (host && host === model.providerHost && !allowedImages.has(url)) {
    if (!local.get('pref.providerImages', true) || !gate.takeImage()) return box;
    allowedImages.add(url);
  }
  const i = h('img', { alt: '' });
  i.onload = () => box.classList.add('loaded');
  i.onerror = () => i.remove();
  i.src = url;
  box.appendChild(i);
  return box;
}

const initials = (name) => h('div.initials', null, String(name || '').trim());

export function posterCard(e, onclick, fid) {
  const el = h('button.poster.focusable', { dataset: { fid: fid || 'p-' + e.id }, onclick },
    img(e.image, 'poster-pic', initials(e.name)),
    model.onList(e) ? h('div.badge', null, icon('check')) : null,
    h('div.caption', null, e.name));
  return holdMenu(el, e.name, () => [listAction(e), ['Details', onclick]]);
}

export function continueCard(p, onclick, fid, newEps) {
  const frac = p.duration > 0 ? Math.min(Math.max(p.position / p.duration, 0), 1) : 0;
  const remaining = p.duration > 0 ? Math.max(Math.round((p.duration - p.position) / 60), 1) : null;
  return holdMenu(h('button.wide.focusable', { dataset: { fid: fid || 'c-' + p.item.key }, onclick },
    img(p.item.image, 'wide-pic', h('div.wide-ph', null, icon('film'))),
    frac > 0 ? h('div.progress', null, h('div.bar', { style: { width: (frac * 100).toFixed(1) + '%' } })) : null,
    newEps ? h('div.new-badge', null, 'Neue Folgen') : null,
    h('div.caption', null, p.item.title),
    h('div.sub', null, p.upNext ? 'Nächste Folge' : p.item.subtitle || (remaining ? `noch ${remaining} Min.` : ''))),
  p.item.title, () => [['Aus „Weiterschauen“ entfernen', () => { model.hideContinue(p); app.toast('Aus „Weiterschauen“ entfernt'); }]]);
}

export function channelCard(c, onclick, fid, now) {
  return holdMenu(h('button.channel.focusable', { dataset: { fid: fid || 'ch-' + c.id }, onclick },
    h('div.logo-tile', null, img(c.logo, 'logo-pic', h('div.ch-name', null, c.name))),
    h('div.caption', null, c.name),
    now ? h('div.sub', null, now) : null), c.name, () => (model.profile.kid ? [favAction(c)] : [favAction(c), channelListAction(c), renameAction(c)]));
}

/** A titled horizontal row. */
export function row(id, title, cards) {
  if (!cards.length) return null;
  return h('section.row', null,
    h('h2.row-title', null, title),
    h('div.hscroll', { dataset: { row: id, sid: 'row-' + id } }, h('div.row-items', null, cards)));
}

export function button(label, onclick, opts = {}) {
  return h('button.btn.focusable', { class: opts.primary ? 'primary' : '', dataset: { fid: opts.fid, autofocus: opts.autofocus ? '' : null }, onclick },
    opts.icon ? icon(opts.icon) : null, label ? h('span', null, label) : null);
}

export function emptyState(title, text, action) {
  return h('div.empty', null, h('h2', null, title), text ? h('p.muted', null, text) : null, action || null);
}

/** A series you watched that got new episodes (not in "Weiterschauen" yet) – like the Fire TV. */
export function newEpisodesCard(e, onclick, onHide) {
  return holdMenu(h('button.wide.focusable', { dataset: { fid: 'new-' + e.id }, onclick },
    img(e.image, 'wide-pic', h('div.wide-ph', null, icon('film'))),
    h('div.new-badge', null, 'Neu'),
    h('div.caption', null, e.name),
    h('div.sub', null, 'Neue Folgen verfügbar')),
  e.name, () => [['Aus „Weiterschauen“ entfernen', onHide], ['Details', onclick]]);
}
