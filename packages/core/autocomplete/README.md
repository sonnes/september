# Autocomplete

This module gives word completions, next-word predictions, and mid-sentence personal phrase continuations for the Talk and Notes composers.

## Engine

`Autocomplete` blends three order-5 interpolated Modified Kneser-Ney n-gram models:

- the seed sentences in `corpus.ts`
- every message that the user wrote
- the messages that the user wrote in the current space

A space model reaches its full weight after 500 tokens. `observe(text, spaceId, options)` learns one message of the user. When `options.createdAt` is provided, observation weights decay with a 30-day half-life down to a floor of `0.05`; when omitted, the observation weight is `1`.

At order 1, `NgramModel` blends distinct left-context continuation probability with unigram maximum likelihood, and clamps per-entry discounts below half the weighted count so fractional decayed weights still form a normalized distribution across orders 1 through 5.

User-observed words with non-initial uppercase letters (such as `LittleWork`, `SeptemberKit`, `ALS`, or `iPhone`) keep their highest-weight surface casing in completions, next words, and phrase continuations, while sentence-initial capitals and seed or dictionary words stay lowercase.

## Completions and Next Words

`createEngine()` trains the engine on the corpus and the dictionary. Known words are indexed into 1-character and 2-character lowercased prefix buckets sorted by frequency and then code units.

- `completions(prefix, limit)` without context returns the top prefix matches by frequency and code units.
- `completions(prefix, limit, context, spaceId)` scores prefix candidates by blending order-5 Kneser-Ney context probability with a smooth frequency prior.
- `suggestionsFor(engine, text, spaceId)` passes the preceding text (or `'<s>'` at sentence start) into `completions` for partial words, and passes the full text (keeping `'<s>'` and audio tags) into `nextWords` after a finished word, returning at most `MAX_SUGGESTIONS` (6) items with learned audio tags after words.

`applySuggestion()` replaces the partial word and adds a trailing space. A tag never replaces a word.

## Personal Phrase Stripes

`predictPhrases(draft, limit, options)` and `phraseSuggestionsFor(engine, draft, options)` return full draft-continuing strings grounded strictly in user-observed sentences and optional active-note lines (`extraHistory`), never in `SEED_CORPUS` or `DICTIONARY`:

1. A 1-word to 3-word mid-sentence suffix posting index matches trailing completed words (and aligns any trailing partial word) into observed sentences, preserving punctuation and audio tags and requiring at least two visible predicted words.
2. When slots remain, a width-4 confidence-gated personal Kneser-Ney beam rollout extends 2 to 6 words while step probability stays at least `0.24` and `'</s>'` does not win.

## Corpus and Dictionary

`dictionary.ts` holds the 5,000 most frequent words of spoken English. The list comes from OpenSubtitles 2018 word counts, under the MIT License. The dictionary feeds word frequency counts only, and never enters an n-gram model or phrase predictions.

To rebuild the dictionary, run this command from `packages/core`:

```sh
node scripts/build-dictionary.mjs
```

## Tests

Run the tests from the repository root:

```sh
pnpm --filter @september/core test
```

`savings.test.ts` holds floors for keystroke saving on unseen care requests, ordinary conversation, dictionary gain, and online personal adaptation.
