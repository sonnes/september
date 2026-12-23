import { describe, expect, it } from "vitest";

import { Autocomplete } from "./autocomplete.ts";
import { NgramModel } from "./ngram-model.ts";

const CORPUS =
  "the cat sat on the mat. the dog ran in the park. the cat sat on the couch. " +
  "i will be there soon. i will be back. i love you. i love machine learning. " +
  "machine learning is cool. machine learning is hard. machine learning is fun.";

describe("Autocomplete completions", () => {
  it("offers the known words that start with the prefix, in any letter case", () => {
    const engine = new Autocomplete(CORPUS);

    expect(engine.completions("Mach", 10)).toEqual(["machine"]);
    expect(engine.completions("", 10)).toEqual([]);
  });

  it("offers a word as soon as the user writes it", () => {
    const engine = new Autocomplete(CORPUS);
    engine.observe("a brand new word oomph.");

    expect(engine.completions("oom", 10)).toContain("oomph");
  });

  it("ranks dictionary words in the order of the list", () => {
    const engine = new Autocomplete("nothing here.", ["banana", "band", "bandage"]);

    expect(engine.completions("ban", 3)).toEqual(["banana", "band", "bandage"]);
  });

  it("breaks a tie of counts by the code units of the words", () => {
    const engine = new Autocomplete("");
    engine.observe("zéa zf");

    expect(engine.completions("z", 10)).toEqual(["zf", "zéa"]);
  });

  it("ranks again after the user writes, between two completions", () => {
    const engine = new Autocomplete("");
    engine.observe("pear plum plum");
    expect(engine.completions("p", 10)).toEqual(["plum", "pear"]);

    engine.observe("pear pear");
    expect(engine.completions("p", 10)).toEqual(["pear", "plum"]);
    expect(engine.completions("pe", 1)).toEqual(["pear"]);
  });
});

describe("Autocomplete next words", () => {
  it("prefers the word that follows the longest known context", () => {
    const engine = new Autocomplete(
      "the cat sat. the cat sat. the cat sat. the cat ran. a cat ran. a cat ran. a cat ran. a cat ran.",
    );

    expect(engine.nextWords("the cat", 2)).toEqual(["sat", "ran"]);
  });

  it("backs off to shorter context when the full context is new", () => {
    const engine = new Autocomplete("the cat sat.");

    expect(engine.nextWords("a big fat cat", 1)).toEqual(["sat"]);
  });

  it("never offers a sentence mark", () => {
    const engine = new Autocomplete("hi. hi. hi.");

    expect(engine.nextWords("hi", 5)).not.toContain("</s>");
  });

  it("learns what the user says over the seed sentences", () => {
    const engine = new Autocomplete("hello there. hello there.");
    expect(engine.nextWords("hello", 1)).toEqual(["there"]);

    for (let i = 0; i < 10; i++) engine.observe("hello friend!");

    expect(engine.nextWords("hello", 1)).toEqual(["friend"]);
  });

  it("keeps what the user says in a space to that space", () => {
    const engine = new Autocomplete("see you at the meeting. see you at the meeting.");
    for (let i = 0; i < 20; i++) engine.observe("see you at the pool", "A");
    for (let i = 0; i < 20; i++) engine.observe("see you at the gym", "B");

    expect(engine.nextWords("see you at the", 1, "A")).toEqual(["pool"]);
    expect(engine.nextWords("see you at the", 1, "B")).toEqual(["gym"]);
  });

  it("does not predict pairs of words from the dictionary", () => {
    const without = new Autocomplete("one two three.");
    const withWords = new Autocomplete("one two three.", ["one", "alpha", "beta"]);

    expect(withWords.nextWords("one", 5)).toEqual(without.nextWords("one", 5));
  });

  it("ranks versatile Kneser-Ney continuations above frequent phrase-locked words in novel contexts", () => {
    const engine = new Autocomplete("");
    for (let i = 0; i < 12; i++) engine.observe("i visited san francisco");
    engine.observe("that looks good");
    engine.observe("this feels good");
    engine.observe("sounds really good");
    engine.observe("it went very well");

    const next = engine.nextWords("very", 5);
    expect(next.indexOf("good")).toBeGreaterThanOrEqual(0);
    expect(next.indexOf("francisco") === -1 || next.indexOf("good") < next.indexOf("francisco")).toBe(
      true,
    );
  });

  it("decays older observations with a 30-day half-life when timestamps are given", () => {
    const dayMs = 86_400_000;
    const now = 1_800_000_000_000;
    const engine = new Autocomplete("");

    engine.observe("let us drink coffee", "home", { createdAt: now - 120 * dayMs, now });
    engine.observe("let us drink coffee", "home", { createdAt: now - 120 * dayMs, now });
    engine.observe("let us drink tea", "home", { createdAt: now - 1 * dayMs, now });

    expect(engine.nextWords("let us drink", 2, "home")[0]).toBe("tea");
  });

  it("preserves user surface casing for words with non-initial capitals only", () => {
    const engine = new Autocomplete("Hello world. Please wait.");
    engine.observe("Hello Please check LittleWork and ALS on my iPhone");

    expect(engine.completions("lit", 5)).toEqual(["LittleWork"]);
    expect(engine.completions("iph", 5)).toEqual(["iPhone"]);
    expect(engine.completions("hel", 5)).toEqual(["hello"]);
    expect(engine.completions("ple", 5)).toEqual(["please"]);
    expect(engine.nextWords("please check", 3)).toContain("LittleWork");
    expect(engine.nextWords("LittleWork and", 3)).toContain("ALS");
  });

  it("conditions prefix completions on the preceding draft context and space", () => {
    const engine = new Autocomplete(
      "take medicine daily. take medicine now.",
      ["make", "many", "more", "most", "much", "medicine"],
    );
    for (let i = 0; i < 2; i++) engine.observe("please pass the microphone", "studio");

    // Without context, dictionary frequency order wins.
    expect(engine.completions("m", 3)[0]).toBe("make");
    // With context, the n-gram continuation rises to the top.
    expect(engine.completions("m", 3, "take ")[0]).toBe("medicine");
    expect(engine.completions("m", 3, "please pass the ", "studio")[0]).toBe("microphone");
  });
});

describe("Autocomplete phrase predictions", () => {
  it("predicts mid-sentence suffix continuations and aligns partial words", () => {
    const engine = new Autocomplete(CORPUS);
    engine.observe("please merge and clean up");

    expect(engine.predictPhrases("when ready, merge ")).toContain("when ready, merge and clean up");
    expect(engine.predictPhrases("when ready, mer")).toContain("when ready, merge and clean up");
  });

  it("prefers longer suffix matches and boosts the active space and extra history", () => {
    const engine = new Autocomplete("");
    engine.observe("could you open the bedroom window", "bedroom");
    engine.observe("please turn on the living room lamp", "living");

    expect(engine.predictPhrases("can we open the ", 3, { spaceId: "bedroom" })[0]).toBe(
      "can we open the bedroom window",
    );
    expect(
      engine.predictPhrases("remember to review ", 3, {
        extraHistory: ["Always review the release checklist before shipping."],
      })[0],
    ).toBe("remember to review the release checklist before shipping.");
  });

  it("stitches confident multi-word rollouts across observed personal sentences", () => {
    const engine = new Autocomplete(CORPUS);
    for (let i = 0; i < 2; i++) engine.observe("please run the full build");
    for (let i = 0; i < 6; i++) engine.observe("run the full build on LittleWork");

    expect(engine.predictPhrases("once green, ple")).toContain(
      "once green, please run the full build on",
    );
  });

  it("preserves audio tags in mid-sentence continuations and never leaks seed corpus phrases", () => {
    const cold = new Autocomplete(
      "I would like some water please. The restaurant was amazing last night!",
    );
    expect(cold.predictPhrases("when ready, would ")).toEqual([]);
    expect(cold.predictPhrases("I think the restaurant ")).toEqual([]);

    cold.observe("that was so funny and made my whole day [laughs]");
    expect(cold.predictPhrases("honestly it was so funny ")).toContain(
      "honestly it was so funny and made my whole day [laughs]",
    );
  });

  it("maintains a normalized Kneser-Ney probability distribution under fractional decayed weights", () => {
    const model = new NgramModel();
    model.observe(["<s>", "please", "raise", "the", "bed", "</s>"], 0.2);
    model.observe(["<s>", "please", "raise", "the", "chair", "</s>"], 0.8);
    model.observe(["<s>", "can", "you", "help", "</s>"], 0.35);

    const vocab = ["please", "raise", "the", "bed", "chair", "can", "you", "help", "</s>"];
    for (const ctx of [["<s>"], ["<s>", "please", "raise", "the"], ["unseen", "words"]]) {
      const total = vocab.reduce((sum, tok) => sum + model.probability(ctx, tok), 0);
      expect(total).toBeCloseTo(1, 9);
      for (const tok of vocab) expect(model.probability(ctx, tok)).toBeGreaterThan(0);
    }
  });
});
