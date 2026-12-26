// Builds the Samsung TV app: bundles the code for old TV browsers (down to Chromium 47, 2017 models / Tizen 3.0),
// copies pictures and fonts and packs everything into dist/couchpotato.wgt.
import { build } from 'esbuild';
import { mkdirSync, rmSync, cpSync, readFileSync, writeFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { join, relative } from 'node:path';
import { zipSync } from 'fflate';

const out = 'dist/app';
const version = process.env.CP_VERSION || '1.0.0';
rmSync('dist', { recursive: true, force: true });
mkdirSync(join(out, 'img'), { recursive: true });
mkdirSync(join(out, 'fonts'), { recursive: true });

await build({
  entryPoints: ['src/main.js'],
  bundle: true,
  minify: true,
  format: 'iife',
  target: ['chrome56'],
  outfile: join(out, 'app.js'),
  define: {
    __CP_SUPABASE_URL__: JSON.stringify(process.env.SUPABASE_URL || ''),
    __CP_SUPABASE_KEY__: JSON.stringify(process.env.SUPABASE_PUBLISHABLE_KEY || ''),
    __CP_VERSION__: JSON.stringify(version),
    // TMDB key/token from the repo secret TMDB_TOKEN (same as the Fire TV build; empty = TMDB off)
    __CP_TMDB_TOKEN__: JSON.stringify((process.env.TMDB_TOKEN || '').trim().replace(/"/g, '')),
    // store builds can switch the self-update off: CP_SELF_UPDATE=0
    __CP_SELF_UPDATE__: JSON.stringify(process.env.CP_SELF_UPDATE !== '0'),
  },
  legalComments: 'none',
  loader: { '.html': 'text' },   // the shared trailer page (docs/player) travels inside app.js
});

// Tizen 3.0 (2017 TVs) runs Chromium 47: no async/await, destructuring, default parameters,
// object spread … esbuild cannot rewrite all of that, Babel can (to generators, which 47 has).
// "use strict" lets let/const and classes run there.
{
  const babel = await import('@babel/core');
  const src = readFileSync(join(out, 'app.js'), 'utf8');
  const res = await babel.transformAsync(src, {
    babelrc: false, configFile: false, sourceType: 'script', compact: true, comments: false,
    presets: [['@babel/preset-env', { targets: { chrome: '47' }, modules: false }]],
  });
  const min = await (await import('esbuild')).transform(res.code, { minify: true, target: 'es2015' });
  writeFileSync(join(out, 'app.js'), '"use strict";' + min.code);
}

cpSync('static/index.html', join(out, 'index.html'));
// CSS variables only exist from Chromium 49: put the values in place (all defined once in :root)
{
  const css = readFileSync('static/style.css', 'utf8');
  const root = css.match(/:root\s*\{([^}]*)\}/);
  const vars = {};
  for (const m of (root ? root[1] : '').matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)) vars[m[1]] = m[2].trim();
  let flat = css.replace(/:root\s*\{[^}]*\}/, '');
  for (let i = 0; i < 3; i++) flat = flat.replace(/var\((--[\w-]+)(?:\s*,\s*([^)]+))?\)/g, (all, name, fallback) => vars[name] ?? fallback ?? all);
  if (/var\(--/.test(flat)) throw new Error('style.css: unresolved CSS variable');
  writeFileSync(join(out, 'style.css'), flat);
}
const buildNo = Number(version.split('.').pop()) || 0;
writeFileSync(join(out, 'boot.js'), readFileSync('static/boot.js', 'utf8').replace('__BUILD__', String(buildNo)));
cpSync('static/icon.png', join(out, 'icon.png'));
for (let i = 0; i < 12; i++) cpSync(`../ios/Couchpotato/Assets.xcassets/Animal${i}.imageset/a.png`, join(out, 'img', `animal${i}.png`));
for (const f of ['inter_400.ttf', 'inter_500.ttf', 'inter_600.ttf', 'inter_700.ttf', 'baloo2_800.ttf']) cpSync(join('../app/src/main/res/font', f), join(out, 'fonts', f));
writeFileSync(join(out, 'config.xml'), readFileSync('static/config.xml', 'utf8').replace(/\$VERSION/g, version));
for (const f of ['../FONT_LICENSE_Baloo2.txt', '../FONT_LICENSE_Inter.txt']) if (existsSync(f)) cpSync(f, join(out, f.slice(3)));

// widget = zip of the folder
const files = {};
(function walk(dir) {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p);
    else files[relative(out, p).split('\\').join('/')] = new Uint8Array(readFileSync(p));
  }
})(out);
writeFileSync('dist/couchpotato.wgt', zipSync(files, { level: 9 }));

// self-update: what the installed apps download (published on the tizen-update branch by CI)
const { createHash } = await import('node:crypto');
mkdirSync('dist/update', { recursive: true });
const appJs = readFileSync(join(out, 'app.js')), css = readFileSync(join(out, 'style.css'));
cpSync(join(out, 'app.js'), 'dist/update/app.js');
cpSync(join(out, 'style.css'), 'dist/update/style.css');
const sha = (b) => createHash('sha256').update(b).digest('hex');
writeFileSync('dist/update/latest.json', JSON.stringify({ version, build: buildNo, js: 'app.js', css: 'style.css', jsSha256: sha(appJs), cssSha256: sha(css) }, null, 1));
console.log(`dist/couchpotato.wgt (${version}) – ${Object.keys(files).length} files`);
