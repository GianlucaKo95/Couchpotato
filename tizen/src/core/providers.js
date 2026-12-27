// Roadmap AP-4.5 – groundwork for a second provider later: a short id per provider (SHA-256 of
// server + user, first 8 hex digits – the same as on Fire TV and iPhone), the household list
// "providers" and the one in use "providerActive"; new progress entries carry it ("prov").
import { sha256 } from '@noble/hashes/sha256';
import { strToU8 } from 'fflate';

export function providerId(login) {
  if (!login || !login.server || !login.user) return null;
  const base = String(login.server).trim().replace(/\/+$/, '').toLowerCase(), user = String(login.user).trim().toLowerCase();
  const d = sha256(strToU8(base + '|' + user));
  let s = '';
  for (let i = 0; i < 4; i++) s += (d[i] < 16 ? '0' : '') + d[i].toString(16);
  return s;
}

export function registerProvider(data, login) {
  const id = providerId(login);
  if (!id) return;
  const all = data.json('couchpotato', 'providers') || {};
  if (all[id] && data.string('couchpotato', 'providerActive') === id) return;
  if (!all[id]) {
    let host = '';
    try { host = String(login.server).replace(/^\w+:\/\//, '').split(/[/:]/)[0]; } catch (_) { /* empty */ }
    all[id] = { host, at: Date.now() };
  }
  data.setJSON('couchpotato', 'providers', all);
  data.setString('couchpotato', 'providerActive', id);
}
