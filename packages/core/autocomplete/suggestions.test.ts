import { describe, expect, it } from 'vitest';

import { wordRow } from '../rules/audio-tags.ts';
import {
  MAX_SUGGESTIONS,
  applySuggestion,
  createEngine,
  phraseSuggestionsFor,
  suggestionsFor,
} from './index.ts';

describe('suggestionsFor', () => {
  it('offers nothing for empty text', () => {
    const engine = createEngine();

    expect(suggestionsFor(engine, '')).toEqual([]);
    expect(suggestionsFor(engine, '   ')).toEqual([]);
  });

  it('completes a part-written word, within one stripe', () => {
    const words = suggestionsFor(createEngine(), 'I would like some wat');

    expect(words).toContain('water');
    expect(words.length).toBeLessThanOrEqual(MAX_SUGGESTIONS);
    expect(suggestionsFor(createEngine(), 'cof').every((word) => word.startsWith('cof'))).toBe(true);
  });

  it('offers a dictionary word that the seed sentences never use', () => {
    expect(suggestionsFor(createEngine(), 'she was hon')).toContain('honest');
  });

  it('offers the next words after a finished word, without sentence marks', () => {
    const words = suggestionsFor(createEngine(), 'I would like ');

    expect(words.length).toBeGreaterThan(0);
    expect(words).not.toContain('<s>');
    expect(words).not.toContain('</s>');
  });

  it('brings back the words of a space in that space', () => {
    const engine = createEngine();
    for (let i = 0; i < 40; i += 1) engine.observe('please pass the stethoscope', 'clinic');

    expect(suggestionsFor(engine, 'please pass the ', 'clinic')).toContain('stethoscope');
  });

  it('learns a tag from sent messages and offers it after the words', () => {
    const engine = createEngine();
    for (let time = 0; time < 5; time++) engine.observe('that is so funny [laughs]', 'space');

    const found = suggestionsFor(engine, 'that is so funny ', 'space');

    expect(found).toContain('[laughs]');
    const words = found.filter((word) => !word.startsWith('['));
    expect(found.slice(0, words.length)).toEqual(words);
  });

  it('offers at most two learned tags, within one stripe, so a mood tag keeps a tile', () => {
    const engine = createEngine();
    for (const word of ['tea', 'water', 'soup', 'bread', 'juice']) {
      for (let time = 0; time < 10; time++) engine.observe(`please bring ${word}`);
    }
    for (const tag of ['[laughs]', '[giggles]', '[sighs]']) engine.observe(`please bring ${tag}`);

    const found = suggestionsFor(engine, 'please bring ');

    expect(found.length).toBeLessThanOrEqual(MAX_SUGGESTIONS);
    expect(found.filter((word) => word.startsWith('[')).length).toBeLessThanOrEqual(2);
    const row = wordRow(found, { tags: true, examples: ['whispers'], draft: 'please bring ' });
    expect(row).toContain('[whispers]');
  });

  it('never completes a part-written word into a tag', () => {
    const engine = createEngine();
    engine.observe('so funny [laughs]', 'space');

    expect(suggestionsFor(engine, 'so la', 'space')).not.toContain('[laughs]');
  });

  it('treats a typed tag as a finished word', () => {
    expect(suggestionsFor(createEngine(), 'Oh [frustrated sigh]')).not.toContain('sigh]');
  });

  it('uses preceding draft context and audio tags to rank completions and next words', () => {
    const engine = createEngine();
    for (let i = 0; i < 6; i++) {
      engine.observe('can you adjust the headrest', 'care');
      engine.observe('Oh [frustrated sigh] ResetLittleWork please', 'work');
    }

    expect(suggestionsFor(engine, 'can you adjust the h', 'care')[0]).toBe('headrest');
    expect(suggestionsFor(engine, 'Oh [frustrated sigh]', 'work')).toContain('ResetLittleWork');
  });

  it('returns mid-sentence phrase continuations from user history only', () => {
    const engine = createEngine();
    expect(phraseSuggestionsFor(engine, 'actually I would ')).toEqual([]);

    engine.observe('please merge and clean up', 'work');
    expect(phraseSuggestionsFor(engine, 'when ready, merge ', { spaceId: 'work' })).toContain(
      'when ready, merge and clean up',
    );
  });
});

describe('applySuggestion', () => {
  it('replaces the part-written word and adds a space', () => {
    expect(applySuggestion('I want some wat', 'water')).toBe('I want some water ');
  });

  it('puts a next word after the text', () => {
    expect(applySuggestion('I want some ', 'water')).toBe('I want some water ');
  });

  it('puts a tag after a part-written word and keeps the word', () => {
    expect(applySuggestion('I am so hap', '[laughs]')).toBe('I am so hap [laughs] ');
  });

  it('puts a space between a tag and the next word', () => {
    expect(applySuggestion('Oh [frustrated sigh]', 'fine')).toBe('Oh [frustrated sigh] fine ');
  });
});
