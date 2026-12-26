// Kids profile pieces, like on the Fire TV (KidUi.kt / ScreenTimeUi.kt): the bear's speech bubble,
// the recorded sentences and the "Für heute ist Schluss" lock screen.
import { h } from './dom.js';
import { app } from './app.js';
import { model } from '../core/model.js';
import { askPin } from './widgets.js';
import { button } from './parts.js';

// the recorded sentences live on GitHub Pages (docs/sounds): the self-update only brings code
const SOUNDS = 'https://gianlucako95.github.io/Couchpotato/sounds/';
const BEAR = 'img/animal2.png';
let audio = null;

/** Plays one of the recorded sentences (fsk_film, fsk_serie, schluss_zeit, schluss_nacht). */
export function speak(name) {
  stopSpeaking();
  try {
    audio = new Audio(SOUNDS + name + '.mp3');
    const p = audio.play();
    if (p && p.catch) p.catch(() => {});
  } catch (e) { /* no sound on this TV */ }
}

export function stopSpeaking() {
  if (!audio) return;
  try { audio.pause(); } catch (e) { /* gone */ }
  audio = null;
}

/** The bear with a white speech bubble ("Ohoh, dieser Film ist noch nichts für dich …"). */
export function kidBubble(text) {
  return h('div.kid-bubble-row', null,
    h('img.kid-bear', { src: BEAR, alt: '' }),
    h('div.kid-bubble', null, text));
}

/** The parents' PIN – set one first if there is none yet. resolve(true) when it was right. */
export async function parentsOk(hint) {
  const pin = await askPin(hint || 'Eltern-PIN', { setNew: !model.pinSet, check: (p) => model.checkPin(p) });
  if (pin == null) return false;
  if (!model.pinSet) model.setPin(pin);
  return true;
}

let lock = null;   // the open lock screen (a dialog nobody can close with Back)

/**
 * Kids profile after the daily screen time or at bedtime: friendly, but closed – parents can give
 * 30 minutes more. Called every minute, after the player stopped and when the profile changes.
 */
export function checkLock() {
  const reason = model.profile.kid ? model.lockReason() : null;
  if (!reason) {
    if (lock) { const d = lock; lock = null; d.close(); stopSpeaking(); }
    return;
  }
  if (lock || (app.player && app.player.active)) return;   // the player stops itself and calls again
  const night = model.lockIsNight();
  speak(night ? 'schluss_nacht' : 'schluss_zeit');
  const d = app.dialog([
    h('div.kid-lock-art', null,
      h('div.kid-moon'),
      h('img.kid-sleepy', { src: BEAR, alt: '' }),
      h('span.kid-z.z1', null, 'z'), h('span.kid-z.z2', null, 'z'), h('span.kid-z.z3', null, 'Z')),
    h('h1.kid-title', null, 'Für heute ist Schluss'),
    h('div.kid-bubble.center', null, night ? 'Jetzt ist Schlafenszeit. Gute Nacht und schlaf schön!' : reason + '. Morgen geht’s weiter!'),
    h('div.buttons', { dataset: { row: 'kidlock' } },
      button('Eltern: 30 Minuten mehr', async () => {
        if (!(await parentsOk('30 Minuten mehr für heute'))) return;
        model.addBonus(30);
        checkLock();
        app.toast('30 Minuten mehr für heute');
      }, { primary: true, fid: 'kl-more' }),
      button('Profil wechseln', () => { const x = lock; lock = null; x.close(); stopSpeaking(); app.openProfiles(); }, { fid: 'kl-switch' })),
  ], { cls: 'kid-lock', onBack: () => {} });
  d.box.classList.add('kid-lock-backdrop');
  lock = d;
}
