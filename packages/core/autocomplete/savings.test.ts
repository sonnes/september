/**
 * How many keystrokes the word tiles save on speech the engine never saw.
 *
 * Fewer keystrokes to a full sentence is the reason September exists, so this
 * test holds a floor. A change to the corpus or the dictionary that lowers the
 * saving fails. No line below comes from `corpus.ts`.
 */
import { describe, expect, it } from "vitest";

import { Autocomplete } from "./autocomplete.ts";
import { SEED_CORPUS } from "./corpus.ts";
import { MAX_SUGGESTIONS, createEngine, suggestionsFor } from "./index.ts";

const CARE = [
  "can you please raise the bed a little",
  "my throat is dry could i have a sip of water",
  "please turn me onto my left side",
  "i am too warm can you take off the blanket",
  "the mask is hurting my nose",
  "please suction me",
  "i would like to sit up for a while",
  "call my wife and tell her i am fine",
  "when is the doctor coming to see me",
  "i did not sleep well last night",
  "please put on the television",
  "can you turn down the lights",
  "my glasses have slipped please fix them",
  "i love you very much",
  "thank you for looking after me",
  "i am not in any pain right now",
  "please scratch my right cheek",
  "tell the nurse i need the bathroom",
  "i want to go outside for some fresh air",
  "please read me the letter that came today",
  "i am feeling low today",
  "can we listen to some music",
  "my feet are cold please cover them",
  "please move the chair closer so i can see you",
  "i need my medicine now",
  "the pillow is too flat",
  "please stay with me for a few minutes",
  "i am ready to go to bed",
  "who is coming to visit tomorrow",
  "i cannot hear you very well",
];

const SOCIAL = [
  "it was lovely to see you yesterday",
  "are the kids coming over this weekend",
  "i watched a good film last night",
  "tell your mother i was asking after her",
  "the garden looks nice from here",
  "i had a bad night but i am better now",
  "what did the doctor say about your knee",
  "i miss going out for a walk",
  "put the football on if it is still playing",
  "i am glad you came to see me today",
];

/**
 * The fraction of characters that the tiles save.
 *
 * The reader types the sentence one character at a time. Before each
 * character, the reader looks at the tiles. If a tile holds the word that
 * comes next, the reader takes it for one keystroke and goes on.
 */
function savingRate(engine: Autocomplete, sentences: string[]): number {
  let pressed = 0;
  let characters = 0;

  for (const sentence of sentences) {
    let written = "";
    let at = 0;
    characters += sentence.length;

    while (at < sentence.length) {
      const started =
        written === "" || /\s$/.test(written)
          ? ""
          : (written.match(/\S+$/)?.[0] ?? "");
      const wanted = (sentence.slice(at - started.length).match(/^\S+/) ?? [
        "",
      ])[0];
      const tile = suggestionsFor(engine, written)
        .slice(0, MAX_SUGGESTIONS)
        .find(
          (word) =>
            word.toLowerCase() === wanted.toLowerCase() &&
            wanted.length > started.length,
        );

      if (tile) {
        pressed += 1;
        at += wanted.length - started.length;
        written =
          written.slice(0, written.length - started.length) + wanted + " ";
        if (sentence[at] === " ") at += 1;
        continue;
      }

      written += sentence[at];
      pressed += 1;
      at += 1;
    }
  }

  return 1 - pressed / characters;
}

/** Measured on 2026-12-23: care 0.486, social 0.506. Raise a floor when a change raises the measurement. */
const FLOOR = { care: 0.46, social: 0.48 };

describe("keystroke saving", () => {
  it("saves keystrokes on a care request", () => {
    expect(savingRate(createEngine(), CARE)).toBeGreaterThanOrEqual(FLOOR.care);
  });

  it("saves keystrokes on ordinary conversation", () => {
    expect(savingRate(createEngine(), SOCIAL)).toBeGreaterThanOrEqual(FLOOR.social);
  });

  it("gains at least 8 points from the dictionary", () => {
    const before = savingRate(new Autocomplete(SEED_CORPUS), CARE);
    const after = savingRate(createEngine(), CARE);

    expect(after - before).toBeGreaterThanOrEqual(0.08);
  });

  it("adapts online across repeated personal domain turns", () => {
    const turns = [
      "please check the LittleWork deploy status on littleplay",
      "can you adjust my BiPAP mask strap a little",
      "when ready, merge the SeptemberKit branch and clean up",
      "could you check the LittleWork logs on littleplay",
      "please adjust my BiPAP mask strap again",
      "once green, merge the SeptemberKit branch and clean up",
    ];
    const staticRate = savingRate(createEngine(), turns);

    const online = createEngine();
    let pressed = 0;
    let characters = 0;
    for (const turn of turns) {
      const rate = savingRate(online, [turn]);
      characters += turn.length;
      pressed += Math.round((1 - rate) * turn.length);
      online.observe(turn, "personal");
    }
    const onlineRate = 1 - pressed / characters;

    expect(onlineRate - staticRate).toBeGreaterThanOrEqual(0.12);
  });
});
