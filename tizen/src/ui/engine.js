// Video engine: Samsung's AVPlay on the TV (plays HLS, MPEG-TS, MP4, MKV with all audio tracks),
// a plain <video> in a desktop browser for testing. One player for the whole app.
const hasAvplay = () => !!(window.webapis && webapis.avplay);

/**
 * How the preview window is drawn. 2017 TVs (Tizen 3) turn the small window into stripes with the
 * way newer TVs need; the green key in Live TV switches through these until the picture is right,
 * and the choice is kept on this TV.
 */
export const PREVIEW_WAYS = [
  { name: 'Standard' },
  { name: 'Vollbild-Objekt', fullObject: true },
  { name: 'Raster 16', align: 16 },
  { name: 'Vollbild-Objekt + Raster 16', fullObject: true, align: 16 },
  { name: 'Vollbild-Objekt + Raster 16 + füllen', fullObject: true, align: 16, method: 'PLAYER_DISPLAY_MODE_FULL_SCREEN' },
  { name: 'Raster 32', align: 32 },
];
const OLD_TV = (() => {
  try { return /^[23]\./.test(String(tizen.systeminfo.getCapability('http://tizen.org/feature/platform.version'))); } catch (e) { /* not a TV */ }
  return /Tizen [23]\./.test(navigator.userAgent);
})();
export function previewWay() {
  let v = null;
  try { v = window.localStorage.getItem('cp.previewWay'); } catch (e) { /* none */ }
  const n = v == null ? (OLD_TV ? 5 : 0) : Number(v);   // 2017: 'Raster 32' (tested on a UE65MU6179)
  return n >= 0 && n < PREVIEW_WAYS.length ? n : 0;
}
export function setPreviewWay(n) { try { window.localStorage.setItem('cp.previewWay', String(n)); } catch (e) { /* none */ } }

class Engine {
  constructor() {
    this.listeners = {};
    this.url = null;
    this.rect = null;
    this.video = null;
    this.session = 0; // every open() starts a new session; events of older ones are dropped
  }

  on(ev, fn) { this.listeners[ev] = fn; }
  emit(ev, ...a) { const fn = this.listeners[ev]; if (fn) fn(...a); }

  get native() { return hasAvplay(); }

  /** Opens and plays; rect = [x, y, w, h] in 1920×1080 or null for full screen. */
  open(url, { start = 0, rect = null } = {}) {
    this.close();
    const id = ++this.session;
    // AVPlay reports one failed start twice (listener + prepareAsync) and late events can arrive after
    // the next stream was opened: only the first error of the current session counts
    let failed = false;
    this.live = () => id === this.session;
    this.fail = (e) => { if (!this.live() || failed) return; failed = true; this.emit('error', String(e)); };
    screenSaver(false);
    this.url = url;
    this.rect = rect;
    this.ended = false;
    this.log = [];
    if (hasAvplay()) return this.openAvplay(url, start);
    return this.openVideo(url, start);
  }

  openAvplay(url, start) {
    const av = webapis.avplay;
    const obj = document.getElementById('av');
    obj.style.display = 'block';
    av.open(url);
    this.applyRect();
    try { av.setDisplayMethod(this.method()); } catch (e) { /* older TVs */ }
    const live = this.live, fail = this.fail;
    av.setListener({
      onbufferingstart: () => live() && this.emit('buffering', true),
      onbufferingcomplete: () => live() && this.emit('buffering', false),
      onbufferingprogress: () => {},
      oncurrentplaytime: (ms) => live() && this.emit('time', ms / 1000),
      onstreamcompleted: () => { if (live()) { this.ended = true; this.emit('ended'); } },
      onerror: (e) => { this.note('Fehler ' + e); fail(e); },
      onevent: (type, data) => live() && this.note(type + (data ? ' ' + data : '')),
      onsubtitlechange: (dur, text) => live() && this.emit('subtitle', text, dur),
      ondrmevent: () => {},
    });
    return new Promise((resolve, reject) => {
      av.prepareAsync(() => {
        if (!live()) { resolve(); return; }
        this.note('bereit');
        try {
          if (start > 1) av.seekTo(Math.floor(start * 1000));
          av.play();
          // 2017 TVs (Tizen 3) scale a small window wrongly when the rectangle was set before the
          // stream's size was known (stripes in the preview, fine in full screen): set it again now
          this.applyRect();
          try { av.setDisplayMethod(this.method()); } catch (e) { /* older TVs */ }
          // the picture size is known only once it plays: squeezed channels (1280×1080) get 16:9 then
          setTimeout(() => {
            if (!live()) return;
            this.applyRect();
            if (!this.rect) { try { av.setDisplayMethod(this.method()); } catch (e) { /* older TVs */ } }
          }, 600);
          this.emit('buffering', false);
          resolve();
        } catch (e) { fail(e && e.message ? e.message : e); reject(e); }
      }, (e) => { fail(e); reject(new Error(String(e))); });
    });
  }

  openVideo(url, start) {
    const v = this.video || (this.video = document.getElementById('video'));
    v.style.display = 'block';
    this.applyRect();
    v.onwaiting = () => this.emit('buffering', true);
    v.onplaying = () => this.emit('buffering', false);
    v.ontimeupdate = () => this.emit('time', v.currentTime);
    v.onended = () => { this.ended = true; this.emit('ended'); };
    v.onerror = () => this.fail('Video konnte nicht geladen werden');
    v.src = url;
    if (start > 1) v.currentTime = start;
    // a failed start is reported once, through onerror
    return v.play().catch(() => {});
  }

  note(text) { if (this.log) { this.log.push(new Date().toTimeString().slice(0, 8) + ' ' + String(text).slice(0, 120)); if (this.log.length > 8) this.log.shift(); } }

  /** What the TV's player knows about the running stream – shown with the blue key. */
  diagnostics() {
    const lines = [];
    const tv = (f) => { try { return f(); } catch (e) { return '?'; } };
    lines.push('Modell: ' + tv(() => webapis.productinfo.getRealModel()) + ' · Firmware: ' + tv(() => webapis.productinfo.getFirmware()));
    lines.push('Tizen: ' + tv(() => tizen.systeminfo.getCapability('http://tizen.org/feature/platform.version')) + ' · Chrome: ' + ((navigator.userAgent.match(/Chrome\/([\d.]+)/) || [])[1] || '?'));
    lines.push('Player: ' + (hasAvplay() ? 'AVPlay ' + tv(() => webapis.avplay.getVersion()) + ' · ' + tv(() => webapis.avplay.getState()) : 'HTML-Video'));
    lines.push('Adresse: ' + String(this.url || '').replace(/\/\/[^/]+\/(live|movie|series)\/[^/]+\/[^/]+\//, '//…/$1/…/'));
    if (hasAvplay()) {
      const info = tv(() => webapis.avplay.getCurrentStreamInfo());
      if (Array.isArray(info)) for (const t of info) lines.push(t.type + ': ' + String(t.extra_info || '').slice(0, 160));
    }
    lines.push('Vorschau-Weg: ' + (previewWay() + 1) + ' ' + PREVIEW_WAYS[previewWay()].name);
    lines.push('Zeit: ' + Math.round(this.time) + ' s / ' + Math.round(this.duration) + ' s · Bild: ' + JSON.stringify(this.rect || 'voll') + ' · Format: ' + this.method().replace('PLAYER_DISPLAY_MODE_', ''));
    for (const l of this.log || []) lines.push(l);
    return lines;
  }

  setRect(rect) { this.rect = rect; this.applyRect(); }

  applyRect() {
    let [x, y, w, h] = this.rect || [0, 0, 1920, 1080];
    if (hasAvplay()) {
      // small window (preview): the way it is drawn differs between TV generations, see PREVIEW_WAYS
      const way = this.rect ? PREVIEW_WAYS[previewWay()] : PREVIEW_WAYS[0];
      if (this.rect && way.align) { const a = (v) => Math.round(v / way.align) * way.align; [x, y, w, h] = [a(x), a(y), a(w), a(h)]; }
      const obj = document.getElementById('av');
      const box = this.rect && way.fullObject ? [0, 0, 1920, 1080] : [x, y, w, h];
      Object.assign(obj.style, { left: box[0] + 'px', top: box[1] + 'px', width: box[2] + 'px', height: box[3] + 'px' });
      // AVPlay's rectangle is based on 1920×1080 like the page (also on 4K TVs)
      try { webapis.avplay.setDisplayRect(Math.round(x), Math.round(y), Math.round(w), Math.round(h)); } catch (e) { /* not ready */ }
      if (this.rect && way.method) { try { webapis.avplay.setDisplayMethod(way.method); } catch (e) { /* older TVs */ } }
    } else if (this.video) {
      Object.assign(this.video.style, { left: x + 'px', top: y + 'px', width: w + 'px', height: h + 'px' });
    }
  }

  get time() {
    try { return hasAvplay() ? webapis.avplay.getCurrentTime() / 1000 : (this.video ? this.video.currentTime : 0); } catch (e) { return 0; }
  }

  get duration() {
    try {
      if (hasAvplay()) { const d = webapis.avplay.getDuration(); return d > 0 ? d / 1000 : 0; }
      return this.video && isFinite(this.video.duration) ? this.video.duration : 0;
    } catch (e) { return 0; }
  }

  get paused() {
    try { return hasAvplay() ? webapis.avplay.getState() === 'PAUSED' : (this.video ? this.video.paused : true); } catch (e) { return false; }
  }

  get active() {
    try { return hasAvplay() ? !['NONE', 'IDLE'].includes(webapis.avplay.getState()) : !!(this.video && this.video.src); } catch (e) { return false; }
  }

  play() { try { if (hasAvplay()) webapis.avplay.play(); else this.video.play(); } catch (e) { /* ignore */ } }
  pause() { try { if (hasAvplay()) webapis.avplay.pause(); else this.video.pause(); } catch (e) { /* ignore */ } }
  toggle() { if (this.paused) this.play(); else this.pause(); }

  seek(sec) {
    const target = Math.max(0, this.duration ? Math.min(sec, this.duration - 2) : sec);
    try {
      if (hasAvplay()) webapis.avplay.seekTo(Math.floor(target * 1000), () => {}, () => {});
      else this.video.currentTime = target;
    } catch (e) { /* ignore */ }
  }

  /** Audio / subtitle tracks: [{index, kind:'AUDIO'|'TEXT', label}] */
  tracks() {
    if (!hasAvplay()) return [];
    try {
      return webapis.avplay.getTotalTrackInfo().filter((t) => t.type === 'AUDIO' || t.type === 'TEXT').map((t) => {
        let info = {};
        try { info = JSON.parse(t.extra_info || '{}'); } catch (e) { /* plain text */ }
        const lang = info.language || info.track_lang || '';
        return { index: t.index, kind: t.type, lang: String(lang).toLowerCase(), label: languageName(lang) || (t.type === 'AUDIO' ? 'Tonspur ' : 'Untertitel ') + (t.index + 1) };
      });
    } catch (e) { return []; }
  }

  currentTrack(kind) {
    if (!hasAvplay()) return -1;
    try {
      const cur = webapis.avplay.getCurrentStreamInfo().find((t) => t.type === kind);
      return cur ? cur.index : -1;
    } catch (e) { return -1; }
  }

  selectTrack(kind, index) {
    if (!hasAvplay()) return;
    try {
      if (kind === 'TEXT' && index < 0) { webapis.avplay.setSilentSubtitle(true); this.emit('subtitle', ''); return; }
      if (kind === 'TEXT') webapis.avplay.setSilentSubtitle(false);
      webapis.avplay.setSelectTrack(kind, index);
    } catch (e) { /* not supported by this stream */ }
  }

  /**
   * How AVPlay draws the picture. "Ganzes Bild" goes by the stored pixels, so squeezed (anamorphic)
   * channels – 1280×1080, 1440×1080, 960×1080 HD and 720×576 SD – come out narrow (4:3 with bars).
   * Those are meant to be 16:9: HD fills the 16:9 screen, SD follows the stream's own aspect flag.
   */
  method() {
    const fit = this.fit || 'PLAYER_DISPLAY_MODE_LETTER_BOX';
    if (fit !== 'PLAYER_DISPLAY_MODE_LETTER_BOX' || this.rect) return fit;
    const v = this.videoSize();
    if (!v) return fit;
    if (v.h === 1080 && (v.w === 1280 || v.w === 1440 || v.w === 960)) return 'PLAYER_DISPLAY_MODE_FULL_SCREEN';
    if (v.h === 720 && v.w === 960) return 'PLAYER_DISPLAY_MODE_FULL_SCREEN';
    if ((v.h === 576 || v.h === 480) && v.w <= 720) return 'PLAYER_DISPLAY_MODE_AUTO_ASPECT_RATIO';
    return fit;
  }

  videoSize() {
    if (!hasAvplay()) return null;
    try {
      const t = webapis.avplay.getCurrentStreamInfo().find((x) => x.type === 'VIDEO');
      const i = JSON.parse((t && t.extra_info) || '{}');
      const w = Number(i.Width), h = Number(i.Height);
      return w > 0 && h > 0 ? { w, h } : null;
    } catch (e) { return null; }
  }

  /** Picture format: letterbox (whole picture), zoom (fill the screen), stretch. */
  setFit(mode) {
    this.fit = { fit: 'PLAYER_DISPLAY_MODE_LETTER_BOX', zoom: 'PLAYER_DISPLAY_MODE_FULL_SCREEN', auto: 'PLAYER_DISPLAY_MODE_AUTO_ASPECT_RATIO' }[mode] || 'PLAYER_DISPLAY_MODE_LETTER_BOX';
    if (hasAvplay() && !this.rect) { try { webapis.avplay.setDisplayMethod(this.method()); } catch (e) { /* ignore */ } }
    else if (this.video) this.video.style.objectFit = mode === 'zoom' ? 'cover' : 'contain';
  }

  close() {
    this.session++;
    if (hasAvplay()) {
      try { webapis.avplay.stop(); } catch (e) { /* ignore */ }
      try { webapis.avplay.close(); } catch (e) { /* ignore */ }
      const obj = document.getElementById('av');
      if (obj) obj.style.display = 'none';
    } else if (this.video) {
      // detach first: emptying the source fires an error we must not report
      for (const ev of ['onwaiting', 'onplaying', 'ontimeupdate', 'onended', 'onerror']) this.video[ev] = null;
      this.video.pause();
      this.video.removeAttribute('src');
      try { this.video.load(); } catch (e) { /* ignore */ }
      this.video.style.display = 'none';
    }
    this.url = null;
    screenSaver(true);
  }
}

/** No screensaver while a video runs (Samsung's media rule). */
function screenSaver(on) {
  try {
    const s = webapis.appcommon.AppCommonScreenSaverState;
    webapis.appcommon.setScreenSaver(on ? s.SCREEN_SAVER_ON : s.SCREEN_SAVER_OFF);
  } catch (e) { /* not on a TV */ }
}

const LANGS = { de: 'Deutsch', ger: 'Deutsch', deu: 'Deutsch', en: 'Englisch', eng: 'Englisch', fr: 'Französisch', fre: 'Französisch', fra: 'Französisch',
  it: 'Italienisch', ita: 'Italienisch', es: 'Spanisch', spa: 'Spanisch', tr: 'Türkisch', tur: 'Türkisch', pl: 'Polnisch', pol: 'Polnisch',
  ru: 'Russisch', rus: 'Russisch', nl: 'Niederländisch', dut: 'Niederländisch', nld: 'Niederländisch', ar: 'Arabisch', ara: 'Arabisch', ja: 'Japanisch', jpn: 'Japanisch' };
function languageName(code) {
  const c = String(code || '').toLowerCase();
  return LANGS[c] || (c && c !== 'und' ? c.toUpperCase() : '');
}

export const engine = new Engine();
