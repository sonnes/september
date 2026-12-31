---
title: Keyboard storage (macOS)
description: Where the macOS keyboard keeps its data. Preferences are in UserDefaults, secrets in the Keychain, documents in Markdown files, and the records that the keyboard keeps or learns in keyboard.sqlite.
package: keyboard
---

# Keyboard Storage (macOS)

The keyboard keeps each kind of data in the store that fits its owner and its
sensitivity. All the files are in
`~/Library/Application Support/September Keyboard/`, except the Write
documents.

## The Stores

| Kind | Store | Data |
|---|---|---|
| A preference that the user sets | `UserDefaults` | The switches of the predictions, the look, Talk Return, the clipboard history, the sentence history, the app panels, new private text in My Panel, the voice choice, and the places of the windows |
| A secret | Keychain | The ElevenLabs key (`com.september.keyboard`) and the text of each private button (`com.september.keyboard.private`) |
| A document of the user | Markdown files | The Write documents in `~/Documents/September/` |
| A definition that ships with the app | JSON in the bundle | Panels, accents, and context rules in `Sources/SeptemberKit/Resources/` |
| A record that the keyboard keeps or learns | `keyboard.sqlite` | The sentence history, the Said list of Talk mode, the clipboard history, the buttons of My Panel and their presses, and the presses of the shortcut suggestions |

## The Database

`KeyboardDatabase` opens `keyboard.sqlite` through the SQLite of macOS
(`import SQLite3`). The app has no third-party dependencies.

- Only the user can read the file and its `-wal` and `-shm` files (mode
  0600). The file gets mode 0600 before SQLite opens it, because SQLite gives
  the `-wal` and `-shm` files the mode of the database file.
- The journal mode is WAL, and foreign keys are on.
- `PRAGMA user_version` holds the schema version.
- `KeyboardDatabase.migrations` holds one SQL step for each version. Each step
  runs in one transaction with the new version number. A new table or column
  is a new step at the end. An old step never changes.
- If the file does not open or does not migrate, the keyboard moves it to
  `keyboard.broken.sqlite` and opens a new file. If no file opens, the
  database stays in memory.
- A `DatabaseValue` that holds text describes itself by its length only. A log
  or a test failure never prints the text.

`AppDelegate` opens one `KeyboardDatabase` at launch and gives it to each
store. Each store takes the database as a parameter. The snapshots and most
tests give the stores a database in memory (`":memory:"`).

`KeyboardDatabase.folder` is the folder of the keyboard files,
`~/Library/Application Support/September Keyboard/`. `KeyboardDatabase.defaultURL`
is `keyboard.sqlite` in this folder.

The Blood build of the keyboard (`apps/keyboard-blood/pkg/data`) has the same
schema, so each build opens a copy of the file of the other. A new step in
`KeyboardDatabase.migrations` also goes at the end of the steps in
`database.blood`. The Blood build uses its own folder,
`~/Library/Application Support/September Keyboard Blood/`.

The stores that own the database run on the main actor. A search reads one
index and returns in less than one millisecond.

## The JSON Files of Older Versions

Older versions of the keyboard kept the Said list in `talk-history.json`, the
clipboard history in `clipboard-history.json`, the presses of My Panel in
`my-panel-usage.json`, and the buttons of My Panel in `my-panel.json`.

At launch, `AppDelegate` calls `LegacyImport.run(database:folder:)` before it
makes the stores. `LegacyImport` is in the `Integration` folder, because it
reads the old files of several features. It lists each old file once, with
its decoder and the insert of its rows. For each file in the folder, it does these steps:

1. It decodes the file.
2. It inserts the rows in one transaction. A row that is already in the table
   stays as it is.
3. After the commit, it removes the file.

If a file does not decode, it moves to `<name>.broken.json`, and the table
gets no rows. If the transaction fails, the file stays, and the next launch
tries again. A second import of the same file changes nothing, because the
insert ignores the rows that are already in the table.

The import is not a step of `KeyboardDatabase.migrations`. The steps hold SQL
only, and they do not know the formats of the old files.

`LegacyImport.run` also removes `usage.json` and `learned.json` from the
folder. No part of the keyboard reads these files.

## The Sentence History

`SentenceHistory` owns the `sentence` and `sentence_context` tables.

```sql
CREATE TABLE sentence (
  id        INTEGER PRIMARY KEY,
  text      TEXT    NOT NULL,          -- as the user last wrote it
  key       TEXT    NOT NULL UNIQUE,   -- lowercased, one space between words
  uses      INTEGER NOT NULL DEFAULT 1,
  first_at  REAL    NOT NULL,          -- seconds since 1970
  last_at   REAL    NOT NULL
);
CREATE INDEX sentence_last_at ON sentence(last_at);

CREATE TABLE sentence_context (
  sentence_id INTEGER NOT NULL REFERENCES sentence(id) ON DELETE CASCADE,
  context     TEXT    NOT NULL,
  uses        INTEGER NOT NULL DEFAULT 1,
  last_at     REAL    NOT NULL,
  PRIMARY KEY (sentence_id, context)
);
CREATE INDEX sentence_context_lookup ON sentence_context(context, last_at DESC);
```

`record(_:context:counted:)` splits a text at each new line first. Then it
splits each line into sentences with `NLTokenizer`, because the tokenizer
joins two lines that have no end mark. Each sentence that holds a letter and
has 500 characters or fewer gets a row in `sentence` and an upsert in
`sentence_context` inside one transaction. The `context` value is `talk` in
Talk mode, the bundle identifier of the app in front in Type mode when known,
or an empty string when unknown. If the key of the sentence is already in
`sentence`, its row gets one more use and the new form of the text, and the
matching `(sentence_id, context)` row gets one more use. After each record,
`sentence` keeps the 10,000 rows with the newest `last_at`, and foreign key
cascade removes the `sentence_context` rows of pruned sentences.

The key is the normalized form of the sentence:

1. NFKC, then lowercase.
2. Straight quotes, and one ellipsis for three or more dots.
3. One space between words.
4. No quotes or brackets at the start. No end marks (`. ! ? …`), quotes, or
   brackets at the end.

So "I'm fine." and "i’m fine!" are one row. The row keeps the last form that
the user typed, with one space between words.

`counted` is a set of SHA-256 hashes (CryptoKit) of keys. A sentence adds a
use only when the hash of its key is not in the set. `PredictionEngine` keeps
one set for the focused field, in memory only. The set empties when the focus
moves and when the field becomes empty, as the Talk bar does after Speak. So
Return pressed five times in one email counts each sentence one time. The set
holds no text. A sentence that the user edits after a send is a new sentence,
and the old form keeps its use.

`matches(for:limit:)` takes the sentence that the user types at the end of the
text. The key of this sentence keeps its end and one space there, so
"I would " does not find "I wouldn't". The query is a range on the unique
index of `key`. The history ranks the rows by their uses, and each use loses
half its weight in 14 days. A sentence that the field already holds in full is
not a match.

`allSentences()` reads `sentence` and `sentence_context` in two indexed
queries and returns `StoredSentence` values with their per-context counts. At
launch, `PersonalLanguageModel` builds an in-memory order-5 Modified
Kneser-Ney word model, a 1-word to 3-word mid-sentence suffix index, and a
BM25 sentence index from these rows, with a 30-day half-life. It also seeds a
read-only spoken-English prior and non-private My Panel text buttons in memory
without writing them to `keyboard.sqlite`. Clipboard rows, password fields,
private text, and Write documents never enter `sentence`, `sentence_context`,
or `PersonalLanguageModel`.

An older row with a key of the old form gets no migration. It ages out with
the half-life, and the limit of 10,000 rows removes it.

The switch is in `UserDefaults`, key `history.sentences`, and it is on by
default. When the user turns it off or clears the history, `SentenceHistory`
deletes every row of `sentence` (cascading to `sentence_context`), and
`PersonalLanguageModel` wipes its personal vocabulary, n-grams, suffix
postings, and BM25 documents at once.

`PredictionEngine.submit(keepsSentences:)` is the only caller that records.
It sends the whole field in Type mode and the bar in Talk mode. See
[keyboard-session.md](keyboard-session.md).

## The Text Log

`TextLog` keeps dated texts in one table, for a maximum age and up to a
maximum count. The Said list and the clipboard history use it. The table has
the columns `id`, `text`, and one date column. A new row with the same unique
key replaces the old row. Each read removes the old rows and the rows after
the newest `limit` in SQL. Then it gives the rows that stay, newest first.
`TextLogEntry` is the type of one row. `SaidLine` and `ClipboardItem` are its
names in the two stores.

## The Said List

`SaidList` owns the `talk_line` table. Each row is one line that the user
spoke in Talk mode. A line can hold more than one sentence.

```sql
CREATE TABLE talk_line (
  id       TEXT PRIMARY KEY,           -- the UUID of SaidLine
  text     TEXT NOT NULL,
  said_at  REAL NOT NULL               -- seconds since 1970
);
CREATE INDEX talk_line_said_at ON talk_line(said_at);
```

The list keeps the lines of the last 30 days, and 1,000 lines at most. It
removes the other rows at launch and after each new line. `lines` holds the
rows in memory, newest first, so the views do not read the database.
`clear()` removes every row.

`talk_line` and `sentence` are separate tables. `talk_line` is a log of what
the user said, and when. `sentence` holds the sentences that the user uses,
and how often.

## The Clipboard History

`ClipboardHistory` owns the `clip` table. Each row is one text that the user
copied.

```sql
CREATE TABLE clip (
  id         TEXT PRIMARY KEY,         -- the UUID of ClipboardItem
  text       TEXT NOT NULL UNIQUE,
  copied_at  REAL NOT NULL             -- seconds since 1970
);
CREATE INDEX clip_copied_at ON clip(copied_at);
```

The history keeps the texts of the last 7 days, and 200 texts at most. It
removes the other rows at launch and after each new copy. A copy of a text
that is already in the table replaces its row, so the text gets a new ID and
moves to the newest place. `items` holds the rows in memory, newest first.

The switch is in `UserDefaults`, key `clipboardHistoryEnabled`, and it is on
by default. When the user turns it off, the history removes every row and
keeps no new copies.

## The Presses of My Panel

`UsageStore` owns the `button_use` table. Each row holds the presses of one
button of My Panel. My Panel ranks its buttons by these presses. The table
holds button IDs and weights, and no text that the user typed.

```sql
CREATE TABLE button_use (
  button_id   TEXT PRIMARY KEY,
  weight      REAL NOT NULL,           -- the weight at `updated_at`
  updated_at  REAL NOT NULL            -- seconds since 1970
) WITHOUT ROWID;
```

Each press counts 1, and a press loses half its weight in 14 days. A new
press adds 1 to the weight of the button at that time, and it replaces the
row. At launch, the store removes each row whose weight is now less than
0.01. The store holds the rows in memory, so the views do not read the
database.

The old file `my-panel-usage.json` kept the counts under the key
`my-panel`, with dates in seconds since 2001. The import changes the dates to
seconds since 1970.

## The Presses of the Shortcut Suggestions

`UsageStore` also owns the `shortcut_use` table. Each row holds the presses
of one shortcut suggestion in one app. The ID is the bundle ID of the app and
the keys of the shortcut, such as `com.apple.Notes command+l`. The table holds
no menu names and no text that the user typed.

```sql
CREATE TABLE shortcut_use (
  shortcut_id  TEXT PRIMARY KEY,
  weight       REAL NOT NULL,          -- the weight at `updated_at`
  updated_at   REAL NOT NULL           -- seconds since 1970
) WITHOUT ROWID;
```

The weights decay as the presses of My Panel do. The suggestions show the
most pressed shortcuts first, and a tie keeps the menu bar order.

## The Buttons of My Panel

`UserPanelStore` owns the `user_button` table. Each row is one button of My
Panel.

```sql
CREATE TABLE user_button (
  id        TEXT PRIMARY KEY,
  position  INTEGER NOT NULL UNIQUE,   -- the order of the settings
  name      TEXT NOT NULL,
  action    TEXT NOT NULL              -- the JSON of PanelAction
);
```

The store reads the rows in the order of `position`. A new button gets the
position after the last row. When the user removes a button, the other rows
keep their positions, so the positions can have gaps. My Panel ranks the
buttons by their presses, and a tie keeps the order of `position`.

A private text button has the action `{"type": "privateText"}`. Its text is
in the Keychain, under the ID of the button, and never in the table. The
switch "Make new text private" is in `UserDefaults`, key
`myPanel.makeNewTextPrivate`, and it is on by default.

The store keeps the buttons in memory, so the views do not read the
database. Each change writes the table first and then changes `buttons`. If
the write fails, the method throws and the panel stays as it was.

The import of `my-panel.json` writes the buttons in the order of the file,
and it sets the switch from the file. A button whose ID or position is
already in the table stays as it is.

The store throws if a row of the table does not decode. My Panel then shows
an error, and the table stays as it is. The error message has one fixed text
for each kind of error, because the text of a decoding error can quote a
row.

## The Records Tab

The Records tab of the Debug panel shows the database. `RecordBrowser` reads
each table of the schema and its count of rows, in the order that the
migrations made the tables. It runs only `SELECT` statements, so the tab
changes nothing.

The tab shows the first 100 rows of the picked table. A table with a time
column (`*_at`) shows the newest rows first, by its last time column. A table
with a `position` column shows the rows in position order. A time shows as an
age, such as "2 min" or "3 d".

The rows hold private text, such as sentences and copied text. The tab shows
this text on screen only. It never logs or prints it.
