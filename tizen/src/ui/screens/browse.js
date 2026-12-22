// Films / Serien: categories on the left, posters on the right (loaded in pages as you scroll).
import { h, clear } from '../dom.js';
import { app } from '../app.js';
import * as F from '../focus.js';
import { model } from '../../core/model.js';
import { MOVIE } from '../../core/catalog.js';
import { posterCard, emptyState, holdMenu } from '../parts.js';
import { openEntry } from './actions.js';
import { K } from '../keys.js';

const PAGE = 60;

export class BrowseScreen {
  constructor(kind) {
    this.kind = kind;
    this.cat = null; // null = Neu
    this.shown = PAGE;
    this.defaultFid = 'cat-new';
    this.editing = false;   // categories on/off right here, like on the Fire TV
  }

  get list() {
    if (this.cat === 'mylist') return model.myList.filter((e) => e.kind === this.kind);
    if (!this.cat) return model.newest(this.kind, 300);
    const c = model.categories(this.kind).find((x) => x.id === this.cat);
    return c ? model.titlesIn(this.kind, c) : [];
  }

  render() {
    const el = clear(this.el);
    el.className = 'screen browse' + (this.editing ? ' editing' : '');
    const kid = model.profile.kid;
    const catBtn = (id, name, fid) => h('button.cat.focusable', {
      class: this.cat === id && !this.editing ? 'on' : '', dataset: { fid },
      onclick: () => this.select(id),
    }, name);
    const head = h('div.cats-head', { dataset: { row: 'cats-head' } },
      h('span', null, 'Kategorien'),
      kid ? null : h('button.pill.focusable', {
        class: this.editing ? 'on' : '', dataset: { fid: 'cats-edit' },
        onclick: () => this.toggleEdit(),
      }, this.editing ? 'Fertig' : 'Bearbeiten'));
    let side;
    if (this.editing) {
      const all = model.allCategories(this.kind);
      const shown = all.filter((c) => !model.isHidden(this.kind, c)).length;
      side = [
        head,
        h('div.buttons.cats-bulk', { dataset: { row: 'cats-bulk' } },
          h('button.pill.focusable', { dataset: { fid: 'cats-off' }, onclick: () => model.setHidden(this.kind, all, true) }, 'Alle aus'),
          h('button.pill.focusable', { dataset: { fid: 'cats-on' }, onclick: () => model.setHidden(this.kind, all, false) }, 'Alle an')),
        h('p.cats-hint', null, `OK schaltet eine Kategorie an oder aus · ${shown} von ${all.length} sichtbar`),
        all.map((c) => {
          const hidden = model.isHidden(this.kind, c);
          return h('button.cat.focusable.edit', {
            class: hidden ? 'off' : '', dataset: { fid: 'cat-' + c.id },
            onclick: () => model.setHidden(this.kind, [c], !hidden),
          }, h('span.cat-name', null, c.name), h('span.cat-state', null, hidden ? 'aus' : 'an'));
        }),
      ];
    } else {
      side = [
        head,
        catBtn(null, 'Neu', 'cat-new'),
        catBtn('mylist', 'Meine Liste', 'cat-mylist'),
        model.categories(this.kind).map((c) => (kid ? catBtn(c.id, c.name, 'cat-' + c.id) : holdMenu(catBtn(c.id, c.name, 'cat-' + c.id), c.name, () => [
          ['Kategorie ausblenden', () => { model.setHidden(this.kind, [c], true); app.toast(`„${c.name}“ ausgeblendet – zurück über Bearbeiten`); }],
          ['Kategorien bearbeiten', () => this.toggleEdit()],
        ]))),
      ];
    }
    const list = this.list;
    const items = list.slice(0, this.shown);
    const grid = h('div.vscroll.grid-scroll', { dataset: { sid: 'grid-' + this.kind, pad: '140' } },
      h('h1.grid-title', null, this.title()),
      items.length ? h('div.grid', null, items.map((e, i) => {
        const card = posterCard(e, () => openEntry(e), 'g-' + e.id);
        if (i >= items.length - 8 && items.length < list.length) card.addEventListener('focused', () => this.more());
        return card;
      })) : emptyState(model.catalog.entries.length ? 'Hier ist nichts' : 'Noch kein Katalog', model.status || null));
    this.side = h('aside.vscroll.cats', { dataset: { sid: 'cats-' + this.kind + (this.editing ? '-e' : ''), pad: '200' } }, side);
    el.append(this.side, grid);
  }

  toggleEdit() {
    this.editing = !this.editing;
    app.refresh();
    F.restore('cats-edit', this.side);
  }

  /** While editing the focus stays in the category list – no way into the top bar or the posters. */
  onKey(code) {
    if (!this.editing) return false;
    if (code === K.BACK) { this.toggleEdit(); return true; }
    const dir = { [K.UP]: 'up', [K.DOWN]: 'down', [K.LEFT]: 'left', [K.RIGHT]: 'right' }[code];
    if (!dir) return false;
    const before = F.getLayer();
    F.setLayer(this.side);
    try { F.move(dir); } finally { F.setLayer(before); }
    return true;
  }

  title() {
    if (this.cat === 'mylist') return 'Meine Liste';
    if (!this.cat) return this.kind === MOVIE ? 'Neue Filme' : 'Neue Serien';
    const c = model.categories(this.kind).find((x) => x.id === this.cat);
    return c ? c.name : '';
  }

  select(id) {
    this.cat = id;
    this.shown = PAGE;
    app.refresh();
    const grid = this.el.querySelector('.grid-scroll');
    if (grid) grid.scrollTop = 0;
    const first = this.el.querySelector('.grid .focusable');
    if (first) F.focus(first);
  }

  more() {
    if (this.shown >= this.list.length) return;
    this.shown += PAGE;
    app.refresh();
  }
}
