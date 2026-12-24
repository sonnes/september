# Changelog

## 0.11.0

### Predictions

- A personal language model learns from the sentences you send, and predicts the next word, a phrase, and a prompt. Turning the history off wipes the model.
- Word suggestions follow the Apple Accessibility Keyboard. Digits count as parts of words, so a pick such as `5pm` replaces the `5`, and the casing updates live with Shift and Caps Lock.

### Typing

- Automatic Shift latches only after you type a space after the end of a sentence, or after an automatic punctuation space. It no longer latches when you enter a field.
- Automatic spaces stay before a digit after a word or after punctuation, and are left out in numbers, times, emails, and web addresses.
- Modifier keys match the faces of the Accessibility Keyboard, and Shift updates the digit keys.
- With the shortcut bar open, Shift, Control, Option, and Command filter the shortcuts.

### Fixes

- The text near the caret is read correctly in Chromium, Electron, and WebKit editors with inline chips.

## 0.10.1

### Write

- The controls of Present always show in a bar below the slide, and never cover it. Play and Next have labels, and the place (`1 / 3`) is at the left of the bar.
- Present makes no narration on its own. It opens paused, and speaks only after Play. A beat fetches its audio only when it plays, and only Prepare Audio fetches ahead.
- Step is the default pace. Play speaks the beats of one slide, and then stops. Next and Previous stop the speech and move with no sound. Auto still plays on across slides.

## 0.10.0

### Write

- Present turns the active paper into slides in the manner of iA Presenter, spoken in your voice. A rule (`---`) starts a slide, and headings, lists, quotes, tables, and code show on it. Each flush-left paragraph is a beat of voiceover that the audience does not see. A `//` line is a note to yourself.
- Present opens one clean 16:9 window above the keyboard. A bar of controls fades in only with the pointer on the window, and stays in reach of Switch Control and Voice Control. Subtitles with the spoken word highlighted are optional.
- While Present runs, My Panel shows the Present keys, and the input bar shows the line that speaks.
- Audio tags such as `[warmly]`, `[chuckles]`, and `[pause 1s]` direct Eleven v3. On the paper they show as pills, and `[` lists them. Other voices skip the tags.
- A voice mark in the margin of a spoken paragraph, or Option-Return in it, speaks that beat.
- The Write panel has Voice Tag, Slide Break, and Present.

### Speech

- ElevenLabs audio of Present is cached on disk by the text and the voice settings, so a second run plays at once. Present prepares the next 2 beats while one speaks, and Prepare Audio fetches all of them. If ElevenLabs fails, the system voice speaks the beat.

## 0.9.0

### Write

- The Write paper has a native Markdown editor in place of the web editor. The text stays plain Markdown, so every file opens and saves as it is, and the editor styles it as you type: a serif body, sans-serif headings, and the marks of headings, lists, tasks, and quotes in the left margin.
- A click on a checkbox checks a task. Return continues a list, Tab and Shift-Tab move a list item, and `[ ] ` makes a task.
- Command-D turns on Focus mode, which dims all but the sentence at the caret. The Write panel has Focus in place of Blocks, and To-Do types `- [ ] `.
- Command-F finds in the document. The input bar shows the query, and a word completion goes into the Find field.
- `[[` shows the titles of your documents. Command-click or Command-Return opens a link.
- A paste of rich text becomes Markdown, and a paste of a web address over a selection makes a link.
- A picked word completion replaces the typed word on the paper in one edit.
- More than one document can be open, each on its own paper with its own undo and save. New Document, a `[[` link, and a card of the desk open a new paper in the next place of a cascade, and the open papers stay. A document that is open already brings its paper to the front.
- Command-\` and Next Paper on the Write panel go to the next open paper, and Shift-Command-\` to the previous one. The input bar follows the active paper.
- Each paper has its tools in a header at its top: New, Documents, Share, and Close. A pill such as `1 / 2` shows the place of the paper and goes to the next paper. A paper that is not active keeps Close and the pill, and its text dims.
- Share makes 4:5 images of 1080 by 1350 pixels of the paper, one for each page, and opens a panel with WhatsApp, Telegram, and Signal when they are installed, Messages, Mail, AirDrop, Copy Image, Show in Finder, and More. Up, Down, Return, and Esc work in the panel.
- Papers rise into place as they open, settle up when they take the focus, and drop and fade when they close. With Reduce Motion on, nothing moves.
- A drag at the top of a paper moves it, and the window buttons of the Text keypad place the active paper. A moved paper grows in its new place.
- A drag of the edges and the corners of a paper resizes it, with the resize pointers of macOS. A side edge changes the width, and the paper still grows with its text. A top or bottom edge, a corner, or a window button that changes the height keeps the paper at that size, and the text scrolls inside it.

### Speech

- Settings, Speech chooses the sound output of the keyboard. System Default follows macOS. Another sound output moves only the keyboard's speech and voice previews, and falls back to the system default when unplugged.

## 0.8.0

### Suggestions

- The sentence suggestions show in two columns. The left column holds up to 3 sentences that you said before, in green with ↺. The right column holds up to 3 sentences from Apple Intelligence, in indigo with ✦.
- A suggestion stays in its place while it still continues your text, so a row does not move under the pointer.
- Apple Intelligence gets a request only at the end of a word: after a space, a punctuation mark, or a new line.
- The history keeps each sentence of the field. "I'm fine." and "i’m fine!" are one sentence, and Return pressed more than one time in one field counts a sentence one time.
- Clear Sentence History also removes the history rows that show.

### Phrases

- The Phrases panel also floats in Type mode, at the far left. A press speaks the phrase, and the text of the field does not change.

### Key size

- Settings, Look has a key size of 48, 64, or 88 points. The whole keyboard grows, and it never grows wider than the screen.
- At 88 points the number row, the function row, and the panels fold away, and Delete moves to the end of the QWERTY row.


### Input method

- The keyboard is also an input method, as the Apple Accessibility Keyboard is. It installs itself in ~/Library/Input Methods. To allow it, press Turn On… in Settings, Typing.
- Where an app supports input methods, a picked word goes in with one edit, and the input bar reads the field through the input method.

### Word row

- The word row shows corrections and emoji, as the QuickType bar does. A correction has an accent border. A press on a correction or an emoji replaces the typed word.
- The words use the whole paragraph around the caret, and the language of the keyboard layout.

### Keys

- Typing aids, as on the Apple Accessibility Keyboard: a capital at the start of a sentence, a space after punctuation that goes away before the next mark, and smart quotes. Each has a switch in Settings, Typing.
- Sticky repeat: when it is on in Settings, Typing, a tap on Delete, an arrow, or another key that repeats keeps it repeating. The next tap stops it.
- The keys reach the app as from the Apple Accessibility Keyboard: an arrow and a navigation key have the Fn flag, a held key sends repeats, and an emoji goes out in one piece.

## 0.7.0

### Write

- The Write paper uses the Markdown editor of Hubble.md, the editor of Piper.
- The body text is serif, the headings are sans-serif, and the text column is about 70 characters wide. The colours follow the keyboard in light and dark.
- Slash commands, find, tables, and code blocks with highlighting come from Hubble.md.
- A paste keeps its formatting as Hubble.md reads it.
- A document that the editor cannot keep as formatted text, such as one with raw HTML, opens as Markdown source.

## 0.6.0

### Keys

- The keys use the 75% layout of a Keychron K2. Each row is 16 units wide, and the key edges line up from row to row.
- New keys: the arrows, Home, End, Page Up, Page Down, and Forward Delete.
- A Screenshot key presses Shift-Command-4.
- A Lock Screen key locks the Mac. It acts when the button goes up, so a slide off the key cancels the press.
- The fn key moved to the right of the space bar. The right Option key is gone, and a right Control key is new.

### Debug Panel

- The Debug panel reads the accessibility tree of the app in front only while the Tree tab shows. Before, it read the tree every 2 seconds on each tab. The keyboard and the app in front now use less CPU.
- A new prediction redraws only the Context tab, not the whole panel.

## 0.5.0

### Write

- A rail of round buttons stands at the left of the Write paper: New, Documents, Share, and Close.
- Share saves the document and opens the share picker of macOS with its Markdown file.
- A paste keeps the formatting of the copied text. Bold, italic, strikethrough, code, links, headings, and lists from a browser, Mail, Notes, or Word become Markdown.
- A paste of Markdown text gives its blocks, so `# Title` becomes a heading.
- Text that a code editor copies pastes as its plain source.
- One undo removes a whole paste. Paste as Plain Text inserts the text with no conversion.

### Debug Panel

- The accessibility tree viewer is now the Debug panel, with the tabs Context, Records, and Tree. The menu bar item is **Debug Panel**.
- Context shows the last prediction context, the instructions and the prompt that went to the model, the sentences, the dropped answers, the time of the answer, and the word completions.
- Records shows the tables of `keyboard.sqlite` and their rows. It changes nothing.

## 0.4.0

### Modifier Keys

- A tapped modifier goes down at macOS at once. A click or a key on the hardware keyboard gets it too.
- A key from another source, or a click outside the keyboard, uses up a latched modifier.
- The keys show the case and the state of each modifier.
- A modifier that the hardware keyboard or Sticky Keys holds lights its key, and each key of the keyboard carries it.
- The shortcut suggestions no longer need Input Monitoring. The Input Monitoring section of Settings is gone.

### Function Keys

- The F-row sends the media keys of an Apple keyboard. With the fn key of the keyboard latched, an F-row key sends its F-key.
- F3 opens Mission Control.
- F4 opens Spotlight. F5 starts Dictation in the app in front. F6 runs the shortcut Toggle Do Not Disturb.

### Panels

- A held arrow, Delete, or Space on a panel repeats. Shift, Option, and fn repeat too. A chord with Command or Control acts once.
- Scroll Up and Scroll Down on the System keypad replace Page Up and Page Down. They scroll the place where the pointer rested. A held button keeps the scroll going.
- A panel button sends only its own shortcut. A latched modifier does not add to it, and the press uses up the latch.
- My Panel and Phrases use the look of the keypad buttons.
- A button name shows on hover only when the button shows keys.

### Shortcut Suggestions

- The shortcuts that you press most in an app show first. The order stays the same while the app is in front.

### Predictions

- The predictions show at full strength while new ones load.

### Write

- The errors of Write also show on the desk. An error clears when a document opens.
- A switch between the paper and the desk keeps the state of Write.

### Private Text

- If the keyboard cannot read a private text, it beeps.

## 0.3.1

### Shortcut Suggestions

- The shortcuts of the app in front show in the place of the input bar. In 0.3.0, the place of the bar stayed empty, because the keyboard did not read the menu bar of the app.

### Panels

- The name of a panel button shows above the button. In 0.3.0, the name covered the top half of the button.

## 0.3.0

### Predictions

- The sentence predictions show only after you type in a field. The word row does not wait.
- The sentence history keeps the sentences that you send with Return on the keys, or with Speak in Talk mode. While you type, up to two sentences from the history that start with your text show above the predictions of Apple Intelligence.
- History rows also show when Apple Intelligence is not available.
- The history ranks a sentence by its uses, and it keeps 10,000 sentences at most. It keeps nothing from a password field, from private text, or from the Write window. The Predictions page of Settings turns the history off and clears it.

### Shortcut Suggestions

- In Type mode, when no text field has focus, the shortcuts of the app in front show in the place of the input bar. The shortcuts come from the menu bar of the app. A press presses the shortcut in the app.
- When Command or Control is on, only the shortcuts with that modifier show. A latched modifier ends after the press.
- If you hold Command or Control on the hardware keyboard for 0.4 seconds, the shortcuts also show. This needs Input Monitoring. The Predictions page of Settings asks for it.
- Each button shows only its keys. The name of the shortcut shows on hover.
- This version removes the app panel, because the shortcut suggestions replace it. The window is now My Panel. It shows your own buttons, and a Write tab while Write is in front.

### Storage

- The sentence history, the Said list, the clipboard history, and the buttons of My Panel are in one database: `~/Library/Application Support/September Keyboard/keyboard.sqlite`.
- At the first launch after the update, the keyboard moves the Said list, the clipboard history, and My Panel from the old JSON files into the database. Then it removes the files. A file that does not decode moves to `<name>.broken.json`.
- If `my-panel.json` does not decode, it stays in place, and My Panel shows an error. Your buttons are not lost.
- Only you can read the database file and its `-wal` and `-shm` files.
- The keyboard removes `usage.json` and `learned.json`. The old app panel wrote these files.

## 0.2.0

### Clipboard

- Cut, Copy, and Paste sit at the left of the input bar. In Talk mode, they act on the Talk bar.
- History shows the texts that you copied, in the place of the sentence predictions. A press pastes a text into the app in front.
- The history keeps each text for 7 days, and 200 texts at most. It keeps nothing from a password field, a field with private text, or a password manager. The Clipboard page of Settings turns the history off and clears it.

### Write

- Write opens a sheet of paper above the keyboard. The editor hides the Markdown marks and shows headings, lists, to-do items, and bold text.
- The paper grows up one line at a time as you type, as paper comes out of a typewriter. If Reduce Motion is on, nothing moves.
- Each document saves itself in `~/Documents/September` as you type. Command-N starts a new document, and a `[[` link opens the document with that title.
- Command-O opens the desk, where your documents stand as paper cards. Find a document, or rename, duplicate, or move a document to the Trash. Undo shows for 8 seconds after you move a document to the Trash.

### Panels

- If Rectangle is installed, the Rectangle keypad moves the window in front to a half, a third, two thirds, or a corner of the screen. Each button shows the part of the screen that the window fills.
- The Edit keypad is now part of the System keypad.

## 0.1.0

The first public release of September Keyboard. It is a floating keyboard for people with ALS, MND, or other speech and motor difficulties. It types into the app in front, and it can speak for you.

### Typing

- The keys type into any app. They work with a mouse, a trackpad, a head pointer, Dwell, Switch Control, and Voice Control.
- A held key obeys the key repeat and Slow Keys settings of macOS. Hold a letter to get its accents.
- The input bar shows the text of the field that you type into. It shows nothing for a password field.

### Predictions

- A row of words above the keys completes the current word, or gives the next word. The words come from macOS, and macOS learns from the words that you pick.
- Three sentence predictions continue what you typed. They use Apple Intelligence, on macOS 26 or later with Apple Intelligence on.
- If you allow it in Settings, the sentence predictions also use the text near the field, such as the last messages of a chat. This setting is off by default.

### Shortcut panels

- The Edit, Text, and System keypads float beside the keys. The Text keypad has arrow keys in the layout of a Mac keyboard.
- The app panel shows shortcuts for the app in front. It learns the shortcuts that you use and puts them first.
- My Panel holds your own buttons. You can import the panels of the macOS Accessibility Keyboard.
- Drag a panel by its grip to move it. Arrange puts the panels back beside the keys.

### Talk and Write

- Talk mode is for a conversation. The keys type into the input bar, and Speak reads it aloud with a macOS voice, your Personal Voice, or an ElevenLabs voice.
- The Said list keeps what you said for 30 days. You can clear it in Settings.
- The Write window is a Markdown editor for longer text. It saves each document in `~/Documents/September`, and Speak reads the document aloud.

### Requirements

- macOS 14 or later. Sentence predictions need macOS 26 or later.
- Accessibility access, so that the keys can type into other apps. The app shows a banner until you allow it.
- Input Monitoring is optional. With it, the app panel also learns the shortcuts that you press on a hardware keyboard.
