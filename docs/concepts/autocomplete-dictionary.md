---
title: The autocomplete dictionary
description: The engine combines 5,000 spoken English words with an order-5 Modified Kneser-Ney language model and personal mid-sentence phrase prediction.
package: core, desktop, web
---

# The autocomplete dictionary

The word engine starts with two kinds of material, and they do different work.

`corpus.ts` holds example sentences. These teach the base order-5 interpolated
Modified Kneser-Ney n-gram model which word comes after which, so that `can you`
offers `help` and phrase-locked words do not crowd out versatile continuations
in new contexts.

`dictionary.ts` holds the 5,000 most frequent words of spoken English, in order
of frequency. These give the 1-character and 2-character prefix index its
breadth, so that a part-written word always has candidates.

## Why both are necessary

The sentences alone cover 146 of the 300 commonest words in English. Before the
list arrived, 22% of the words in everyday speech were unknown to the app.
`nurse`, `bed`, `sorry`, `yes`, `no`, `sleep`, and `cold` all gave nothing.

When a user types a partial word inside a sentence, `suggestionsFor` passes the
preceding draft text into `completions`, which combines blended order-5
Kneser-Ney context probability across the base, user, and space models with a
smooth frequency prior from the dictionary and user word counts.

Measured on 30 care requests that the engine never saw:

| Material | Keystrokes saved |
| --- | --- |
| Sentences only | 38.5% |
| Word list only | 42.0% |
| Both | 48.6% |

`packages/core/autocomplete/savings.test.ts` holds floors under these numbers
and verifies online personal adaptation across repeated conversations. A change
that lowers the saving fails the build.

## Personal history and mid-sentence phrases

Messages that the user sends train the personal and per-space n-gram models
through `observe(text, spaceId, { createdAt })`, decaying older messages with a
30-day half-life while preserving preferred surface casing for user words with
non-initial capitals such as `LittleWork`, `ALS`, or `iPhone`.

For multi-word history stripes in Talk and Notes, `phraseSuggestionsFor` reads
only user-observed messages and active-note lines, never `corpus.ts` or
`dictionary.ts`. It matches trailing 1-word to 3-word draft suffixes into a
mid-sentence suffix posting index (preserving punctuation and audio tags) and
fills remaining slots with a confidence-gated personal Kneser-Ney beam rollout
of 2 to 6 words.

## Where the words come from

The source is the OpenSubtitles 2018 word counts of hermitdave, under the MIT
license. Subtitles record speech, and speech is what a September user writes.

Register decides the ranking, and the ranking decides which word reaches a
tile. A list built from web text ranks `sorry` at 2263 and `tired` at 5678. The
speech list ranks them at 120 and 727.

The list stops at 5,000 words. At 10,000 and at 20,000 the saving does not go
up, and the file becomes larger.

## How the engine holds them

`new Autocomplete(corpus, dictionary)` puts the words in the word counts that
give completions. The words never go into an n-gram model or personal phrase
index, because a flat word list holds no real pairs of words. A false pair
would push a wrong word to the top of a row.

Weight falls as the square root of the rank. This is near the shape of word
frequency in English, and it keeps the counts small enough that the words of
the user can still catch up.

## Words that the list does not hold

The script removes slurs and strong obscenity. A user of September points with
less accuracy than a user of a mouse, and a wrong tap speaks the word aloud.
Mild words such as `damn` and `hell` stay, because they are ordinary speech.

This blocks the list, not the user. The user layer still learns every word that
the user writes, so nobody loses their own vocabulary.

## Rebuild the list

Run `node scripts/build-dictionary.mjs` from `packages/core`. The script writes
`packages/core/autocomplete/dictionary.ts`, which both apps use.
