// Spatial navigation for the remote: arrows move to the nearest focusable element in that direction.
// Rows (data-row) remember their last item, so going up and down between rows feels like on the TVs.
//
// Focus zones (data-zone="bar" | "side" | "content" …) are the fixed areas of a screen – the same
// rules as on Fire TV (FocusZones.kt):
//  - entering a zone from another one goes back to the element that was focused there last;
//  - a zone marked data-lock keeps the focus inside (categories while editing them).
const remembered = new Map();
const zoneMemory = new Map();
let current = null;
let layer = null; // the element that currently owns the focus (a screen or a dialog)

export function setLayer(el) { layer = el; }
export function getLayer() { return layer; }
export const focused = () => (current && current.isConnected ? current : null);

function visible(el) {
  if (!el.isConnected || el.offsetParent === null) return false;
  const r = el.getBoundingClientRect();
  return r.width > 0 && r.height > 0;
}

export function candidates(root = layer) {
  if (!root) return [];
  return Array.from(root.querySelectorAll('.focusable')).filter((el) => !el.classList.contains('disabled') && visible(el));
}

export function focus(el, opts = {}) {
  if (!el) return;
  if (current && current !== el) { current.classList.remove('focused'); current.dispatchEvent(new CustomEvent('blurred')); }
  current = el;
  el.classList.add('focused');
  const row = el.closest('[data-row]');
  if (row) remembered.set(row.dataset.row, el.dataset.fid || null);
  const zone = el.closest('[data-zone]');
  if (zone && el.dataset.fid) zoneMemory.set(zone.dataset.zone, el.dataset.fid);
  if (!opts.noScroll) reveal(el);
  el.dispatchEvent(new CustomEvent('focused'));
}

/** Focuses the element last focused in a zone (data-zone=name) of the layer, or its first one. */
export function focusZoneOf(name, root = layer) {
  const zone = root && root.querySelector('[data-zone^="' + name + '"]');   // "side" also finds "side-m"
  if (!zone) return null;
  const list = candidates(zone);
  const fid = zoneMemory.get(zone.dataset.zone);
  const el = (fid && list.find((x) => x.dataset.fid === fid)) || zone.querySelector('.focusable.selected') || list[0];
  if (el) focus(el);
  return el || null;
}

/** Focuses the element with this data-fid, or the first focusable. */
export function restore(fid, root = layer) {
  const list = candidates(root);
  const el = (fid && list.find((x) => x.dataset.fid === fid)) || list.find((x) => x.dataset.autofocus != null) || list[0];
  if (el) focus(el);
  return el;
}

export function move(dir) {
  const from = focused();
  const lock = from && from.closest('[data-zone][data-lock]');
  const list = lock ? candidates().filter((x) => lock.contains(x)) : candidates();
  if (!from || !list.includes(from)) { if (list[0]) focus(list[0]); return !!list[0]; }
  // the focused element without its focus zoom (layout size around the same centre) – a grown
  // poster would otherwise overlap the rows above and below, and ▲/▼ would skip them
  const z = from.getBoundingClientRect();
  const cx = (z.left + z.right) / 2, cy = (z.top + z.bottom) / 2, hw = from.offsetWidth / 2, hh = from.offsetHeight / 2;
  const a = { left: cx - hw, right: cx + hw, top: cy - hh, bottom: cy + hh, width: hw * 2, height: hh * 2 };
  const ax = a.left + a.width / 2, ay = a.top + a.height / 2;
  let best = null, bestScore = Infinity;
  for (const el of list) {
    if (el === from) continue;
    const b = el.getBoundingClientRect();
    const bx = b.left + b.width / 2, by = b.top + b.height / 2;
    let main, gap, off;
    switch (dir) {
      case 'left': if (b.right > a.left + 1) continue; main = a.left - b.right; gap = Math.max(0, b.top - a.bottom, a.top - b.bottom); off = Math.abs(by - ay); break;
      case 'right': if (b.left < a.right - 1) continue; main = b.left - a.right; gap = Math.max(0, b.top - a.bottom, a.top - b.bottom); off = Math.abs(by - ay); break;
      case 'up': if (b.bottom > a.top + 1) continue; main = a.top - b.bottom; gap = Math.max(0, b.left - a.right, a.left - b.right); off = Math.abs(bx - ax); break;
      default: if (b.top < a.bottom - 1) continue; main = b.top - a.bottom; gap = Math.max(0, b.left - a.right, a.left - b.right); off = Math.abs(bx - ax); break;
    }
    // elements that overlap sideways are "in line"; among those the nearest wins
    const score = Math.max(main, 0) + gap * 4 + off * 0.15;
    if (score < bestScore) { bestScore = score; best = el; }
  }
  // end of a row in a grid (data-wrap): ▶ goes on to the first title of the next row
  if (!best && dir === 'right' && from.parentElement && from.parentElement.dataset.wrap != null) {
    let next = from.nextElementSibling;
    while (next && list.indexOf(next) < 0) next = next.nextElementSibling;
    if (next) best = next;
  }
  if (!best) return false;
  // entering another zone: back to where the focus was there last
  const toZone = best.closest('[data-zone]');
  const fromZone = from.closest('[data-zone]');
  // from a side menu (categories, settings menu) to the right: always the first entry, list from the top
  if (toZone && toZone !== fromZone && dir === 'right' && fromZone && /^(side|settings-menu)/.test(fromZone.dataset.zone || '')) {
    const first = list.find((x) => toZone.contains(x));
    if (first) {
      if (toZone.classList.contains('vscroll')) toZone.scrollTop = 0;
      focus(first);
      return true;
    }
  }
  if (toZone && toZone !== fromZone) {
    const fid = zoneMemory.get(toZone.dataset.zone);
    const again = fid && list.find((x) => x.dataset.fid === fid && toZone.contains(x));
    if (again) { focus(again); return true; }
  }
  // entering another row: back to the item that was focused there last
  if (dir === 'up' || dir === 'down') {
    const row = best.closest('[data-row]');
    const fromRow = from.closest('[data-row]');
    if (row && row !== fromRow) {
      const fid = remembered.get(row.dataset.row);
      const again = fid && list.find((x) => x.dataset.fid === fid && row.contains(x));
      // a row visited before: back to its last item; a new one: its first item
      if (again) best = again;
      else { const first = list.find((x) => row.contains(x)); if (first) best = first; }
    }
  }
  focus(best);
  return true;
}

/** Keeps the focused element in view: horizontal rows scroll sideways, pages scroll up and down. */
export function reveal(el) {
  const hs = el.closest('.hscroll');
  if (hs) {
    const pad = 80;
    const left = el.offsetLeft - hs.scrollLeft;
    if (left < pad) hs.scrollLeft = Math.max(el.offsetLeft - pad, 0);
    else if (left + el.offsetWidth > hs.clientWidth - pad) hs.scrollLeft = el.offsetLeft + el.offsetWidth - hs.clientWidth + pad;
  }
  const vs = el.closest('.vscroll');
  if (vs) {
    const top = offsetIn(el, vs);
    const pad = vs.dataset.pad ? Number(vs.dataset.pad) : 120;
    if (top - vs.scrollTop < pad) vs.scrollTop = Math.max(top - pad, 0);
    else if (top + el.offsetHeight - vs.scrollTop > vs.clientHeight - pad) vs.scrollTop = top + el.offsetHeight - vs.clientHeight + pad;
  }
}

function offsetIn(el, ancestor) {
  let y = 0, n = el;
  while (n && n !== ancestor) { y += n.offsetTop; n = n.offsetParent; if (n && !ancestor.contains(n) && n !== ancestor) break; }
  return y;
}

/**
 * P+ / P− on the remote: a page up or down in the list or grid you are in (same zone), like the
 * TV's own menus.
 */
export function page(dir) {
  const start = focused();
  if (!start) return false;
  const box = start.closest('.vscroll');                 // the list or grid that scrolls
  const height = box ? box.clientHeight : 900;
  const pos = (el) => el.getBoundingClientRect().top + (box ? box.scrollTop : 0);
  const y0 = pos(start);
  let moved = false;
  for (let i = 0; i < 80; i++) {
    const before = focused();
    if (!move(dir)) break;
    const now = focused();
    if (now === before) break;
    if (box && !box.contains(now)) { focus(before); break; }   // never out of the list
    moved = true;
    if (Math.abs(pos(now) - y0) >= height * 0.8) break;
  }
  return moved;
}
