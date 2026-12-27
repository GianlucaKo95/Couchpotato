import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { providerId } from '../src/core/providers.js';

test('provider id = first 8 hex of sha256(server|user), like Fire TV and iPhone', () => {
  const want = createHash('sha256').update('http://example.org:8080|max').digest('hex').slice(0, 8);
  assert.equal(providerId({ server: 'http://Example.org:8080/ ', user: ' Max' }), want);
  assert.equal(providerId({ server: '', user: 'x' }), null);
});
