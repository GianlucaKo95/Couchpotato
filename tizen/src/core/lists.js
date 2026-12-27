// Roadmap AP-2.3 – own channel lists per profile ("Sport", "Nachrichten" …), the same household
// entry as on the Fire TV ("couchpotato" → "channelLists" + profile: [{name, ch:[{id,name,logo,cat}]}]).
import { model } from './model.js';

const key = () => 'channelLists' + (model.profile.suffix || '');

export const lists = {
  PREFIX: 'list:',
  all() {
    const raw = model.data.json('couchpotato', key());
    return (Array.isArray(raw) ? raw : []).map((l) => ({
      name: String(l.name || ''),
      channels: (l.ch || []).map((c) => ({ id: c.id, name: model.channelName(c.id, c.name || ''), logo: c.logo || null, cat: c.cat || null })),
    }));
  },
  get(name) { return this.all().find((l) => l.name === name) || null; },
  save(all) {
    model.data.setJSON('couchpotato', key(), all.map((l) => ({ name: l.name, ch: l.channels.map((c) => ({ id: c.id, name: c.name, logo: c.logo || '', cat: c.cat || '' })) })));
    model.memo.clear();
    model.emit();
  },
  /** Adds or removes (a new name makes a new list); returns whether the channel is in it now. */
  toggle(name, c) {
    const all = this.all();
    const l = all.find((x) => x.name === name);
    if (!l) { all.push({ name: String(name).trim().slice(0, 30), channels: [c] }); this.save(all); return true; }
    const inIt = l.channels.some((x) => x.id === c.id);
    l.channels = inIt ? l.channels.filter((x) => x.id !== c.id) : l.channels.concat([c]);
    this.save(all);
    return !inIt;
  },
};
