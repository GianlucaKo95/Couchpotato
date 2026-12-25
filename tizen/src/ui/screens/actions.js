// What happens when a title is chosen – shared by all screens.
import { app } from '../app.js';
import { model, movieItem } from '../../core/model.js';
import { MOVIE, SERIES } from '../../core/catalog.js';
import { episodeItem } from '../../core/titles.js';
import { player } from '../player.js';
import { MovieScreen, SeriesScreen } from './detail.js';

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
export function openTrailer(id, title) {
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
    tizen.application.launchAppControl(ctl, YT, () => {}, justYouTube);
  } catch (e) {
    if (typeof tizen === 'undefined') { window.open('https://www.youtube.com/watch?v=' + id, '_blank'); return; }
    justYouTube();
  }
}
