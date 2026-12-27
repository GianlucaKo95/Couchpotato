// Full-screen player for films, episodes and live TV – remote first: OK shows the controls,
// left/right seek (10 s, faster when held), up/down and P+/P- zap on live TV.
import { h, clear, icon, clock } from './dom.js';
import { learnedIntro, observeIntro, FIXED_JUMP_MS } from '../core/intro.js';
import { fetchSubtitles, cueAt } from '../core/subtitles.js';
import { K } from './keys.js';
import * as F from './focus.js';
import { app } from './app.js';
import { engine } from './engine.js';
import { model, isFinished, liveItem } from '../core/model.js';
import { hhmm, isNow, progressOf } from '../core/epg.js';
import { local } from '../core/storage.js';
import { img } from './parts.js';
import { checkLock } from './kid.js';

class Player {
  constructor() {
    this.active = false;
    this.el = null;
  }

  // MARK: start / stop
  playVod(item, start = 0, queue = []) {
    const reason = model.lockReason();
    if (reason) { checkLock(); return; }
    const url = model.streamURL(item);
    if (!url) { app.toast('Zum Abspielen braucht es den IPTV-Zugang (Einstellungen).'); return; }
    this.begin('vod');
    this.item = item; this.extCues = null;
    this.queue = queue.slice();
    this.lastSave = 0;
    this.time = start;
    this.renderVod();
    this.load(url, start);
  }

  playLive(list, channel, category, { reuseCurrent = false } = {}) {
    const reason = model.lockReason();
    if (reason) { checkLock(); return; }
    if (!model.streamURL(liveItem(channel))) { app.toast('Zum Abspielen braucht es den IPTV-Zugang (Einstellungen).'); return; }
    this.begin('live');
    this.list = list.length ? list : [channel];
    this.category = category || 'Live TV';
    if (reuseCurrent) {
      // The preview already owns the AVPlay instance; promote it instead of closing and reopening it.
      this.channel = channel;
      // the preview may already have switched to MPEG-TS: then there is nothing left to try
      this.retried = !!(model.client && engine.url === model.client.liveTSURL(channel.id));
      model.rememberWatched(channel);
      this.renderLive();
      engine.setRect(null);
      this.loadEpg();
      return;
    }
    this.tune(channel);
  }

  begin(mode) {
    if (this.active) this.stop(true);
    this.mode = mode;
    this.active = true;
    this.retried = false;
    this.warned5 = false;
    document.body.classList.add('playing');
    this.el = h('div.player-ui');
    document.body.appendChild(this.el);
    F.setLayer(this.el);
    engine.on('time', (t) => {
      this.time = t; if (t > 0) this.reconnects = 0;
      if (this.extCues && this.subs) { const c = cueAt(this.extCues, t); if (this.subs.textContent !== c) this.subs.textContent = c; }
      this.tick();
    });
    engine.on('buffering', (b) => this.el && this.el.classList.toggle('buffering', b));
    engine.on('ended', () => this.ended());
    engine.on('error', (e) => this.failed(e));
    engine.on('subtitle', (text) => { if (!this.extCues) this.showSubtitle(text); });
    engine.setFit(local.get('pref.fit', 'fit'));
    clearInterval(this.watchTimer);
    this.watchTimer = setInterval(() => this.countWatchTime(), 30000);
  }

  async load(url, start) {
    this.el.classList.add('buffering');
    try {
      await engine.open(url, { start });
      this.applyTrackPrefs();
    } catch (e) {
      /* reported through the error listener */
    }
  }

  /** AP-1.3 – the language picked last time (per profile) is taken again when the stream has it. */
  applyTrackPrefs() {
    const pid = model.profile.id;
    const audio = local.get('pref.audioLang.' + pid, null), text = local.get('pref.textLang.' + pid, null);
    if (!audio && !text) return;
    const tracks = engine.tracks();
    const a = audio && tracks.find((t) => t.kind === 'AUDIO' && t.lang === audio);
    if (a && engine.currentTrack('AUDIO') !== a.index) engine.selectTrack('AUDIO', a.index);
    const t = text && text !== 'off' && tracks.find((x) => x.kind === 'TEXT' && x.lang === text);
    if (t && !local.get('pref.subsOff', true)) engine.selectTrack('TEXT', t.index);
  }

  /** Leaves the player; saves the position and hands it over to the iPhone. */
  stop(silent) {
    if (!this.active) return;
    if (this.mode === 'vod') this.save(true);
    const item = this.mode === 'vod' ? this.item : this.channel && liveItem(this.channel);
    const pos = engine.time || this.time || 0, dur = engine.duration;
    engine.close();
    clearInterval(this.watchTimer);
    clearTimeout(this.hideTimer);
    clearTimeout(this.seekTimer);
    clearTimeout(this.reconnectTimer);
    clearTimeout(this.digitTimer);
    clearInterval(this.diagTimer);
    this.diag = null;
    this.active = false;
    document.body.classList.remove('playing');
    if (this.el) this.el.remove();
    this.el = null;
    if (item) model.handOver(item, pos, dur);
    if (!silent) {
      F.setLayer(app.root);
      app.refresh();
    }
  }

  /** The TV is switched off or another app comes to the front. */
  suspend() {
    if (!this.active) return;
    if (this.mode === 'vod') this.save(true);
    const item = this.mode === 'vod' ? this.item : this.channel && liveItem(this.channel);
    if (item) model.handOver(item, engine.time || this.time, engine.duration);
    engine.pause();
  }

  countWatchTime() {
    if (!this.active || engine.paused) return;
    model.addWatchTime(30);
    const reason = model.lockReason();
    if (reason) { this.stop(); checkLock(); return; }
    const left = model.minutesLeft();
    if (left != null && left <= 5 && !this.warned5) { this.warned5 = true; app.toast('Noch 5 Minuten Bildschirmzeit', 6000); }
  }

  failed(e) {
    if (!this.active) return;
    if (this.mode === 'live' && !this.retried && this.channel) {
      // some providers only offer MPEG-TS
      this.retried = true;
      const c = model.client, ts = c && c.liveTSURL(this.channel.id);
      if (ts && engine.url !== ts) {
        local.set('pref.liveTs', true); // this provider wants MPEG-TS: start with it next time (no double start when zapping)
        this.load(ts, 0);
        return;
      }
    }
    // AP-1.6 – live: the same channel again after 3, 8, 20 s (zapping away stays possible)
    if (this.mode === 'live' && this.channel && (this.reconnects || 0) < 3) {
      const wait = [3, 8, 20][this.reconnects || 0];
      this.reconnects = (this.reconnects || 0) + 1;
      app.toast(`Verbindung weg – neuer Versuch in ${wait} s`, 3000);
      const ch = this.channel;
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = setTimeout(() => {
        if (this.active && this.channel === ch) this.load(model.streamURL(liveItem(ch)), 0);
      }, wait * 1000);
      return;
    }
    app.toast('Wiedergabe nicht möglich' + (e ? ` (${String(e).slice(0, 60)})` : ''), 6000);
    this.stop();
  }

  ended() {
    if (this.mode !== 'vod') return;
    const dur = engine.duration || this.time;
    const next = this.queue[0];
    model.saveProgress(this.item, dur, dur, next);
    if (next && !this.upNextStill) this.playNext();
    else this.stop();
  }

  playNext() {
    const next = this.queue.shift();
    if (!next) return;
    this.hideUpNext();
    this.save(true);
    const url = model.streamURL(next);
    this.item = next; this.extCues = null;
    this.time = 0;
    this.lastSave = 0;
    this.renderVod();
    this.load(url, model.startPosition(next.key));
  }

  save(force) {
    if (this.mode !== 'vod' || !this.item) return;
    const now = Date.now();
    if (!force && now - this.lastSave < 10000) return;
    const pos = engine.time || this.time, dur = engine.duration;
    if (!(pos > 0)) return;
    this.lastSave = now;
    model.saveProgress(this.item, pos, dur, isFinished(pos, dur) ? this.queue[0] : null);
  }

  // MARK: VOD controls
  renderVod() {
    clear(this.el);
    this.el.className = 'player-ui vod';
    this.subs = h('div.subs');
    this.timeEl = h('span.t-now', null, '0:00');
    this.durEl = h('span.t-dur', null, '');
    this.fill = h('div.fill');
    this.knob = h('div.knob');
    this.scrub = h('div.scrub.focusable', { dataset: { fid: 'scrub' } }, h('div.track', null, this.fill, this.knob));
    this.nextBtn = this.queue.length ? h('button.btn.focusable.next-btn', { dataset: { fid: 'next' }, onclick: () => this.playNext() }, icon('next'), h('span', null, 'Nächste Folge')) : null;
    this.playBtn = h('button.round.focusable', { dataset: { fid: 'play' }, onclick: () => { engine.toggle(); this.update(); } }, icon('pause'));
    this.controls = h('div.controls', null,
      h('div.top-info', null, h('h1', null, this.item.title), this.item.subtitle ? h('p', null, this.item.subtitle) : null),
      h('div.bottom', null,
        h('div.timeline', { dataset: { row: 'timeline' } }, this.timeEl, this.scrub, this.durEl),
        h('div.buttons', { dataset: { row: 'pbuttons' } },
          h('button.round.focusable', { dataset: { fid: 'rw' }, onclick: () => this.jump(-10) }, h('span.jump', null, '−10')),
          this.playBtn,
          h('button.round.focusable', { dataset: { fid: 'ff' }, onclick: () => this.jump(30) }, h('span.jump', null, '+30')),
          h('div.spacer'),
          h('button.btn.focusable', { dataset: { fid: 'tracks' }, onclick: () => this.tracksPanel() }, icon('sub'), h('span', null, 'Ton & Untertitel')),
          h('button.btn.focusable', { dataset: { fid: 'fit' }, onclick: () => this.fitPanel() }, h('span', null, 'Bildformat')),
          this.nextBtn)));
    this.spinner = h('div.spinner');
    this.el.append(this.subs, this.spinner, this.controls);
    this.showControls('scrub');
  }

  showControls(fid) {
    if (!this.el) return;
    this.el.classList.add('show');
    F.setLayer(this.el);
    if (fid || !F.focused() || !this.el.contains(F.focused())) F.restore(fid || 'scrub', this.el);
    this.update();
    this.armHide();
  }

  armHide() {
    clearTimeout(this.hideTimer);
    this.hideTimer = setTimeout(() => { if (!engine.paused && this.pendingSeek == null) this.hideControls(); }, 5000);
  }

  hideControls() { if (this.el) this.el.classList.remove('show'); }
  get controlsShown() { return this.el && this.el.classList.contains('show'); }
  refocus() { this.showControls(); }

  tick() {
    if (this.mode === 'vod') {
      this.save(false);
      if (this.controlsShown) this.update();
      this.upNextTick();
      this.introTick();
    }
  }

  /** AP-4.2 – "Intro überspringen" bottom right: during a learned intro, otherwise 10 s near the start (+85 s). */
  introTick() {
    const it = this.item;
    if (!it || it.kind !== 'episode' || it.seriesId == null || this.upNext || this.controlsShown || !(engine.duration > 60)) { this.hideIntro(); return; }
    const pos = (engine.time || this.time) * 1000, mark = learnedIntro(it.seriesId);
    const from = mark ? Math.max(0, mark.from - 2000) : 15000, to = mark ? mark.to : 25000;
    const inWindow = pos >= from && pos < Math.max(to - 3000, from + 1);
    const win = it.key + ':' + from;
    if (inWindow && this.introFor !== win) {
      this.introFor = win;
      this.introTarget = mark ? mark.to : pos + FIXED_JUMP_MS;
      this.introHideAt = Date.now() + (mark ? Math.max(to - pos, 1000) : 10000);
      this.introBtn = h('button.btn.primary.focusable.intro-skip', { dataset: { fid: 'intro' }, onclick: () => this.skipIntro() }, h('span', null, 'Intro überspringen'));
      this.el.appendChild(this.introBtn);
      F.restore('intro', this.el);
    } else if (this.introBtn && (!inWindow || Date.now() > this.introHideAt)) this.hideIntro();
  }

  skipIntro() {
    const t = this.introTarget;
    this.hideIntro();
    if (t > 0) { engine.seek(t / 1000); this.time = t / 1000; }
  }

  hideIntro() { if (this.introBtn) { this.introBtn.remove(); this.introBtn = null; } }

  /**
   * AP-1.7 – like the Fire TV: 25 s before the end a panel with the next episode and a 10 s
   * countdown; after 3 episodes in a row without a key press "Schaust du noch?" instead.
   */
  upNextTick() {
    const next = this.queue[0], dur = engine.duration;
    if (!next || !(dur > 60) || engine.paused) return;
    const left = dur - (engine.time || this.time);
    if (left > 25 || this.upNextFor === this.item.key) {
      if (this.upNext && left > 25) this.hideUpNext();
      if (!this.upNext) return;
    }
    if (!this.upNext) {
      this.upNextFor = this.item.key;
      this.upNextAt = Date.now() + 10000;
      const still = (this.autoInARow || 0) >= 3;
      this.upNextStill = still;
      this.upNextCount = h('span', null, '');
      this.upNext = h('div.upnext', null,
        img(next.image, 'upnext-pic'),
        h('div.upnext-text', null,
          h('p.muted', null, still ? 'Schaust du noch?' : 'Nächste Folge'),
          h('h3', null, next.subtitle || next.title),
          h('div.buttons', { dataset: { row: 'upnext' } },
            h('button.btn.primary.focusable', { dataset: { fid: 'un-play' }, onclick: () => { this.autoInARow = 0; this.hideUpNext(); this.playNext(); } },
              h('span', null, still ? 'Weiterschauen' : 'Jetzt abspielen'), this.upNextCount),
            h('button.btn.focusable', { dataset: { fid: 'un-credits' }, onclick: () => { this.autoInARow = 0; this.hideUpNext(); } }, h('span', null, still ? 'Aufhören' : 'Abspann ansehen')))));
      this.el.appendChild(this.upNext);
      this.hideControls();
      F.restore('un-play', this.el);
    }
    if (this.upNextStill) return;   // waits for a key press
    const s = Math.max(0, Math.ceil((this.upNextAt - Date.now()) / 1000));
    this.upNextCount.textContent = '\u00a0·\u00a0' + s + ' s';
    if (s <= 0) { this.autoInARow = (this.autoInARow || 0) + 1; this.hideUpNext(); this.playNext(); }
  }

  hideUpNext() {
    if (this.upNext) { this.upNext.remove(); this.upNext = null; }
  }

  update() {
    if (this.mode !== 'vod' || !this.el) return;
    const dur = engine.duration, t = this.pendingSeek != null ? this.pendingSeek : engine.time || this.time;
    const frac = dur > 0 ? Math.min(Math.max(t / dur, 0), 1) : 0;
    this.fill.style.width = (frac * 100).toFixed(2) + '%';
    this.knob.style.left = (frac * 100).toFixed(2) + '%';
    this.timeEl.textContent = clock(t);
    this.durEl.textContent = dur > 0 ? '−' + clock(dur - t) : '';
    clear(this.playBtn).appendChild(icon(engine.paused ? 'play' : 'pause'));
  }

  jump(sec) {
    const base = this.pendingSeek != null ? this.pendingSeek : engine.time || this.time;
    const dur = engine.duration;
    this.pendingSeek = Math.max(0, dur > 0 ? Math.min(base + sec, dur - 3) : base + sec);
    this.update();
    clearTimeout(this.seekTimer);
    if (this.seekFrom == null) this.seekFrom = base;
    this.seekTimer = setTimeout(() => {
      // AP-4.2 – a forward jump near the start teaches where the intro ends
      if (this.item && this.item.kind === 'episode' && this.item.seriesId != null)
        observeIntro(this.item.seriesId, this.item.key, Math.round(this.seekFrom * 1000), Math.round(this.pendingSeek * 1000));
      this.seekFrom = null;
      engine.seek(this.pendingSeek);
      this.time = this.pendingSeek;
      this.pendingSeek = null;
      this.update();
      this.armHide();
    }, 700);
  }

  seekStep() {
    // held left/right: 10 s steps, then 30 s, then 60 s
    const now = Date.now();
    this.repeat = now - (this.lastStep || 0) < 400 ? (this.repeat || 0) + 1 : 0;
    this.lastStep = now;
    return this.repeat > 12 ? 60 : this.repeat > 4 ? 30 : 10;
  }

  tracksPanel() {
    const tracks = engine.tracks();
    const audio = tracks.filter((t) => t.kind === 'AUDIO'), text = tracks.filter((t) => t.kind === 'TEXT');
    const curA = engine.currentTrack('AUDIO'), curT = local.get('pref.subsOff', true) ? -1 : engine.currentTrack('TEXT');
    let d;
    const pick = (kind, index) => {
      if (kind === 'TEXT') local.set('pref.subsOff', index < 0);
      const tr = tracks.find((t) => t.kind === kind && t.index === index);
      const pid = model.profile.id;
      if (kind === 'AUDIO' && tr && tr.lang) local.set('pref.audioLang.' + pid, tr.lang);
      if (kind === 'TEXT') local.set('pref.textLang.' + pid, index < 0 ? 'off' : tr && tr.lang ? tr.lang : null);
      engine.selectTrack(kind, index);
      d.close();
    };
    const opt = (label, on, fn) => h('button.option.focusable', { class: on ? 'on' : '', onclick: fn }, on ? icon('check') : h('span.ic-space'), h('span', null, label));
    d = app.dialog([
      h('h2', null, 'Ton & Untertitel'),
      h('div.cols', null,
        h('div.col', null, h('h3', null, 'Tonspur'), audio.length ? audio.map((t) => opt(t.label, t.index === curA, () => pick('AUDIO', t.index))) : h('p.muted', null, 'Nur eine Tonspur')),
        h('div.col', null, h('h3', null, 'Untertitel'), opt('Aus', curT < 0 && !this.extCues, () => { this.extCues = null; this.showSubtitle(''); pick('TEXT', -1); }),
          text.map((t) => opt(t.label, t.index === curT && !this.extCues, () => { this.extCues = null; pick('TEXT', t.index); })),
          this.extCues ? opt('OpenSubtitles', true, () => d.close()) : null,
          // AP-4.1 – only when asked: costs one of the daily downloads
          this.mode === 'vod' ? opt('Untertitel suchen (OpenSubtitles)', false, () => { d.close(); this.loadOpenSubtitles(); }) : null)),
    ], { cls: 'panel-right' });
  }

  async loadOpenSubtitles() {
    const item = this.item;
    if (!item) return;
    const pref = local.get('pref.textLang.' + model.profile.id);
    const lang = pref && pref !== 'off' ? String(pref).slice(0, 2).toLowerCase() : 'de';
    app.toast('Suche Untertitel …');
    try {
      const r = await fetchSubtitles(item, lang);
      if (this.item !== item) return;
      engine.selectTrack('TEXT', -1);   // the stream's own off, ours on
      this.extCues = r.cues;
      app.toast('Untertitel geladen' + (r.name ? ' · ' + r.name : ''));
    } catch (e) {
      app.toast(e.message || 'Keine Untertitel gefunden');
    }
  }

  /** Live TV: ▶ opens picture format and audio/subtitles (VOD has them as buttons). */
  liveOptions() {
    let d;
    const go = (fn) => { d.close(); fn(); };
    const prev = this.prevChannel;
    d = app.dialog([h('h2', null, 'Einstellungen'),
      prev ? h('button.option.focusable', { onclick: () => go(() => this.backToPrevious()) }, h('span.ic-space'), h('span', null, 'Zurück zu ' + prev.name, h('small', null, 'oder Taste 0 bzw. PRE-CH'))) : null,
      h('button.option.focusable', { onclick: () => go(() => this.fitPanel()) }, h('span.ic-space'), h('span', null, 'Bildformat', h('small', null, ({ fit: 'Ganzes Bild', zoom: 'Bildschirm füllen', auto: 'Automatisch' })[local.get('pref.fit', 'fit')] || 'Ganzes Bild'))),
      h('button.option.focusable', { onclick: () => go(() => this.tracksPanel()) }, h('span.ic-space'), h('span', null, 'Ton & Untertitel', h('small', null, 'Sprache und Untertitel dieses Senders')))], { cls: 'panel-right' });
  }

  fitPanel() {
    const cur = local.get('pref.fit', 'fit');
    let d;
    const pick = (m) => { local.set('pref.fit', m); engine.setFit(m); d.close(); };
    const opt = (m, label, sub) => h('button.option.focusable', { class: cur === m ? 'on' : '', onclick: () => pick(m) },
      cur === m ? icon('check') : h('span.ic-space'), h('span', null, label, h('small', null, sub)));
    d = app.dialog([h('h2', null, 'Bildformat'),
      opt('fit', 'Ganzes Bild', 'nichts abgeschnitten · gestauchte Sender (z. B. 1280×1080) automatisch in 16:9'),
      opt('zoom', 'Bildschirm füllen', 'ohne Ränder, Bild ggf. gestreckt'),
      opt('auto', 'Automatisch', 'wie vom Sender vorgesehen')], { cls: 'panel-right' });
  }

  showSubtitle(text) {
    if (!this.subs) return;
    this.subs.textContent = text ? String(text).replace(/<[^>]+>/g, '') : '';
  }

  // MARK: live TV
  tune(channel) {
    if (this.channel && this.channel.id !== channel.id) this.prevChannel = this.channel;
    this.channel = channel;
    this.retried = false;
    model.rememberWatched(channel);
    this.renderLive();
    this.load(model.streamURL(liveItem(channel)), 0);
    this.loadEpg();
  }

  zap(step) {
    const i = this.list.findIndex((c) => c.id === this.channel.id);
    const next = this.list[(i + step + this.list.length) % this.list.length];
    if (next) this.tune(next);
  }

  async loadEpg() {
    const id = this.channel.id;
    this.epg = model.epg.cached(id) || [];
    this.renderBanner();
    if (!local.get('pref.epg', true)) return;
    const entries = await model.epg.load(id, model.client);
    if (this.active && this.channel && this.channel.id === id) { this.epg = entries; this.renderBanner(); }
  }

  renderLive() {
    clear(this.el);
    this.el.className = 'player-ui live';
    this.subs = h('div.subs');
    this.banner = h('div.banner');
    this.spinner = h('div.spinner');
    this.el.append(this.subs, this.spinner, this.banner);
    this.renderBanner();
    this.flashBanner();
  }

  renderBanner() {
    if (!this.banner) return;
    const c = this.channel;
    const now = (this.epg || []).find(isNow), next = (this.epg || []).find((e) => now && e.start >= now.stop);
    const pos = this.list.findIndex((x) => x.id === c.id) + 1;
    clear(this.banner).append(
      h('div.b-logo', null, img(c.logo, 'logo-pic', h('div.ch-name', null, c.name))),
      h('div.b-text', null,
        h('div.b-channel', null, h('span.num', null, String(pos)), c.name, model.isFavorite(c) ? icon('star', 'fav') : null),
        now ? h('div.b-now', null, h('span.time', null, `${hhmm(now.start)}–${hhmm(now.stop)}`), now.title) : h('div.b-now.muted', null, 'Keine Programminfos'),
        now ? h('div.b-bar', null, h('div.bar', { style: { width: (progressOf(now) * 100).toFixed(1) + '%' } })) : null,
        next ? h('div.b-next', null, h('span.time', null, 'Danach ' + hhmm(next.start)), next.title) : null),
      h('div.b-hints', null, h('span', null, 'OK  Senderliste'), h('span', null, '▲ ▼  umschalten'), h('span', null, '0–9  Sender'), h('span', null, '▶  Bildformat & Ton'),
        h('span', null, h('span.red', null, '● '), model.isFavorite(c) ? 'Favorit entfernen' : 'Als Favorit merken')));
  }

  flashBanner() {
    if (!this.el) return;
    this.el.classList.add('show');
    clearTimeout(this.hideTimer);
    this.hideTimer = setTimeout(() => this.el && this.el.classList.remove('show'), 5000);
  }

  channelList() {
    let d;
    const items = this.list.map((c, i) => h('button.option.focusable.ch-option', {
      class: c.id === this.channel.id ? 'on' : '', dataset: { fid: 'lc-' + c.id, autofocus: c.id === this.channel.id ? '' : null },
      onclick: () => { d.close(); this.tune(c); },
    }, h('span.num', null, String(i + 1)), h('span.name', null, c.name), model.isFavorite(c) ? icon('star', 'fav') : null));
    d = app.dialog([h('h2', null, this.category), h('div.vscroll.list', { dataset: { pad: '200' } }, items)], { cls: 'panel-left' });
    const cur = d.box.querySelector('.ch-option.on');
    if (cur) F.focus(cur);
  }

  // MARK: keys
  /** Blue key: what the TV's player reports about the stream (for problems on single TV models). */
  toggleDiagnostics() {
    if (this.diag) { clearInterval(this.diagTimer); this.diag.remove(); this.diag = null; return; }
    this.diag = h('div.diag');
    this.el.appendChild(this.diag);
    const draw = () => { if (this.diag) { clear(this.diag); for (const l of engine.diagnostics()) this.diag.appendChild(h('div', null, l)); } };
    draw();
    this.diagTimer = setInterval(draw, 1000);
  }

  onKey(code) {
    if (code === K.BLUE) { this.toggleDiagnostics(); return; }
    if (this.mode === 'live') return this.liveKey(code);
    this.autoInARow = 0;   // somebody is watching
    if (this.introBtn && !this.controlsShown) {
      if (code === K.ENTER) { this.skipIntro(); return; }
      this.hideIntro();
      if (code === K.BACK) return;
    }
    if (this.upNext) {
      if (code === K.LEFT || code === K.RIGHT) { F.move(code === K.LEFT ? 'left' : 'right'); return; }
      if (code === K.ENTER) { const f = this.upNext.querySelector('.focused'); if (f) f.click(); return; }
      if (code === K.BACK) { this.hideUpNext(); return; }
    }
    const shown = this.controlsShown;
    switch (code) {
      case K.BACK:
        if (shown && !engine.paused) { this.hideControls(); return; }
        this.stop();
        return;
      case K.PLAYPAUSE: engine.toggle(); this.showControls(); return;
      case K.PLAY: engine.play(); this.showControls(); return;
      case K.PAUSE: engine.pause(); this.showControls(); return;
      case K.STOP: this.stop(); return;
      case K.FF: this.showControls('scrub'); this.jump(30); return;
      case K.RW: this.showControls('scrub'); this.jump(-10); return;
      case K.NEXT: if (this.queue.length) this.playNext(); return;
      case K.LEFT: case K.RIGHT: {
        const onScrub = shown && F.focused() && F.focused().dataset.fid === 'scrub';
        if (!shown || onScrub) {
          if (!shown) this.showControls('scrub');
          const step = this.seekStep();
          this.jump(code === K.LEFT ? -step : step);
          return;
        }
        F.move(code === K.LEFT ? 'left' : 'right');
        this.armHide();
        return;
      }
      case K.UP: case K.DOWN:
        if (!shown) { this.showControls(); return; }
        F.move(code === K.UP ? 'up' : 'down');
        this.armHide();
        return;
      case K.ENTER:
        if (!shown) { this.showControls(); return; }
        if (F.focused() && F.focused().dataset.fid === 'scrub') { engine.toggle(); this.update(); this.armHide(); return; }
        if (F.focused()) F.focused().click();
        this.armHide();
        return;
      default:
    }
  }

  /** AP-1.4 – the previous channel (PRE-CH, or 0 alone). */
  backToPrevious() {
    const p = this.prevChannel;
    if (!p) { app.toast('Noch kein vorheriger Sender'); return; }
    if (!this.list.some((c) => c.id === p.id)) this.list = [p].concat(this.list);
    this.tune(p);
  }

  /** AP-1.4 – digits pick the n-th channel of the list (numbers as in the channel list). */
  digit(d) {
    this.digits = ((this.digits || '') + d).slice(0, 4);
    if (!this.digitBox) { this.digitBox = h('div.digit-box'); this.el.appendChild(this.digitBox); }
    this.digitBox.textContent = this.digits;
    clearTimeout(this.digitTimer);
    this.digitTimer = setTimeout(() => {
      const n = Number(this.digits);
      this.digits = '';
      if (this.digitBox) { this.digitBox.remove(); this.digitBox = null; }
      if (n === 0) { this.backToPrevious(); return; }
      const c = this.list[n - 1];
      if (c) this.tune(c); else app.toast(`Es gibt nur ${this.list.length} Sender in „${this.category}“`);
    }, 1500);
  }

  liveKey(code) {
    if (code >= 48 && code <= 57) { this.digit(code - 48); return; }
    switch (code) {
      case K.BACK: case K.STOP: this.stop(); return;
      case K.UP: case K.CH_UP: this.zap(-1); return;
      case K.DOWN: case K.CH_DOWN: this.zap(1); return;
      case K.ENTER: this.channelList(); return;
      case K.RIGHT: this.liveOptions(); return;
      case K.PRECH: this.backToPrevious(); return;
      case K.INFO: case K.LEFT: this.flashBanner(); return;
      case K.RED: model.toggleFavorite(this.channel); this.renderBanner(); this.flashBanner(); return;
      case K.PLAYPAUSE: engine.toggle(); return;
      default:
    }
  }
}

export const player = new Player();
