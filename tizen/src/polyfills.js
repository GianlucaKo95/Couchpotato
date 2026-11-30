// What older Samsung TVs lack: 2017 (Tizen 3.0, Chromium 47) and 2018 (Chromium 56).
if (!String.prototype.padStart) {
  String.prototype.padStart = function padStart(len, fill) {
    let s = String(this);
    const f = fill == null ? ' ' : String(fill);
    while (s.length < len) s = f + s;
    return s.length > len && f.length > 1 ? s.slice(s.length - len) : s;
  };
}
if (!Object.values) Object.values = (o) => Object.keys(o).map((k) => o[k]);
if (!Object.entries) Object.entries = (o) => Object.keys(o).map((k) => [k, o[k]]);
if (!Element.prototype.closest) {
  Element.prototype.closest = function closest(sel) {
    let el = this;
    while (el && el.nodeType === 1) { if (el.matches(sel)) return el; el = el.parentElement; }
    return null;
  };
}
if (!('isConnected' in Node.prototype)) {
  Object.defineProperty(Node.prototype, 'isConnected', { get() { return document.documentElement.contains(this); } });
}
if (!Element.prototype.append) {
  Element.prototype.append = function append(...nodes) {
    for (const n of nodes) this.appendChild(typeof n === 'string' ? document.createTextNode(n) : n);
  };
}
if (!Element.prototype.replaceWith) {
  Element.prototype.replaceWith = function replaceWith(n) { if (this.parentNode) this.parentNode.replaceChild(n, this); };
}
if (!Element.prototype.remove) {
  Element.prototype.remove = function remove() { if (this.parentNode) this.parentNode.removeChild(this); };
}

if (typeof Promise.prototype.finally !== 'function') {
  Promise.prototype.finally = function (fn) {
    return this.then((v) => Promise.resolve(fn()).then(() => v), (e) => Promise.resolve(fn()).then(() => { throw e; }));
  };
}
// NodeList/HTMLCollection: forEach and for…of (Chromium 51)
for (const C of [window.NodeList, window.HTMLCollection]) {
  if (!C) continue;
  if (C === window.NodeList && !C.prototype.forEach) C.prototype.forEach = Array.prototype.forEach;
  if (typeof Symbol === 'function' && Symbol.iterator && !C.prototype[Symbol.iterator]) C.prototype[Symbol.iterator] = Array.prototype[Symbol.iterator];
}
// SHA-256/GCM (noble) only need BigInt to write a 64-bit length; before Chromium 67 there is none:
// lengths here stay far below 2^53, so plain numbers and a DataView helper do the job.
if (typeof window.BigInt === 'undefined') {
  window.BigInt = (n) => Number(n);
  if (!DataView.prototype.setBigUint64) {
    DataView.prototype.setBigUint64 = function (offset, value, little) {
      const hi = Math.floor(value / 4294967296), lo = value >>> 0;
      this.setUint32(offset + (little ? 4 : 0), hi, little);
      this.setUint32(offset + (little ? 0 : 4), lo, little);
    };
  }
}
