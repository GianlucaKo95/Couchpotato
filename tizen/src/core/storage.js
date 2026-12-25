// Small values: localStorage. Big ones (catalogue, series details): IndexedDB.
const mem = new Map();
const ls = (() => {
  try {
    const t = '__cp';
    localStorage.setItem(t, '1');
    localStorage.removeItem(t);
    return localStorage;
  } catch (e) {
    return null;
  }
})();

export const local = {
  get(key, fallback = null) {
    const raw = ls ? ls.getItem('cp.' + key) : mem.get(key);
    if (raw == null) return fallback;
    try { return JSON.parse(raw); } catch (e) { return fallback; }
  },
  set(key, value) {
    const raw = JSON.stringify(value);
    if (ls) {
      try { ls.setItem('cp.' + key, raw); } catch (e) { mem.set(key, raw); }
    } else mem.set(key, raw);
  },
  remove(key) {
    if (ls) ls.removeItem('cp.' + key);
    mem.delete(key);
  },
};

let dbPromise = null;
function db() {
  if (dbPromise) return dbPromise;
  dbPromise = new Promise((resolve) => {
    if (typeof indexedDB === 'undefined') return resolve(null);
    const req = indexedDB.open('couchpotato', 1);
    req.onupgradeneeded = () => req.result.createObjectStore('kv');
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => resolve(null);
  });
  return dbPromise;
}

const bigMem = new Map();

// IndexedDB on older TVs (2017, Tizen 3) can refuse large values (quota) by aborting the
// transaction instead of reporting an error – without onabort the save never finished and the
// catalogue update hung. Every operation therefore ends: on success, error, abort or after 20 s,
// and a value that could not be saved stays in memory so the app keeps working.
const settle = (tx, req, resolve, fallback) => {
  let done = false;
  const end = (v) => { if (!done) { done = true; clearTimeout(t); resolve(v); } };
  const t = setTimeout(() => end(fallback()), 20000);
  if (req) { req.onsuccess = () => end(req.result == null ? null : req.result); req.onerror = () => end(fallback()); }
  if (tx) { tx.oncomplete = () => { if (!req) end(); }; tx.onerror = () => end(fallback()); tx.onabort = () => end(fallback()); }
};

export const big = {
  async get(key) {
    const d = await db();
    if (!d || bigMem.has(key)) return bigMem.has(key) ? bigMem.get(key) : null;
    return new Promise((resolve) => {
      try {
        const tx = d.transaction('kv', 'readonly');
        settle(tx, tx.objectStore('kv').get(key), resolve, () => null);
      } catch (e) { resolve(null); }
    });
  },
  async set(key, value) {
    const d = await db();
    if (!d) { bigMem.set(key, value); return; }
    return new Promise((resolve) => {
      const keep = () => { bigMem.set(key, value); };   // not saved: keep it for this session
      try {
        const tx = d.transaction('kv', 'readwrite');
        tx.objectStore('kv').put(value, key);
        settle(tx, null, () => { bigMem.delete(key); resolve(); }, () => { keep(); resolve(); });
      } catch (e) { keep(); resolve(); }
    });
  },
  async remove(key) {
    const d = await db();
    if (!d) { bigMem.delete(key); return; }
    return new Promise((resolve) => {
      const tx = d.transaction('kv', 'readwrite');
      tx.objectStore('kv').delete(key);
      tx.oncomplete = () => resolve();
      tx.onerror = () => resolve();
    });
  },
  async clear(prefix) {
    const d = await db();
    if (!d) { for (const k of [...bigMem.keys()]) if (k.startsWith(prefix)) bigMem.delete(k); return; }
    return new Promise((resolve) => {
      const tx = d.transaction('kv', 'readwrite');
      const store = tx.objectStore('kv');
      const r = store.openCursor();
      r.onsuccess = () => {
        const c = r.result;
        if (!c) return;
        if (String(c.key).startsWith(prefix)) c.delete();
        c.continue();
      };
      tx.oncomplete = () => resolve();
      tx.onerror = () => resolve();
    });
  },
};
