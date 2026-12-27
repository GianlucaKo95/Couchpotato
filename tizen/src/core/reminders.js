// Roadmap AP-3.3 – reminders, the same household list as on the Fire TV ("couchpotato" →
// "reminders": [{ch, name, logo, cat, start, stop, title}], times in ms). A minute before: a note;
// at the start, when Couchpotato is on screen: switch to the channel.
import { model } from './model.js';

function list() {
  try { return JSON.parse(model.data.value('couchpotato', 'reminders') || '[]') || []; } catch (e) { return []; }
}

export const reminders = {
  all: list,
  has(ch, start) { return list().some((r) => r.ch === ch && r.start === start); },
  /** On/off; returns whether it is on now. */
  toggle(c, show) {
    const now = Date.now();
    const l = list().filter((r) => (r.stop || 0) > now);
    const i = l.findIndex((r) => r.ch === c.id && r.start === show.start);
    if (i >= 0) l.splice(i, 1);
    else l.push({ ch: c.id, name: c.name, logo: c.logo || '', cat: c.cat || '', start: show.start, stop: show.stop, title: show.title });
    model.data.setString('couchpotato', 'reminders', JSON.stringify(l));
    return i < 0;
  },
  noted: {},
  switched: {},
  /** Every 20 s. */
  check(onNote, onSwitch) {
    const now = Date.now();
    for (const r of list()) {
      const key = r.ch + '@' + r.start;
      if (r.start - now >= 0 && r.start - now <= 75000 && !this.noted[key]) { this.noted[key] = 1; onNote(r); }
      if (now >= r.start && now < r.start + 120000 && !this.switched[key] && !document.hidden) { this.switched[key] = 1; onSwitch(r); }
    }
  },
};
