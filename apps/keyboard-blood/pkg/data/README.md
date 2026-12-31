# data

What the keyboard keeps and learns, and the suggestions that it gives. It is a
port of the `Storage`, `Clipboard`, `Predictions`, and `Settings` folders of
`apps/keyboard/Sources/SeptemberKit`. It makes no call to macOS.

| File | Holds |
|---|---|
| `database.blood` | `Database`: the SQLite file, its schema, and its migrations |
| `sentence_history.blood` | `SentenceHistory`: the sentences that the user sent |
| `text_log.blood`, `said_list.blood`, `clipboard.blood` | The dated texts: `SaidList`, `ClipboardHistory`, and `ClipboardWatcher` |
| `usage.blood` | `UsageStore`: the ranks of the buttons and the shortcuts |
| `records.blood` | The read-only rows of the Records tab |
| `settings.blood` | `Settings`: one JSON file |
| `context.blood`, `stripe.blood`, `prompt.blood` | The text at the caret, the row of a prediction, and the prompt for Apple Intelligence |
| `words.blood`, `word_row.blood` | The words of the spell checker, their order, and the words that fit the row |
| `model.blood`, `ngram.blood`, `vocabulary.blood`, `seed.blood`, `word_merge.blood` | `PersonalModel`: the next words, the phrases, and the sentences for the prompt |
| `engine.blood`, `trace.blood` | `Engine`: the state machine that joins all of these |
| `services.blood` | The services that the app gives: `SentenceSplitter`, `SpellChecker`, and `SentenceModel` |
| `nfkc_data.blood`, `punctuation_data.blood` | Generated Unicode 16 tables |

## Rules

- `Database` is linear. The app opens it one time, gives it to each call as
  `mut db`, and closes it with `Database.close(move db)`.
- Time comes in as `now`, in seconds since 1970. No function reads a clock.
- A migration is one step at the end of the list. An old step never changes.
  The Swift app has the same steps.
- No type shows the text of the user. `Show` gives counts.

## The Engine

1. The app calls `Engine.update` on each change of the input bar. The engine
   sets `words`, `history_rows`, `model_rows`, and `notice`, and it asks
   `SpellChecker.find_words`.
2. The app gives the candidates to `Engine.words_found`, with the ID of the
   request.
3. The app sets a timer for `Engine.due`, then calls `Engine.tick`. The engine
   asks `SentenceModel.ask`.
4. The app gives the answers to `Engine.sentences_found`, with the ID of the
   request, or `.None` when the request failed.
5. Return and Speak call `Engine.submit`. A focus move calls
   `Engine.focus_moved`.

The engine drops an answer with an old ID.

## Checks

```sh
blood check
blood lint
blood test
blood bench
```

`replay_tests.blood` replays made-up sentences and checks that the predictions
save at least 35 % of the presses.
