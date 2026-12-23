import { describe, expect, it, vi } from "vitest";
import {
  composeSuggestions,
  historyMatches,
  insertAtEnd,
  joinTokens,
  matchTyped,
  stripeForText,
  takeTokens,
  tokenize,
} from "./stripes";

describe("history sentences", () => {
  it("matches later sentences and keeps recent distinct sentences first", () => {
    expect(historyMatches("I need", [
      "I need water. I need rest.",
      "Hello! I need rest. I need help!",
    ])).toEqual(["I need rest.", "I need help!", "I need water."]);
  });

  it("retains decimals, punctuation, and an unfinished final sentence", () => {
    expect(historyMatches("It", ["Ready? It costs 3.50 today. It feels fine"])).toEqual([
      "It costs 3.50 today.", "It feels fine",
    ]);
    expect(historyMatches("", ["Hello there."])).toEqual([]);
    expect(historyMatches("hello there.", ["Hello there."])).toEqual([]);
  });

  it("deduplicates a history sentence against other sources", () => {
    expect(composeSuggestions({ typed: "Hello", history: ["Ready. Hello there."], mdPhrases: ["Hello there."], llm: [] }))
      .toEqual([{ text: "Hello there.", source: "history" }]);
  });

  it("places learned mid-sentence history continuations after exact prefix history and before llm and contains matches", () => {
    const rows = composeSuggestions({
      typed: "when ready, merge ",
      mdPhrases: [],
      history: ["When ready, merge the PR.", "Did you say when ready, merge later?"],
      learnedHistory: ["when ready, merge and clean up"],
      llm: ["when ready, merge everything today"],
    });

    expect(rows.map((r) => [r.text, r.source])).toEqual([
      ["When ready, merge the PR.", "history"],
      ["when ready, merge and clean up", "history"],
      ["when ready, merge everything today", "llm"],
      ["Did you say when ready, merge later?", "history"],
    ]);

    const stripe = stripeForText("when ready, merge and clean up", "when ready, merge ");
    expect(stripe.tokens.slice(stripe.hidden)).toEqual(["and", "clean", "up"]);
    expect(joinTokens(takeTokens(stripe, stripe.hidden + 2))).toBe("when ready, merge and clean ");
  });
});

describe("suggestion slices", () => {
  const sentence = "One two, three four five six seven eight nine.";

  it("limits each slice to six words without counting punctuation", () => {
    const first = stripeForText(sentence, "");
    expect(joinTokens(first.tokens)).toBe("One two, three four five six ");
    expect(first.hasMore).toBe(true);
    const next = stripeForText(sentence, joinTokens(first.tokens));
    expect(joinTokens(next.tokens.slice(next.hidden))).toBe("seven eight nine. ");
    expect(joinTokens(next.tokens)).toBe(sentence + " ");
    expect(next.hasMore).toBe(false);
  });

  it("limits a slice to the words that the access profile allows", () => {
    const first = stripeForText(sentence, "", 4);
    expect(joinTokens(first.tokens)).toBe("One two, three four ");
    expect(first.hasMore).toBe(true);
  });

  it("counts a partial word and advances after partial selection", () => {
    const row = stripeForText(sentence, "One tw");
    expect(joinTokens(row.tokens.slice(row.hidden))).toBe("two, three four five six seven ");
    const next = stripeForText(sentence, "One two, three ");
    expect(joinTokens(next.tokens.slice(next.hidden))).toBe("four five six seven eight nine. ");
    expect(next.hasMore).toBe(false);
  });

  it("ends a slice at the sentence boundary", () => {
    const row = stripeForText("Hello there! Please bring water.", "Hello ");
    expect(joinTokens(row.tokens)).toBe("Hello there! ");
    expect(row.hasMore).toBe(true);
    const next = stripeForText(row.text, joinTokens(row.tokens));
    expect(joinTokens(next.tokens.slice(next.hidden))).toBe("Please bring water. ");
    expect(next.hasMore).toBe(false);
  });
});

describe("audio tags in a row", () => {
  it("keeps a tag as one token", () => {
    expect(tokenize("[clears throat] Excuse me.")).toEqual([
      "[clears throat]",
      "Excuse",
      "me",
      ".",
    ]);
  });

  it("shows a tag before the typed words and puts it at the start of a take", () => {
    const row = stripeForText("[laughs] That is the funniest thing all week.", "That is ");
    expect(row.tokens.slice(row.hidden)).toEqual([
      "[laughs]", "the", "funniest", "thing", "all", "week", ".",
    ]);
    expect(row.hasMore).toBe(false);
    expect(joinTokens(takeTokens(row, row.hidden + 2))).toBe("[laughs] That is the ");
    expect(joinTokens(takeTokens(row, row.tokens.length))).toBe(
      "[laughs] That is the funniest thing all week. ",
    );
  });

  it("keeps a tag that the user already typed hidden", () => {
    const row = stripeForText("[laughs] That is funny.", "[laughs] That is ");
    expect(row.tokens.slice(row.hidden)).toEqual(["funny", "."]);
    expect(joinTokens(takeTokens(row, row.tokens.length))).toBe("[laughs] That is funny. ");
  });

  it("does not count a tag toward the six words of a slice", () => {
    const row = stripeForText("One [sighs] two three four five six seven.", "");
    expect(joinTokens(row.tokens)).toBe("One [sighs] two three four five six ");
    expect(row.hasMore).toBe(true);
  });

  it("keeps a tag after the last sentence in that sentence", () => {
    const row = stripeForText("That is funny. [giggles]", "That ");
    expect(row.tokens.slice(row.hidden)).toEqual(["is", "funny", ".", "[giggles]"]);
    expect(row.hasMore).toBe(false);
  });

  it("keeps the tags that the user typed when a row without them is taken", () => {
    const row = stripeForText("That is so funny.", "[laughs] That is ");
    expect(row.tokens.slice(row.hidden)).toEqual(["so", "funny", "."]);
    expect(joinTokens(takeTokens(row, row.hidden + 2))).toBe("[laughs] That is so funny ");

    const middle = stripeForText("That is so funny.", "That [sighs] is ");
    expect(joinTokens(takeTokens(middle, middle.tokens.length))).toBe(
      "That [sighs] is so funny. ",
    );

    const after = stripeForText("That is so funny.", "That is [laughs] ");
    expect(joinTokens(takeTokens(after, after.tokens.length))).toBe(
      "That is [laughs] so funny. ",
    );
  });

  it("replaces a half-typed word and keeps the tags before it", () => {
    const row = stripeForText("That is so funny.", "[laughs] That is so fu");
    expect(row.tokens.slice(row.hidden)).toEqual(["funny", "."]);
    expect(joinTokens(takeTokens(row, row.hidden + 1))).toBe("[laughs] That is so funny ");
  });

  it("matches past messages and phrases through their tags", () => {
    expect(historyMatches("That is", ["[laughs] That is funny."])).toEqual([
      "[laughs] That is funny.",
    ]);
    expect(
      composeSuggestions({ typed: "I am", history: [], mdPhrases: ["[sighs] I am tired."], llm: [] }),
    ).toEqual([{ text: "[sighs] I am tired.", source: "md" }]);
  });
});

describe("rows that contain the draft", () => {
  it("matches the draft at the start of a word inside a row", () => {
    expect(matchTyped("Water, no ice", "water")).toBe("prefix");
    expect(matchTyped("Could I get a glass of water", "water")).toBe("contains");
    expect(matchTyped("Could I get a glass of water", "glass of")).toBe("contains");
    expect(matchTyped("Can I have some water please?", "wat")).toBe("contains");
    expect(matchTyped("[sighs] I need some water", "need")).toBe("contains");
    expect(matchTyped("Could I get a glass of water", "ate")).toBeNull();
    expect(matchTyped("Water", "water")).toBeNull();
    expect(matchTyped("Water", "")).toBeNull();
  });

  it("finds past sentences that contain the draft", () => {
    expect(historyMatches("water", ["Hi. Can I have some water please?", "Water is cold."]))
      .toEqual(["Water is cold.", "Can I have some water please?"]);
  });

  it("puts every row that starts with the draft before every row that contains it", () => {
    const rows = composeSuggestions({
      typed: "water",
      mdPhrases: ["Could I get a glass of water", "Water, no ice"],
      starters: ["Some water for"],
      history: ["Can I have some water please?", "Water is cold."],
      llm: ["Water is my favourite drink", "Is the water warm?", "I am really thirsty"],
    });
    expect(rows).toEqual([
      { text: "Water is cold.", source: "history" },
      { text: "Water is my favourite drink", source: "llm" },
      { text: "I am really thirsty", source: "llm" },
      { text: "Water, no ice", source: "md" },
      { text: "Can I have some water please?", source: "history" },
      { text: "Is the water warm?", source: "llm" },
    ]);
  });

  it("hides no words, marks the found words, and replaces the draft on a take", () => {
    const row = stripeForText("Could I get a glass of water", "glass of");
    expect(row.hidden).toBe(0);
    expect(row.tokens.slice(...row.found!)).toEqual(["glass", "of"]);
    expect(joinTokens(takeTokens(row, 5))).toBe("Could I get a glass ");
  });

  it("reaches past six words to show the found words", () => {
    const row = stripeForText("Could you please bring me a glass of cold water", "water");
    expect(row.tokens.slice(...row.found!)).toEqual(["water"]);
    expect(row.hasMore).toBe(false);
  });

  it("keeps a row that does not hold the draft whole, with nothing found", () => {
    const row = stripeForText("I am really thirsty", "water");
    expect(row.hidden).toBe(0);
    expect(row.found).toBeUndefined();
    expect(joinTokens(takeTokens(row, 4))).toBe("I am really thirsty ");
  });

  it("keeps the rows that start with the draft as they were", () => {
    const row = stripeForText("Water, no ice", "water");
    expect(row.hidden).toBe(1);
    expect(row.found).toBeUndefined();
  });
});

describe("insertAtEnd", () => {
  it("adds words after one space", () => {
    expect(insertAtEnd("", "hello")).toBe("hello");
    expect(insertAtEnd("I want", "tea")).toBe("I want tea");
    expect(insertAtEnd("I want ", "tea")).toBe("I want tea");
  });
});

describe("history segmentation", () => {
  it("splits each past message into sentences once, however many keys the user types", () => {
    const segment = vi.spyOn(Intl.Segmenter.prototype, "segment");
    const history = ["I need water. I need help.", "Can I go out?"];
    try {
      expect(historyMatches("I", history)).toEqual(["Can I go out?", "I need water.", "I need help."]);
      const once = segment.mock.calls.length;
      expect(historyMatches("I need", history)).toEqual(["I need water.", "I need help."]);
      expect(historyMatches("Can", history)).toEqual(["Can I go out?"]);
      expect(segment.mock.calls.length).toBe(once);
    } finally {
      segment.mockRestore();
    }
  });
});
