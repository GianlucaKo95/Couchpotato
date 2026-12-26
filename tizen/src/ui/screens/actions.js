// What happens when a title is chosen – shared by all screens.
import { app } from '../app.js';
import { model, movieItem } from '../../core/model.js';
import { MOVIE, SERIES } from '../../core/catalog.js';
import { episodeItem } from '../../core/titles.js';
import { player } from '../player.js';
import { MovieScreen, SeriesScreen } from './detail.js';
import { h } from '../dom.js';
import { K } from '../keys.js';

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
 * Plays a trailer inside Couchpotato: the shared YouTube player page (docs/player/trailer.html) from
 * GitHub Pages in a full-screen iframe – from there YouTube gets a referrer, which it needs. The page
 * reports ready/playing/error by postMessage and takes toggle/seek. Not embeddable, page unreachable
 * or nothing playing after 20 s (old TVs) → the YouTube app.
 */
export function openTrailer(id, title) {
  const frame = h('iframe.trailer-frame', {
    src: TRAILER_PAGE + '?v=' + encodeURIComponent(id) + '&t=' + encodeURIComponent(title || '') + '&c=0',
    allow: 'autoplay; encrypted-media', tabIndex: -1,
  });
  frame.setAttribute('allow', 'autoplay; encrypted-media');
  frame.setAttribute('tabindex', '-1');
  let started = false, finished = false;
  const send = (cmd, arg) => { try { frame.contentWindow.postMessage(JSON.stringify({ cmd, arg }), '*'); } catch (e) { /* gone */ } };
  const onMessage = (ev) => {
    if (ev.source !== frame.contentWindow) return;
    let m = null;
    try { m = typeof ev.data === 'string' ? JSON.parse(ev.data) : ev.data; } catch (e) { return; }
    if (!m || !m.ev) return;
    if (m.ev === 'playing') started = true;
    else if (m.ev === 'ended') close();
    else if (m.ev === 'error') { if (started) close(); else fallback(); }
  };
  const timer = setTimeout(() => { if (!started) fallback(); }, 20000);
  const close = () => {
    if (finished) return;
    finished = true;
    clearTimeout(timer);
    window.removeEventListener('message', onMessage);
    send('close');
    frame.src = 'about:blank';
    d.close();
  };
  const fallback = () => {
    if (finished) return;
    close();
    openTrailerInYouTube(id, title, true);
  };
  window.addEventListener('message', onMessage);
  const d = app.dialog([frame], { cls: 'trailer-dialog', onBack: close });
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
}

/** The YouTube app; Samsung documents no way to open one video directly, so it may only open YouTube. */
export function openTrailerInYouTube(id, title, embedFailed) {
  const YT = '111299001912';   // YouTube on Samsung TVs
  const fail = () => app.toast('YouTube lässt sich auf diesem Fernseher nicht öffnen', 5000);
  const justYouTube = () => {
    try {
      tizen.application.launch(YT, () => app.toast(`YouTube ist offen – nach „${title}“ suchen`, 6000), fail);
    } catch (e) { fail(); }
  };
  try {
    const data = [new tizen.ApplicationControlData('PAYLOAD', ['#play=' + id])];
    const ctl = new tizen.ApplicationControl('http://tizen.org/appcontrol/operation/view', 'https://www.youtube.com/watch?v=' + id, null, null, data);
    tizen.application.launchAppControl(ctl, YT, () => { if (embedFailed) app.toast('Dieser Trailer läuft nur in YouTube', 4000); }, justYouTube);
  } catch (e) {
    if (typeof tizen === 'undefined') { window.open('https://www.youtube.com/watch?v=' + id, '_blank'); return; }
    justYouTube();
  }
}
