// The shared name test cases (shared/names/*.tsv) – Fire TV and iPhone run the same file.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { display, episode } from '../src/core/names.js';

const rows = (f) => readFileSync(new URL('../../shared/names/' + f, import.meta.url), 'utf8')
  .split('\n').filter((l) => l && !l.startsWith('#')).map((l) => l.split('\t'));

test('shared names: display', () => {
  for (const [raw, want] of rows('display.tsv')) assert.equal(display(raw), want, JSON.stringify(raw));
});

test('shared names: episodes', () => {
  for (const [raw, series, n, want] of rows('episode.tsv')) assert.equal(episode(raw, series, Number(n)), want, JSON.stringify(raw));
});
