---
title: Voice expression
description: The sound card of the space rail and of the Voice page sets the ElevenLabs model, the audio tags, and the speed, and three presets and Custom set the stability and similarity.
package: core, app-ui, desktop, web
---

# Voice expression

The sound card shows in the Voice tab of the space rail and in the Sound
section of `/voice`. In the rail it starts with a Change voice key that opens
`/voice`. It shows Speed for every voice except Dialogue. An ElevenLabs or
Dialogue voice also shows Voice model and Expression when ElevenLabs is
connected.

Who speaks offers two choices: the system voice and ElevenLabs. The Dialogue
voice is ElevenLabs with the Expressive audio tags switch on. The switch shows
for a connected ElevenLabs voice. It writes `provider: "dialogue"` when on and
`provider: "elevenlabs"` when off (`withAudioTags`), so a saved Dialogue
voice reads as ElevenLabs with the switch on (`speakerOf`, `hasAudioTags`).
A choice of ElevenLabs keeps the switch (`providerFor`).

Each slider has a minus key and a plus key beside it. A key moves the value
one step of 0.05 and is marked `aria-disabled` at its end. The value beside the
label is an `output` with `aria-live="polite"`, so a screen reader says each
change. For an ElevenLabs voice, the Voice model list holds
Flash v2.5, Multilingual v2, and Eleven v3. Expression holds Steady,
Natural, Expressive, and Custom.

A preset writes the stability and the similarity into the `speech` setting. It
keeps the model. On Eleven v3, each preset takes one of the three stability
modes of Eleven v3:

| Preset | Stability | Stability on Eleven v3 | Similarity |
| --- | --- | --- | --- |
| Steady | 0.75 | 1.0 (Robust) | 0.75 |
| Natural | 0.5 | 0.5 (Natural) | 0.75 |
| Expressive | 0.35 | 0.0 (Creative) | 0.75 |

The values follow the ElevenLabs guide. Stability from 0.30 to 0.50 gives
dynamic speech. Stability from 0.60 to 0.85 gives consistent speech. The
default similarity is 0.75.

If a preset is on and the user picks a new model, the tab writes the values of
that preset for the new model. Thus the preset stays on.

Custom shows Steadiness and Likeness. Eleven v3 has no similarity setting, so
Likeness does not show for it. Eleven v3 takes three stability modes: Robust
(1.0), Natural (0.5), and Creative (0.0). If Custom is on and the user picks
Eleven v3, the tab snaps the stability to the nearest mode.

`expressionOf` in `packages/core/rules/voice.ts` reads a saved sound for its
model. If the sound matches no preset, the tab opens in Custom.

The Dialogue voice has two models: Eleven v3 and Eleven v3 Conversational. Its
tab shows Voice model with these two models, and Steady, Natural, and
Expressive, which are the three stability modes of Eleven v3. Speed and Custom
do not show, so the speed stays at 1.0x while the audio tags are on. The model goes in `dialogueModelId`. The Dialogue endpoint has no speed field. The
saved `modelId` stays, so a return to the ElevenLabs service finds the model
that the user chose.

## Deprecated Models

ElevenLabs replaced `eleven_turbo_v2_5` with `eleven_flash_v2_5`. The default
model is `eleven_flash_v2_5`. `voiceModelFrom` reads a saved Turbo model as its
Flash replacement, so an older `speech` setting needs no migration step.
