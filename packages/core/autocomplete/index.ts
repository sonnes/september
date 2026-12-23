import { isTag, endsWithTag } from '../rules/audio-tags.ts';
import { Autocomplete, type ObserveOptions, type PhraseOptions } from './autocomplete.ts';
import { SEED_CORPUS } from './corpus.ts';
import { DICTIONARY } from './dictionary.ts';
import { tokenize } from './tokenizer.ts';

export type { Autocomplete, ObserveOptions, PhraseOptions };

/** The most words in one suggestion stripe. */
export const MAX_SUGGESTIONS = 6;
/** How deep the search for learned audio tags goes. */
const TAG_SEARCH = 50;
/** The most learned tags in one suggestion stripe. */
const MAX_TAGS = 2;
const NEXT_WORDS = 5;
const COMPLETIONS = 10;
const TRAILING_PARTIAL = /[\p{L}\p{N}][\p{L}\p{N}'’_-]*$/u;

/** The engine, trained on September's spoken corpus and dictionary. */
export function createEngine(): Autocomplete {
  return new Autocomplete(SEED_CORPUS, DICTIONARY);
}

/** Whether the text ends with a finished word, a mark, or an audio tag. */
export function isWordComplete(text: string): boolean {
  return /[\s.,!?;:\]]$/.test(text);
}

/**
 * The stripe suggestions for the composer text. After a finished word, the
 * learned tags follow the words. At most two tags come, and the stripe holds at
 * most `MAX_SUGGESTIONS`, so a full row of words leaves `wordRow` a tile for
 * a tag of the mood.
 */
export function suggestionsFor(
  engine: Autocomplete,
  text: string,
  spaceId?: string,
): string[] {
  if (text.trim().length === 0) return [];

  if (!isWordComplete(text)) {
    const match = text.match(TRAILING_PARTIAL);
    if (!match || match.index === undefined) return [];
    const partial = match[0];
    const before = text.slice(0, match.index);
    return engine
      .completions(partial, COMPLETIONS, before.trim() ? before : '<s>', spaceId)
      .slice(0, MAX_SUGGESTIONS);
  }

  if (!tokenize(text).some((token) => token.kind === 'word' || token.kind === 'tag')) {
    return [];
  }

  const found = engine.nextWords(text, TAG_SEARCH, spaceId);
  // A learned tag is rarer than a word, so the search for tags goes further
  // down the list.
  const tags = found.filter(isTag).slice(0, MAX_TAGS);
  const nextWords = found.slice(0, NEXT_WORDS).filter((word) => !isTag(word));
  return [...nextWords, ...tags].slice(0, MAX_SUGGESTIONS);
}

/**
 * Full draft-continuing personal phrase suggestions for mid-sentence history
 * stripes, grounded strictly in user-observed messages and optional note lines.
 */
export function phraseSuggestionsFor(
  engine: Autocomplete,
  draft: string,
  options?: { spaceId?: string; extraHistory?: readonly string[]; limit?: number },
): string[] {
  return engine.predictPhrases(draft, options?.limit ?? 3, {
    spaceId: options?.spaceId,
    extraHistory: options?.extraHistory,
  });
}

/**
 * Replace the partial word, or append after completed text. A tag never
 * completes a word, so it goes after the text. A word after a tag gets a space.
 */
export function applySuggestion(text: string, word: string): string {
  if (endsWithTag(text) || (isTag(word) && /\S$/.test(text))) {
    return `${text} ${word} `;
  }
  const kept = isWordComplete(text) ? text : text.replace(/\S+$/, '');
  return `${kept}${word} `;
}
