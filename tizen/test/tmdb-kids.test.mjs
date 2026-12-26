import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cleanName, parse } from '../src/core/tmdb.js';
import { similar } from '../src/core/recommender.js';
import { model } from '../src/core/model.js';

test('cleanName like Tmdb.cleanName', () => {
  assert.deepEqual(cleanName('DE - Der Pate (1972) [4K]'), ['Der Pate', '1972']);
  assert.deepEqual(cleanName('|DE| Findet Nemo HD'), ['Findet Nemo', null]);
});

test('parse takes FSK, trailer, country like the Fire TV', () => {
  const d = parse({
    id: 9, title: 'X', overview: 'Plot', release_date: '2003-05-30', runtime: 100, vote_average: 7.8, vote_count: 1234,
    genres: [{ name: 'Animation' }], production_countries: [{ iso_3166_1: 'US' }],
    credits: { cast: [{ name: 'A', character: 'Nemo' }], crew: [{ job: 'Director', name: 'D' }] },
    release_dates: { results: [{ iso_3166_1: 'US', release_dates: [{ certification: 'G' }] }, { iso_3166_1: 'DE', release_dates: [{ certification: '' }, { certification: '0' }] }] },
    videos: { results: [{ site: 'YouTube', type: 'Trailer', iso_639_1: 'en', key: 'en_trailer1' }, { site: 'YouTube', type: 'Trailer', iso_639_1: 'de', key: 'de_trailer1' }] },
  }, false);
  assert.equal(d.fsk, '0');
  assert.equal(d.trailer, 'de_trailer1');
  assert.equal(d.country, 'US');
  assert.equal(d.year, '2003');
  assert.deepEqual(d.cast, ['A (Nemo)']);
  assert.equal(d.director, 'D');
  const tv = parse({ id: 3, first_air_date: '2010-01-01', origin_country: ['DE'], created_by: [{ name: 'C' }], content_ratings: { results: [{ iso_3166_1: 'DE', rating: '12' }] } }, true);
  assert.equal(tv.fsk, '12');
  assert.equal(tv.director, 'C');
});

test('FSK gate: unknown blocks kids, PIN release wins, adults always', () => {
  const kid = { id: 'k1', kid: true, maxFsk: 6 };
  assert.equal(model.gate('m:1', '12', true, { id: 'a', kid: false }), 'allowed');
  assert.equal(model.gate('m:1', null, false, kid), 'checking');
  assert.equal(model.gate('m:1', null, true, kid), 'FSK unbekannt');
  assert.equal(model.gate('m:1', '6', true, kid), 'allowed');
  assert.equal(model.gate('m:1', '12', true, kid), 'FSK 12');
  model.unlockTitle('m:1', kid);
  assert.equal(model.gate('m:1', '12', true, kid), 'allowed');
});

test('similar: shared genres and category', () => {
  const e = (id, genre, cat, rating = 5) => ({ kind: 'm', itemId: id, id: 'm:' + id, genre, categoryKey: 'm:' + cat, rating });
  const of = e(1, 'Action, Comedy', 'a');
  const r = similar([of, e(2, 'Action', 'b'), e(3, 'Drama', 'b'), e(4, 'Drama', 'a'), e(5, 'Comedy, Action', 'a')], of, () => true);
  assert.deepEqual(r.map((x) => x.itemId), [5, 2, 4]);
});
