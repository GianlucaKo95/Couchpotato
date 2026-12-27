import test from 'node:test';
import assert from 'node:assert/strict';
import { parseVtt, cueAt } from '../src/core/subtitles.js';

test('parses WEBVTT and finds the cue at a time', () => {
  const cues = parseVtt('WEBVTT\n\n1\n00:00:01.000 --> 00:00:03.500\nHallo <i>Welt</i>\n\n00:01:02,000 --> 00:01:04,000 align:start\nZwei\nZeilen\n');
  assert.equal(cues.length, 2);
  assert.equal(cueAt(cues, 2), 'Hallo Welt');
  assert.equal(cueAt(cues, 3.6), '');
  assert.equal(cueAt(cues, 63), 'Zwei\nZeilen');
});
