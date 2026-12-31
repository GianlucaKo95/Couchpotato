// Film and series pages: big picture, facts, buttons; series with seasons and episodes.
import { h, clear, icon, clock } from '../dom.js';
import * as F from '../focus.js';
import { app } from '../app.js';
import { model, movieItem, isFinished } from '../../core/model.js';
import { episodeItem, seasonsOf } from '../../core/titles.js';
import { img, button, holdMenu, posterCard, row } from '../parts.js';
import { playMovie, playEpisode, openTrailer, openEntry } from './actions.js';
import * as tmdb from '../../core/tmdb.js';
import { similar } from '../../core/recommender.js';
import { kidBubble, speak, stopSpeaking, parentsOk } from '../kid.js';

function facts(e, extra, d) {
  const genre = d && d.genres && d.genres.length ? d.genres.slice(0, 2).join(', ') : e.genre;
  return [(d && d.year) || e.year, genre, extra].filter(Boolean).join('  ·  ');
}

const FSK_COLORS = { 0: ['#fff', '#000'], 6: ['#FFD500', '#000'], 12: ['#2BA84A', '#fff'], 16: ['#1E88E5', '#fff'], 18: ['#E53935', '#fff'] };

/** FSK badge in the official colours, ★ rating (votes), country – like FactsLine on the Fire TV. */
function factsLine(d, e) {
  const rating = d && d.rating > 0 ? d.rating : e.rating > 0 ? e.rating : 0;
  if (!(d && d.fsk) && !rating && !(d && d.country)) return null;
  const c = d && d.fsk ? FSK_COLORS[d.fsk] || ['#3a3f44', '#fff'] : null;
  return h('div.facts-line', null,
    c ? h('span.fsk', { style: { background: c[0], color: c[1] } }, 'FSK ' + d.fsk) : null,
    rating ? h('span.rating', null, '★ ' + rating.toFixed(1).replace('.', ',') + (d && d.votes > 0 ? '  (' + d.votes.toLocaleString('de-DE') + ')' : '')) : null,
    d && d.country ? h('span.muted', null, d.country) : null);
}

/** TMDB first (separate service, costs the provider nothing); "Auch bei" only for grown-ups. */
function loadTmdb(screen) {
  const e = screen.e;
  if (!tmdb.tmdbEnabled()) { screen.tmdbDone = true; return; }
  tmdb.details(e).then((d) => {
    screen.details = d;
    screen.tmdbDone = true;
    app.refresh();
    if (d && d.tmdbId && !model.profile.kid) {
      tmdb.providers(d.tv, d.tmdbId).then((list) => { screen.also = list; if (list.length) app.refresh(); }).catch(() => {});
    }
  }).catch(() => { screen.tmdbDone = true; screen.tmdbFailed = true; app.refresh(); });
}

/** Kids: play button, "Moment …" or the PIN button – and the bear says why. */
/**
 * The page rebuilds right after opening (details loaded, age check done): for a moment the focus
 * goes back to "Abspielen" after each rebuild, so it doesn't stay on "Meine Liste" or a season.
 */
function holdPlayFocus(screen) {
  if (!screen.openedAt) screen.openedAt = Date.now();
  if (Date.now() - screen.openedAt > 1500) return;
  setTimeout(() => {
    const p = screen.el && screen.el.isConnected && screen.el.querySelector('[data-fid="play"]');
    if (p && F.focused() !== p) F.focus(p);
  }, 0);
}

function gateButtons(screen, kind, playBtn) {
  const g = screen.gate();
  if (g === 'allowed') return playBtn;
  const kid = model.profile.kid;
  if (g === 'checking') return button(kid ? 'Moment …' : 'Prüfe Freigabe …', () => {}, { primary: true, fid: 'play' });
  return button(kid ? 'Eltern-PIN eingeben' : 'Gesperrt · ' + g, async () => {
    if (!(await parentsOk('Für dieses Profil freigeben?'))) return;
    model.unlockTitle(kind + ':' + screen.e.itemId);
    stopSpeaking();
    app.refresh();
  }, { primary: true, icon: 'lock', fid: 'play' });
}

function lockedBubble(screen, sound, text) {
  if (!model.profile.kid || screen.gate() === 'allowed' || screen.gate() === 'checking') return null;
  if (!screen.spoke) { screen.spoke = true; speak(sound); }
  return kidBubble(text);
}

const alsoLine = (list) => (list && list.length ? h('p.also', null, h('b', null, 'Auch bei  '), list.slice(0, 5).join(' · ')) : null);
const tmdbNote = (d) => (d ? h('p.tmdb-note', null, 'Beschreibung, Besetzung, FSK und Bewertung: TMDB (themoviedb.org)') : null);

function listButton(e) {
  const on = model.onList(e);
  return button(on ? 'In Meiner Liste' : 'Meine Liste', () => { model.toggleList(e); }, { icon: on ? 'check' : 'plus', fid: 'list' });
}

export class MovieScreen {
  constructor(e) {
    this.e = e;
    this.info = null;
    this.details = null;      // TMDB
    this.tmdbDone = false;
    this.also = [];
    this.defaultFid = 'play';
    this.similar = similar(model.catalog.entries, e, (x) => model.allowed(x));
    model.titles.cachedMovie(e.itemId).then((m) => { if (m) { this.info = m; app.refresh(); } });
    loadTmdb(this);
  }

  gate() {
    const d = this.details;
    return model.gate('m:' + this.e.itemId, d && d.fsk, this.tmdbDone);
  }

  destroy() { stopSpeaking(); }

  render() {
    holdPlayFocus(this);
    const e = this.e, info = this.info, d = this.details;
    const p = model.progress(movieItem(e).key);
    const resumable = p && p.position > 10 && !isFinished(p.position, p.duration);
    const allowed = this.gate() === 'allowed';
    const kid = model.profile.kid;
    const plot = (d && d.plot) || (info && info.plot);
    const cast = d && d.cast.length ? d.cast.slice(0, 5).join(', ') : info && info.cast;
    const director = (d && d.director) || (info && info.director);
    const trailer = (d && d.trailer) || (info && info.trailer);
    const runtime = d && d.runtimeMin ? d.runtimeMin + ' Min.' : info && info.duration;
    const el = clear(this.el);
    el.className = 'screen detail';
    el.append(
      img((d && d.backdrop) || (info && info.backdrop) || e.image, 'backdrop'),
      h('div.backdrop-shade'),
      h('div.vscroll.detail-scroll', { dataset: { sid: 'movie', pad: '200' } },
        h('div.detail-body', null,
          h('div.poster-big', null, img(e.image, 'poster-pic')),
          h('div.detail-text', null,
            h('h1', null, e.name),
            h('p.facts', null, facts(e, runtime, d)),
            factsLine(d, e),
            plot ? h('p.plot', null, plot) : null,
            lockedBubble(this, 'fsk_film', 'Ohoh, dieser Film ist noch nichts für dich. Frag Mama oder Papa!'),
            h('div.buttons', { dataset: { row: 'dbtn' } },
              gateButtons(this, 'm', button(resumable ? `${kid ? 'Weiterschauen' : 'Fortsetzen'} (${clock(p.position)})` : kid ? 'Los geht’s!' : 'Abspielen',
                () => playMovie(e, false), { primary: true, icon: 'play', fid: 'play' })),
              resumable && allowed ? button('Von vorne', () => playMovie(e, true), { icon: 'restart', fid: 'restart' }) : null,
              listButton(e),
              trailer && allowed ? button('Trailer', () => openTrailer(trailer, e.name), { icon: 'play', fid: 'trailer' }) : null,
              !info && !d && !kid && this.tmdbDone && model.client ? button('Details laden', () => this.loadInfo(), { fid: 'info' }) : null),
            director ? h('p.credits', null, h('b', null, 'Regie  '), director) : null,
            cast ? h('p.credits', null, h('b', null, 'Mit  '), cast) : null,
            alsoLine(this.also))),
        row('similar', 'Ähnliche Filme', this.similar.map((x) => posterCard(x, () => openEntry(x), 'sim-' + x.id))),
        tmdbNote(d)));
  }

  async loadInfo() {
    try {
      this.info = await model.titles.loadMovie(this.e.itemId, model.client);
      app.refresh();
    } catch (err) {
      app.toast(err.message);
    }
  }
}

export class SeriesScreen {
  constructor(e) {
    this.e = e;
    this.info = null;
    this.error = null;
    this.season = null;
    this.details = null;      // TMDB
    this.tmdbDone = false;
    this.also = [];
    this.defaultFid = 'play';
    this.similar = similar(model.catalog.entries, e, (x) => model.allowed(x));
    loadTmdb(this);
    model.titles.series(e, model.client).then((s) => {
      this.info = s;
      const cont = model.continueWatching.find((p) => p.item.seriesId === e.itemId);
      const ep = cont && s.episodes.find((x) => x.id === cont.item.streamId);
      this.season = ep ? ep.season : seasonsOf(s)[0];
      app.refresh();
    }).catch((err) => { this.error = err.message; app.refresh(); });
  }

  gate() {
    const d = this.details;
    return model.gate('s:' + this.e.itemId, d && d.fsk, this.tmdbDone);
  }

  destroy() { stopSpeaking(); }

  render() {
    holdPlayFocus(this);
    const e = this.e, s = this.info, d = this.details;
    const allowed = this.gate() === 'allowed';
    const kid = model.profile.kid;
    const plot = (d && d.plot) || (s && s.plot);
    const cast = d && d.cast.length ? d.cast.slice(0, 5).join(', ') : s && s.cast;
    const trailer = (d && d.trailer) || (s && s.trailer);
    const el = clear(this.el);
    el.className = 'screen detail series';
    const cont = model.continueWatching.find((p) => p.item.seriesId === e.itemId);
    const contEp = cont && s && s.episodes.find((x) => x.id === cont.item.streamId);
    const first = s && s.episodes[0];
    const watched = model.watchedEpisodes(e.itemId);
    const seasons = s ? seasonsOf(s) : [];
    const eps = s ? s.episodes.filter((x) => x.season === this.season) : [];
    el.append(
      img((d && d.backdrop) || (s && s.backdrop) || (s && s.cover) || e.image, 'backdrop'),
      h('div.backdrop-shade'),
      h('div.vscroll.detail-scroll', { dataset: { sid: 'series', pad: '200' } },
        h('div.detail-body', null,
          h('div.poster-big', null, img((s && s.cover) || e.image, 'poster-pic')),
          h('div.detail-text', null,
            h('h1', null, e.name),
            h('p.facts', null, facts(e, s ? `${seasons.length} ${seasons.length === 1 ? 'Staffel' : 'Staffeln'}` : null, d)),
            factsLine(d, e),
            plot ? h('p.plot', null, plot) : null,
            lockedBubble(this, 'fsk_serie', 'Ohoh, diese Serie ist noch nichts für dich. Frag Mama oder Papa!'),
            h('div.buttons', { dataset: { row: 'dbtn' } },
              gateButtons(this, 's', contEp ? button(cont.upNext ? `S${contEp.season} E${contEp.number} abspielen` : `${kid ? 'Weiterschauen' : 'Fortsetzen'}: S${contEp.season} E${contEp.number}`,
                () => playEpisode(s, contEp, false, cont.upNext ? 0 : cont.position), { primary: true, icon: 'play', fid: 'play' })
                : first ? button(kid ? 'Los geht’s!' : 'Folge 1 abspielen', () => playEpisode(s, first, true), { primary: true, icon: 'play', fid: 'play' }) : null),
              listButton(e),
              trailer && allowed ? button('Trailer', () => openTrailer(trailer, e.name), { icon: 'play', fid: 'trailer' }) : null),
            this.error ? h('p.error', null, this.error) : !s ? h('p.muted', null, 'Folgen werden geladen …') : null,
            d && d.director ? h('p.credits', null, h('b', null, 'Idee  '), d.director) : null,
            cast ? h('p.credits', null, h('b', null, 'Mit  '), cast) : null,
            alsoLine(this.also))),
        s && seasons.length > 1 ? h('div.hscroll.seasons', { dataset: { row: 'seasons', sid: 'seasons' } }, h('div.row-items', null,
          seasons.map((n) => h('button.chip.focusable', { class: n === this.season ? 'on' : '', dataset: { fid: 'season-' + n }, onclick: () => { this.season = n; app.refresh(); } }, 'Staffel ' + n)))) : null,
        allowed ? h('div.episodes', null, eps.map((ep) => this.episodeRow(s, ep, watched))) : null,
        row('similar', 'Ähnliche Serien', this.similar.map((x) => posterCard(x, () => openEntry(x), 'sim-' + x.id))),
        tmdbNote(d)));
  }

  episodeRow(s, ep, watched) {
    const p = model.progress(episodeItem(s, ep).key);
    const frac = p && p.duration > 0 && !p.upNext ? Math.min(p.position / p.duration, 1) : 0;
    const done = watched.has(String(ep.id));
    const seasonIds = s.episodes.filter((x) => x.season === ep.season).map((x) => x.id);
    const before = s.episodes.slice(0, s.episodes.findIndex((x) => x.id === ep.id) + 1).map((x) => x.id);
    const seasonSeen = seasonIds.every((id) => watched.has(String(id)));
    const mark = (ids, on) => () => { model.setWatched(s.id, ids, on); app.refresh(); };
    return holdMenu(h('button.episode.focusable', { dataset: { fid: 'ep-' + ep.id }, onclick: () => playEpisode(s, ep, false) },
      h('div.ep-pic', null, img(ep.image || s.cover, 'wide-pic'), frac > 0 ? h('div.progress', null, h('div.bar', { style: { width: (frac * 100).toFixed(1) + '%' } })) : null),
      h('div.ep-text', null,
        h('div.ep-title', null, `${ep.number}. ${ep.title}`, done ? icon('check', 'done') : null),
        h('div.ep-sub', null, [ep.duration ? Math.round(ep.duration / 60) + ' Min.' : null, p && !p.upNext && p.position > 10 ? 'bei ' + clock(p.position) : null].filter(Boolean).join(' · ')),
        ep.plot ? h('div.ep-plot', null, ep.plot) : null)),
    `${ep.number}. ${ep.title}`, () => [
      ['Abspielen', () => playEpisode(s, ep, false)],
      ['Von vorne abspielen', () => playEpisode(s, ep, true)],
      done ? ['Als ungesehen markieren', mark([ep.id], false)] : ['Als gesehen markieren', mark([ep.id], true)],
      ['Bis hier alles als gesehen markieren', mark(before, true)],
      seasonSeen ? [`Staffel ${ep.season} als ungesehen markieren`, mark(seasonIds, false)] : [`Staffel ${ep.season} als gesehen markieren`, mark(seasonIds, true)],
    ]);
  }
}
