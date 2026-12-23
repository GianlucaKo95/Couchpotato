#!/usr/bin/env node
// Generates what the three apps share – design values (design/tokens.json) and the name rules
// (names/rules.json) – into Kotlin (Fire TV), Swift (iPhone) and JavaScript/CSS (Samsung).
//   node shared/generate.mjs          write the generated files
//   node shared/generate.mjs --check  fail if a generated file is out of date (CI)
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..');
const t = JSON.parse(readFileSync(join(here, 'design', 'tokens.json'), 'utf8'));
const head = 'GENERATED from shared/design/tokens.json by shared/generate.mjs – do not edit by hand.';
const namesHead = 'GENERATED from shared/names/rules.json by shared/generate.mjs – do not edit by hand.';
const rules = JSON.parse(readFileSync(join(here, 'names', 'rules.json'), 'utf8'));
const tags = rules.tags.join('|');
const colors = Object.entries(t.color);
const tv = Object.entries(t.tv).filter(([k]) => !k.startsWith('_'));
const hex6 = (c) => c.hex.replace('#', '').toUpperCase();
const alpha = (c) => (c.alpha == null ? 1 : c.alpha);
const num = (v) => (Number.isInteger(v) ? String(v) : String(v));

// Kotlin (Fire TV)
const argb = (c) => Math.round(alpha(c) * 255).toString(16).padStart(2, '0').toUpperCase() + hex6(c);
const kotlin = `// ${head}
package de.koeven.couchpotato.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

object DesignColors {
${colors.map(([k, c]) => `    val ${k} = Color(0x${argb(c)})${c.note ? `   // ${c.note}` : ''}`).join('\n')}
}

object DesignTv {
${tv.map(([k, v]) => {
  if (/^text/.test(k)) return `    val ${k} = ${num(v)}.sp`;
  if (/Scale/.test(k)) return `    const val ${k} = ${num(v)}f`;
  if (/Columns/.test(k)) return `    const val ${k} = ${v}`;
  return `    val ${k} = ${num(v)}.dp`;
}).join('\n')}
}
`;

// Swift (iPhone)
const swift = `// ${head}
import SwiftUI

enum DesignColors {
${colors.map(([k, c]) => `    static let ${k} = Color(hex: 0x${hex6(c)})${alpha(c) !== 1 ? `.opacity(${alpha(c)})` : ''}${c.note ? `   // ${c.note}` : ''}`).join('\n')}
}
`;

// CSS (Samsung) – replaces the block between the markers in style.css
const kebab = (s) => s.replace(/[A-Z]/g, (m) => '-' + m.toLowerCase());
const rgba = (c) => {
  const h = hex6(c);
  if (alpha(c) === 1) return '#' + h;
  const [r, g, b] = [0, 2, 4].map((i) => parseInt(h.slice(i, i + 2), 16));
  return `rgba(${r}, ${g}, ${b}, ${alpha(c)})`;
};
const cssVars = [
  ...colors.map(([k, c]) => `  --${kebab(k)}: ${rgba(c)};`),
  ...tv.map(([k, v]) => `  --tv-${kebab(k)}: ${/Scale|Columns/.test(k) ? v : v * 2 + 'px'};`),
];
// short names the stylesheet has always used
const aliases = { bg: 'background', muted: 'text-muted', secondary: 'text-secondary' };
for (const [a, k] of Object.entries(aliases)) cssVars.push(`  --${a}: var(--${k});`);
const cssBlock = `/* ${head} */\n:root {\n${cssVars.join('\n')}\n}\n/* end of generated tokens */`;

const outputs = [
  [join(root, 'app/src/main/java/de/koeven/couchpotato/ui/DesignTokens.kt'), kotlin],
  [join(root, 'ios/Couchpotato/UI/DesignTokens.swift'), swift],
];
const cssFile = join(root, 'tizen/static/style.css');
const css = readFileSync(cssFile, 'utf8');
const re = /\/\* GENERATED from shared\/design[^]*?\/\* end of generated tokens \*\//;
if (!re.test(css)) throw new Error('style.css: no :root block / token markers found');
outputs.push([cssFile, css.replace(re, cssBlock)]);

// name rules
outputs.push(
  [join(root, 'app/src/main/java/de/koeven/couchpotato/data/NameTags.kt'),
    `// ${namesHead}\npackage de.koeven.couchpotato.data\n\n/** Leading tags that are removed from titles and channel names (never from categories). */\ninternal const val NAME_TAGS = "${tags}"\n`],
  [join(root, 'ios/Couchpotato/IPTV/NameTags.swift'),
    `// ${namesHead}\n\n/// Leading tags that are removed from titles and channel names (never from categories).\nenum NameTags {\n    static let pattern = "${tags}"\n}\n`],
  [join(root, 'tizen/src/core/name-tags.js'),
    `// ${namesHead}\n\n/** Leading tags that are removed from titles and channel names (never from categories). */\nexport const NAME_TAGS = '${tags}';\n`],
);

const check = process.argv.includes('--check');
let stale = [];
for (const [file, text] of outputs) {
  const now = existsSync(file) ? readFileSync(file, 'utf8') : '';
  if (now === text) continue;
  if (check) stale.push(file.replace(root + '/', ''));
  else { writeFileSync(file, text); console.log('wrote', file.replace(root + '/', '')); }
}
if (check && stale.length) {
  console.error('Shared files out of date – run: node shared/generate.mjs\n  ' + stale.join('\n  '));
  process.exit(1);
}
if (check) console.log('shared files up to date');
