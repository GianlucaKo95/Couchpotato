// What happens when a title is chosen – shared by all screens.
import { app } from '../app.js';
import { model, movieItem } from '../../core/model.js';
import { MOVIE, SERIES } from '../../core/catalog.js';
import { episodeItem } from '../../core/titles.js';
import { player } from '../player.js';
import { MovieScreen, SeriesScreen } from './detail.js';
import { h } from '../dom.js';
import { K } from '../keys.js';
import TRAILER_HTML from '../../../../docs/player/trailer.html';

export function openEntry(e) {
  if (e.kind === MOVIE) app.push(new MovieScreen(e));
  else if (e.kind === SERIES) app.push(new SeriesScreen(e));
  else player.playLive(model.allChannels, { id: e.itemId, name: e.name, logo: e.image, cat: e.cat }, 'Live TV');
}

export function playMovie(e, fromStart) {
  const item = movieItem(e);
  player.playVod(item, fromStart ? 0 : model.startPosition(item.key));
}

export function playEpisode(series, ep, fromStart, start) {
  const item = episodeItem(series, ep);
  const rest = series.episodes.slice(series.episodes.findIndex((x) => x.id === ep.id) + 1, series.episodes.findIndex((x) => x.id === ep.id) + 41).map((x) => episodeItem(series, x));
  player.playVod(item, start != null ? start : fromStart ? 0 : model.startPosition(item.key), rest);
}

/** "Weiterschauen": episodes with the rest of the series queued. */
export async function resume(p) {
  const start = p.upNext ? 0 : p.position;
  if (p.item.kind === 'episode' && p.item.seriesId != null) {
    const s = model.entry(SERIES, p.item.seriesId);
    if (s) {
      try {
        const info = await model.titles.series(s, model.client);
        const ep = info.episodes.find((x) => x.id === p.item.streamId);
        if (ep) { playEpisode(info, ep, false, start); return; }
      } catch (e) { /* play the single episode */ }
    }
  }
  player.playVod(p.item, start);
}

/**
 * Trailer in the TV's YouTube app. Samsung documents no way to open one video directly, so it is
 * tried in steps: the video in YouTube, otherwise YouTube itself (then search the title there).
 */
const TRAILER_PAGE = 'https://gianlucako95.github.io/Couchpotato/player/trailer.html';

/**
 * Plays a trailer inside Couchpotato with the shared YouTube player page (docs/player/trailer.html)
 * in a full-screen iframe. YouTube wants a referrer, so the page comes from GitHub Pages first; if
 * that isn't reachable, the copy inside app.js (srcdoc) is tried. No new privilege needed, so the
 * self-update brings it. Not embeddable or nothing playing → a note, nothing else opens.
 * The page reports ready/playing/error by postMessage and takes toggle/seek.
 */
export function openTrailer(id, title) {
  const query = '?v=' + encodeURIComponent(id) + '&t=' + encodeURIComponent(title || '') + '&c=0';
  const start = 'window.CP_START=' + JSON.stringify({ id, title: title || '', controls: 0 }).replace(/</g, '\\u003c') + ';';
  const sources = [
    (f) => { f.src = TRAILER_PAGE + query; },
    (f) => { f.removeAttribute('src'); f.srcdoc = TRAILER_HTML.replace('/*CP_INIT*/', start); },
  ];
  let frame = null, started = false, finished = false, step = -1, timer = null;
  const send = (cmd, arg) => { try { frame.contentWindow.postMessage(JSON.stringify({ cmd, arg }), '*'); } catch (e) { /* gone */ } };
  const box = h('div.trailer-host');
  const next = () => {
    clearTimeout(timer);
    step++;
    if (step >= sources.length || !('srcdoc' in document.createElement('iframe')) && step === 1) { fail(); return; }
    if (frame) frame.remove();
    frame = h('iframe.trailer-frame');
    frame.setAttribute('allow', 'autoplay; encrypted-media');
    frame.setAttribute('tabindex', '-1');
    box.appendChild(frame);
    sources[step](frame);
    timer = setTimeout(() => { if (!started) next(); }, 12000);
  };
  const onMessage = (ev) => {
    if (!frame || ev.source !== frame.contentWindow) return;
    let m = null;
    try { m = typeof ev.data === 'string' ? JSON.parse(ev.data) : ev.data; } catch (e) { return; }
    if (!m || !m.ev) return;
    if (m.ev === 'playing') { started = true; clearTimeout(timer); }
    else if (m.ev === 'ended') close();
    else if (m.ev === 'error') {
      if (started) close();
      else if (m.code === 101 || m.code === 150) fail('Dieser Trailer darf nur auf YouTube laufen');
      else next();   // page/player unreachable or refused (153): try the next way
    }
  };
  const close = () => {
    if (finished) return;
    finished = true;
    clearTimeout(timer);
    window.removeEventListener('message', onMessage);
    send('close');
    if (frame) frame.src = 'about:blank';
    d.close();
  };
  const fail = (text) => {
    close();
    app.toast(text || 'Der Trailer lässt sich auf diesem Fernseher nicht abspielen', 5000);
  };
  window.addEventListener('message', onMessage);
  const d = app.dialog([box], { cls: 'trailer-dialog', onBack: close });
  d.box.classList.add('trailer-backdrop');
  d.onKey = (code) => {
    switch (code) {
      case K.ENTER: case K.PLAYPAUSE: send('toggle'); return true;
      case K.PLAY: send('play'); return true;
      case K.PAUSE: send('pause'); return true;
      case K.LEFT: case K.RW: send('seek', -10); return true;
      case K.RIGHT: case K.FF: send('seek', 10); return true;
      case K.STOP: close(); return true;
      default: return true;   // nothing behind the trailer reacts while it plays
    }
  };
  next();
}
