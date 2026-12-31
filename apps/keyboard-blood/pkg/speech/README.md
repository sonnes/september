# speech

This package decides which voice speaks a text, and holds the voice settings. It calls macOS only through the services of `mac`, so its tests make no sound and no network request.

| File | Holds |
|---|---|
| `speaker.blood` | `Speaker`: speaks with ElevenLabs or a macOS voice, follows the words, and plays the samples of the Voice page |
| `account.blood` | `Account`: the ElevenLabs key, credits, and voices, and the credits text |
| `settings.blood` | `VoiceSettings` and its JSON, the models, the Expression presets, the voice list, and the sound output rules |
| `audio_tags.blood` | The audio tags of Eleven v3, the pause tags, and the presets that Write offers |

## Events

No call waits. `Speaker` and `Account` are plain state. A call starts a sound or a request, and macOS answers with an event. Give each event of `mac.Events.take()` to both:

```blood
for event in mac.Events.take() {
    if model.account.handle(event) || model.speaker.handle(event) { continue }
    // The other events of the app.
}
```

`handle` is false for an event that belongs to something else. It is also false for a late event of an old speech or an old request, which changes nothing.

## Rules

- If ElevenLabs fails, the macOS voice speaks the same text, and `speaker.error` says why.
- A text with a direction such as `[laughs]` speaks with Eleven v3 on ElevenLabs. Every other voice gets the text without its tags. No voice gets a pause tag.
- The word in `speaker.state` is always a range of the text of the user, not of the text that the voice got.
- Never log or print a text, a key, or a request. The types that hold them have no `Show`.
- The key goes in the Keychain item `app.september.keyboard.blood`. The package reads the key of the September desktop app only in `use_september_key`, after the user asks.
