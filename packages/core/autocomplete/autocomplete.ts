import { isTag, splitTags, stripTags } from '../rules/audio-tags.ts';
import { NgramModel } from './ngram-model.ts';
import { tokenize } from './tokenizer.ts';

/** How much each model counts in a blended score. */
const WEIGHT = { base: 1, user: 2, space: 3 };
/** A space model reaches its full weight after this many tokens. */
const SPACE_FULL_WEIGHT_TOKENS = 500;
const HALF_LIFE_MS = 30 * 86_400_000;
const MIN_DECAY_WEIGHT = 0.05;
const PRIOR_WEIGHT = 0.05;
const PRIOR_SMOOTHING = 25;
const BEAM_WIDTH = 4;
const MAX_BEAM_WORDS = 6;
const MIN_BEAM_STEP_PROB = 0.24;
const SENTENCE_MARKS: ReadonlySet<string> = new Set(['<s>', '</s>']);
const ENDS_SENTENCE = /[.!?…。！？]\s*$/;
const TRAILING_PARTIAL = /[\p{L}\p{N}][\p{L}\p{N}'’_-]*$/u;
const WORD_COMPLETE = /[\s.,!?;:\]]$/;

const SENTENCE_SEGMENTER = new Intl.Segmenter('en', { granularity: 'sentence' });
const WORD_SEGMENTER = new Intl.Segmenter('en', { granularity: 'word' });

function hasNonInitialUpper(raw: string): boolean {
  return /\p{Lu}/u.test([...raw].slice(1).join(''));
}

interface SentenceSpan {
  kind: 'word' | 'tag' | 'other';
  normalized: string;
  surface: string;
  start: number;
  end: number;
}

interface IndexedSentence {
  raw: string;
  key: string;
  spans: SentenceSpan[];
  /** Indices into `spans` for `kind === 'word'`. */
  wordSpans: number[];
  spaceId?: string;
  isExtra: boolean;
  weight: number;
  seq: number;
}

interface SuffixPosting {
  sentence: IndexedSentence;
  /** Index into `sentence.wordSpans` of the word immediately following the matched tuple. */
  nextWordPos: number;
}

interface SuffixIndex {
  sentences: IndexedSentence[];
  byKey: Map<string, IndexedSentence>;
  postings: Map<string, SuffixPosting[]>;
  seq: number;
}

function createSuffixIndex(): SuffixIndex {
  return {
    sentences: [],
    byKey: new Map(),
    postings: new Map(),
    seq: 0,
  };
}

function segmentSentences(text: string): string[] {
  const out: string[] = [];
  for (const { segment } of SENTENCE_SEGMENTER.segment(text)) {
    const trimmed = segment.trim();
    if (!trimmed) continue;
    const parts = splitTags(trimmed).map((p) => p.trim()).filter(Boolean);
    const tagsOnly = parts.length > 0 && parts.every(isTag);
    if (tagsOnly && out.length > 0) {
      out[out.length - 1] = `${out[out.length - 1]} ${trimmed}`;
    } else {
      out.push(trimmed);
    }
  }
  return out;
}

function parseSentenceSpans(raw: string): { spans: SentenceSpan[]; wordSpans: number[] } {
  const spans: SentenceSpan[] = [];
  const wordSpans: number[] = [];
  let cursor = 0;

  for (const part of splitTags(raw)) {
    if (!part) continue;
    const partStart = cursor;
    cursor += part.length;
    if (isTag(part)) {
      spans.push({
        kind: 'tag',
        normalized: part.toLowerCase(),
        surface: part,
        start: partStart,
        end: partStart + part.length,
      });
      continue;
    }
    for (const { segment, index, isWordLike } of WORD_SEGMENTER.segment(part)) {
      if (!segment.trim()) continue;
      const start = partStart + index;
      const end = start + segment.length;
      if (isWordLike) {
        wordSpans.push(spans.length);
        spans.push({
          kind: 'word',
          normalized: segment.toLowerCase(),
          surface: segment,
          start,
          end,
        });
      } else {
        spans.push({
          kind: 'other',
          normalized: segment,
          surface: segment,
          start,
          end,
        });
      }
    }
  }
  return { spans, wordSpans };
}

function addTextToSuffixIndex(
  index: SuffixIndex,
  text: string,
  weight: number,
  spaceId: string | undefined,
  isExtra: boolean,
): void {
  for (const raw of segmentSentences(text)) {
    const { spans, wordSpans } = parseSentenceSpans(raw);
    if (wordSpans.length < 2) continue;
    const normWords = wordSpans.map((i) => spans[i].normalized);
    const dedupKey = `${raw.toLowerCase()}\0${spaceId ?? ''}`;
    const existing = index.byKey.get(dedupKey);
    if (existing) {
      existing.weight += weight;
      existing.seq = ++index.seq;
      continue;
    }

    const sentence: IndexedSentence = {
      raw,
      key: normWords.join(' '),
      spans,
      wordSpans,
      spaceId,
      isExtra,
      weight,
      seq: ++index.seq,
    };
    index.byKey.set(dedupKey, sentence);
    index.sentences.push(sentence);

    const maxTuple = Math.min(3, wordSpans.length - 1);
    for (let k = 1; k <= maxTuple; k++) {
      for (let pos = 0; pos + k < wordSpans.length; pos++) {
        const tupleKey = normWords.slice(pos, pos + k).join(' ');
        let list = index.postings.get(tupleKey);
        if (!list) {
          list = [];
          index.postings.set(tupleKey, list);
        }
        list.push({ sentence, nextWordPos: pos + k });
      }
    }
  }
}

function normalizePhraseDedupKey(text: string): string {
  return stripTags(text)
    .toLowerCase()
    .replace(/[.!?,;:…]+$/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

const extraIndexCache = new WeakMap<readonly string[], SuffixIndex>();

function suffixIndexForExtra(extraHistory: readonly string[]): SuffixIndex {
  const cached = extraIndexCache.get(extraHistory);
  if (cached) return cached;
  const built = createSuffixIndex();
  for (let i = 0; i < extraHistory.length; i++) {
    const recencyWeight = 0.8 + 0.4 * ((i + 1) / Math.max(1, extraHistory.length));
    addTextToSuffixIndex(built, extraHistory[i], recencyWeight, undefined, true);
  }
  extraIndexCache.set(extraHistory, built);
  return built;
}

export interface ObserveOptions {
  createdAt?: number;
  now?: number;
}

export interface PhraseOptions {
  spaceId?: string;
  extraHistory?: readonly string[];
}

/**
 * Word completions, next-word predictions, and personal mid-sentence phrase
 * continuations.
 *
 * Three order-5 Modified Kneser-Ney models blend into one score: the seed
 * sentences, everything the user wrote, and what the user wrote in the current
 * space. A young space counts for less, so a few messages do not drown out the
 * rest.
 */
export class Autocomplete {
  private readonly base = new NgramModel();
  private readonly user = new NgramModel();
  private readonly spaces = new Map<string, NgramModel>();
  private readonly frequency = new Map<string, number>();
  private readonly surfaceWeights = new Map<string, Map<string, number>>();
  private readonly preferredSurface = new Map<string, string>();
  private readonly suffixIndex = createSuffixIndex();
  /**
   * The known words by 1-character and 2-character prefix, most frequent first.
   * A count clears it, and the next completion sorts it again.
   */
  private ranked: Map<string, string[]> | null = null;

  /**
   * The dictionary goes to the word counts only. A flat word list holds no
   * real pairs of words, so it never reaches an n-gram model. Its weight falls
   * as the square root of the rank, which is near the shape of word frequency
   * in English and leaves room for the words of the user to catch up.
   */
  constructor(corpus: string, dictionary: readonly string[] = []) {
    this.learn(corpus, [this.base], 1, false);
    const scale = 4 * dictionary.length;
    dictionary.forEach((word, index) => {
      const weight = Math.max(1, Math.round(Math.sqrt(scale / (index + 1))));
      this.count(word.toLowerCase(), weight);
    });
  }

  /** Learn from a message that the user wrote, in a space or outside one. */
  observe(text: string, spaceId?: string, options?: ObserveOptions): void {
    const weight =
      options?.createdAt === undefined
        ? 1
        : Math.max(
            MIN_DECAY_WEIGHT,
            Math.pow(
              0.5,
              Math.max(0, (options.now ?? Date.now()) - options.createdAt) / HALF_LIFE_MS,
            ),
          );

    const models = [this.user];
    if (spaceId !== undefined) {
      let space = this.spaces.get(spaceId);
      if (!space) {
        space = new NgramModel();
        this.spaces.set(spaceId, space);
      }
      models.push(space);
    }
    this.learn(text, models, weight, true);
    addTextToSuffixIndex(this.suffixIndex, text, weight, spaceId, false);
  }

  /**
   * The known words that start with the prefix. Without `context`, ordered by
   * frequency then code units; with `context`, ranked by blended Kneser-Ney
   * context probability plus a smooth frequency prior.
   */
  completions(prefix: string, limit: number, context?: string, spaceId?: string): string[] {
    if (!prefix || limit <= 0) return [];
    const lower = prefix.toLowerCase();
    const bucketKey = lower.length >= 2 ? lower.slice(0, 2) : lower;
    const bucket = this.rankedWords().get(bucketKey) ?? [];

    if (!context) {
      const out: string[] = [];
      for (const word of bucket) {
        if (out.length >= limit) break;
        if (word.startsWith(lower)) out.push(this.surfaceFor(word));
      }
      return out;
    }

    const tokens = this.contextTokens(context);
    if (tokens.length === 0) return this.completions(prefix, limit);

    const candidates = new Set<string>();
    const scanLimit = Math.max(limit * 20, 120);
    for (const word of bucket) {
      if (candidates.size >= scanLimit) break;
      if (word.startsWith(lower)) candidates.add(word);
    }

    const space = spaceId === undefined ? undefined : this.spaces.get(spaceId);
    for (const model of [this.base, this.user, space]) {
      if (!model || model.totalTokens === 0) continue;
      for (const word of model.matchingCandidates(tokens, lower)) {
        if (!isTag(word) && !SENTENCE_MARKS.has(word) && this.frequency.has(word)) {
          candidates.add(word);
        }
      }
    }

    const scored: { word: string; score: number; freq: number }[] = [];
    for (const word of candidates) {
      if (SENTENCE_MARKS.has(word) || isTag(word)) continue;
      const freq = this.frequency.get(word) ?? 0;
      const prob = this.blendedScore(tokens, word, space);
      const prior = PRIOR_WEIGHT * (freq / (freq + PRIOR_SMOOTHING));
      const score = prob + prior;
      if (score > 0) scored.push({ word, score, freq });
    }

    scored.sort(
      (a, b) =>
        b.score - a.score ||
        b.freq - a.freq ||
        (a.word < b.word ? -1 : a.word > b.word ? 1 : 0),
    );
    return scored.slice(0, limit).map(({ word }) => this.surfaceFor(word));
  }

  /** The words most likely to follow the context, best first. */
  nextWords(context: string, limit: number, spaceId?: string): string[] {
    if (!context || limit <= 0) return [];
    const tokens = this.contextTokens(context);
    if (tokens.length === 0) return [];

    const space = spaceId === undefined ? undefined : this.spaces.get(spaceId);
    const pool = new Set<string>();
    for (const model of [this.base, this.user, space]) {
      if (!model || model.totalTokens === 0) continue;
      for (const { word } of model.topK(tokens, Math.max(limit * 4, 20))) pool.add(word);
    }

    const scored: { word: string; score: number }[] = [];
    for (const word of pool) {
      if (SENTENCE_MARKS.has(word)) continue;
      const score = this.blendedScore(tokens, word, space);
      if (score > 0) scored.push({ word, score });
    }
    scored.sort((a, b) => b.score - a.score || (a.word < b.word ? -1 : a.word > b.word ? 1 : 0));
    return scored
      .slice(0, limit)
      .map(({ word }) => (isTag(word) ? word : this.surfaceFor(word)));
  }

  /**
   * Full draft-continuing personal phrase suggestions grounded strictly in
   * user-observed history and optional extra history lines.
   */
  predictPhrases(draft: string, limit = 3, options?: PhraseOptions): string[] {
    if (!draft.trim() || limit <= 0) return [];
    const complete = WORD_COMPLETE.test(draft);
    if (complete && ENDS_SENTENCE.test(draft)) return [];

    let partial = '';
    let draftBase = '';
    let beforeText = '';
    if (complete) {
      draftBase = `${draft.trimEnd()} `;
      beforeText = draft;
    } else {
      const match = draft.match(TRAILING_PARTIAL);
      if (!match || match.index === undefined) return [];
      partial = match[0].toLowerCase();
      draftBase = draft.slice(0, match.index);
      beforeText = draftBase;
    }

    const beforeTokens = tokenize(beforeText);
    if (!ENDS_SENTENCE.test(beforeText)) {
      while (beforeTokens.at(-1)?.kind === 'sentence-end') beforeTokens.pop();
    }
    let lastStart = -1;
    for (let i = beforeTokens.length - 1; i >= 0; i--) {
      if (beforeTokens[i].kind === 'sentence-start') {
        lastStart = i;
        break;
      }
    }
    const activeTokens = lastStart >= 0 ? beforeTokens.slice(lastStart + 1) : beforeTokens;
    const completedWords = activeTokens
      .filter((t) => t.kind === 'word')
      .map((t) => t.normalized);
    if (completedWords.length === 0) return [];

    const trailingTypedTags = new Set<string>();
    for (let i = activeTokens.length - 1; i >= 0; i--) {
      if (activeTokens[i].kind === 'tag') trailingTypedTags.add(activeTokens[i].normalized);
      else if (activeTokens[i].kind === 'word') break;
    }

    const results: string[] = [];
    const seenFull = new Set<string>();
    const seenFirstWord = new Set<string>();
    const draftNorm = normalizePhraseDedupKey(draft);

    const indexes: SuffixIndex[] = [this.suffixIndex];
    if (options?.extraHistory && options.extraHistory.length > 0) {
      indexes.push(suffixIndexForExtra(options.extraHistory));
    }

    // Layer 1: Mid-sentence 3-, 2-, and 1-word suffix posting index.
    const matches: {
      text: string;
      firstWord: string;
      k: number;
      score: number;
      seq: number;
    }[] = [];

    for (let k = Math.min(3, completedWords.length); k >= 1; k--) {
      const tupleKey = completedWords.slice(-k).join(' ');
      for (const idx of indexes) {
        const postings = idx.postings.get(tupleKey);
        if (!postings) continue;
        for (const { sentence, nextWordPos } of postings) {
          const totalWords = sentence.wordSpans.length;
          const firstSpanIdx = sentence.wordSpans[nextWordPos];
          const firstWordNorm = sentence.spans[firstSpanIdx].normalized;

          if (partial) {
            if (!firstWordNorm.startsWith(partial)) continue;
            const visibleWords =
              firstWordNorm === partial
                ? totalWords - nextWordPos - 1
                : totalWords - nextWordPos;
            if (visibleWords < 2) continue;
          } else if (totalWords - nextWordPos < 2) {
            continue;
          }

          let startSpanIdx = firstSpanIdx;
          if (!partial) {
            const prevWordSpanIdx = sentence.wordSpans[nextWordPos - 1];
            for (let s = firstSpanIdx - 1; s > prevWordSpanIdx; s--) {
              const span = sentence.spans[s];
              if (span.kind === 'tag' && !trailingTypedTags.has(span.normalized)) {
                startSpanIdx = s;
              }
            }
          }

          const continuation = this.reconstructSlice(sentence, startSpanIdx);
          const candidateText = `${draftBase}${continuation}`;
          const firstVisibleNorm =
            partial && firstWordNorm === partial
              ? sentence.spans[sentence.wordSpans[nextWordPos + 1]].normalized
              : firstWordNorm;

          const spaceBoost = sentence.isExtra
            ? 1.5
            : options?.spaceId !== undefined && sentence.spaceId === options.spaceId
              ? 2.0
              : 1.0;
          const score = k * k * spaceBoost * sentence.weight;
          matches.push({
            text: candidateText,
            firstWord: firstVisibleNorm,
            k,
            score,
            seq: sentence.seq,
          });
        }
      }
    }

    matches.sort((a, b) => b.k - a.k || b.score - a.score || b.seq - a.seq);
    for (const match of matches) {
      if (results.length >= limit) break;
      const fullKey = normalizePhraseDedupKey(match.text);
      if (!fullKey || fullKey === draftNorm || seenFull.has(fullKey)) continue;
      if (seenFirstWord.has(match.firstWord)) continue;
      seenFull.add(fullKey);
      seenFirstWord.add(match.firstWord);
      results.push(match.text);
    }

    // Layer 2: Confidence-gated width-4 personal Kneser-Ney beam rollout.
    if (results.length < limit && this.user.totalTokens > 0) {
      const baseContext = beforeText.trim() ? this.contextTokens(beforeText) : ['<s>'];
      const beams = this.rolloutPersonalBeams(baseContext, partial, options?.spaceId);
      for (const beam of beams) {
        if (results.length >= limit) break;
        const firstVisible =
          partial && beam.words[0] === partial ? beam.words[1] : beam.words[0];
        if (!firstVisible || seenFirstWord.has(firstVisible)) continue;
        const continuation = beam.tokens
          .map((tok) => (isTag(tok) ? tok : this.surfaceFor(tok)))
          .join(' ');
        const candidateText = `${draftBase}${continuation}`;
        const fullKey = normalizePhraseDedupKey(candidateText);
        if (!fullKey || fullKey === draftNorm || seenFull.has(fullKey)) continue;
        seenFull.add(fullKey);
        seenFirstWord.add(firstVisible);
        results.push(candidateText);
      }
    }

    return results;
  }

  private reconstructSlice(sentence: IndexedSentence, startSpanIdx: number): string {
    const startOffset = sentence.spans[startSpanIdx].start;
    let out = '';
    let cursor = startOffset;
    for (let i = startSpanIdx; i < sentence.spans.length; i++) {
      const span = sentence.spans[i];
      if (span.kind !== 'word') continue;
      const preferred = this.preferredSurface.get(span.normalized);
      if (preferred && preferred !== span.surface) {
        out += sentence.raw.slice(cursor, span.start) + preferred;
        cursor = span.end;
      }
    }
    out += sentence.raw.slice(cursor);
    return out;
  }

  private rolloutPersonalBeams(
    baseContext: readonly string[],
    partial: string,
    spaceId?: string,
  ): { tokens: string[]; words: string[]; avgLogProb: number }[] {
    const space = spaceId === undefined ? undefined : this.spaces.get(spaceId);
    const spaceWeight =
      space && space.totalTokens > 0
        ? WEIGHT.space * Math.min(1, space.totalTokens / SPACE_FULL_WEIGHT_TOKENS)
        : 0;
    const denom = WEIGHT.user + spaceWeight;

    const personalProb = (ctx: readonly string[], tok: string): number =>
      (WEIGHT.user * this.user.probability(ctx, tok) +
        spaceWeight * (space ? space.probability(ctx, tok) : 0)) /
      denom;

    interface BeamState {
      tokens: string[];
      words: string[];
      logProb: number;
    }

    let active: BeamState[] = [];
    const lastBase = baseContext.at(-1);

    if (partial) {
      const matching = this.user
        .vocabularyMatching(partial)
        .filter((w) => !isTag(w) && w !== lastBase);
      if (matching.length === 0) return [];
      const scored = matching.map((word) => ({ word, raw: personalProb(baseContext, word) }));
      const sum = scored.reduce((acc, item) => acc + item.raw, 0);
      if (sum <= 0) return [];
      scored.sort((a, b) => b.raw - a.raw || (a.word < b.word ? -1 : a.word > b.word ? 1 : 0));
      for (const item of scored) {
        if (active.length >= BEAM_WIDTH) break;
        const cond = item.raw / sum;
        if (cond < MIN_BEAM_STEP_PROB) break;
        active.push({ tokens: [item.word], words: [item.word], logProb: Math.log(cond) });
      }
    } else {
      const pool = new Set<string>();
      for (const { word } of this.user.topKWithEnd(baseContext, 16)) pool.add(word);
      if (space && space.totalTokens > 0) {
        for (const { word } of space.topKWithEnd(baseContext, 16)) pool.add(word);
      }
      const scored = [...pool]
        .map((tok) => ({ tok, p: personalProb(baseContext, tok) }))
        .sort((a, b) => b.p - a.p || (a.tok < b.tok ? -1 : a.tok > b.tok ? 1 : 0));
      if (scored.length === 0 || scored[0].tok === '</s>') return [];
      const eosProb = personalProb(baseContext, '</s>');
      for (const { tok, p } of scored) {
        if (active.length >= BEAM_WIDTH) break;
        if (tok === '</s>') break;
        if (p < MIN_BEAM_STEP_PROB || p < eosProb) break;
        if (tok === lastBase) continue;
        active.push({
          tokens: [tok],
          words: isTag(tok) ? [] : [tok],
          logProb: Math.log(p),
        });
      }
    }

    if (active.length === 0) return [];

    const completed: BeamState[] = [];

    for (let step = 1; step < MAX_BEAM_WORDS && active.length > 0; step++) {
      const nextActive: BeamState[] = [];
      for (const beam of active) {
        const ctx = [...baseContext, ...beam.tokens].slice(-4);
        const pool = new Set<string>();
        for (const { word } of this.user.topKWithEnd(ctx, 16)) pool.add(word);
        if (space && space.totalTokens > 0) {
          for (const { word } of space.topKWithEnd(ctx, 16)) pool.add(word);
        }
        const scored = [...pool]
          .map((tok) => ({ tok, p: personalProb(ctx, tok) }))
          .sort((a, b) => b.p - a.p || (a.tok < b.tok ? -1 : a.tok > b.tok ? 1 : 0));

        if (scored.length === 0 || scored[0].tok === '</s>') {
          completed.push(beam);
          continue;
        }

        const eosProb = personalProb(ctx, '</s>');
        const prevTok = beam.tokens.at(-1);
        let expanded = false;
        for (const { tok, p } of scored) {
          if (tok === '</s>') break;
          if (p < MIN_BEAM_STEP_PROB || p < eosProb) break;
          if (tok === prevTok) continue;
          expanded = true;
          nextActive.push({
            tokens: [...beam.tokens, tok],
            words: isTag(tok) ? beam.words : [...beam.words, tok],
            logProb: beam.logProb + Math.log(p),
          });
        }
        if (!expanded) completed.push(beam);
      }

      nextActive.sort((a, b) => b.logProb - a.logProb);
      active = nextActive.slice(0, BEAM_WIDTH);
    }

    completed.push(...active);

    const minWords = (words: string[]) => (partial && words[0] === partial ? 3 : 2);
    return completed
      .filter((beam) => beam.words.length >= minWords(beam.words))
      .map((beam) => ({
        tokens: beam.tokens,
        words: beam.words,
        avgLogProb: beam.logProb / beam.tokens.length,
      }))
      .sort((a, b) => b.avgLogProb - a.avgLogProb || b.words.length - a.words.length);
  }

  private blendedScore(
    tokens: readonly string[],
    word: string,
    space: NgramModel | undefined,
  ): number {
    const wBase = this.base.totalTokens > 0 ? WEIGHT.base : 0;
    const wUser = this.user.totalTokens > 0 ? WEIGHT.user : 0;
    const wSpace =
      space && space.totalTokens > 0
        ? WEIGHT.space * Math.min(1, space.totalTokens / SPACE_FULL_WEIGHT_TOKENS)
        : 0;
    const denom = wBase + wUser + wSpace;
    if (denom <= 0) return 0;

    return (
      (wBase * this.base.score(tokens, word) +
        wUser * this.user.score(tokens, word) +
        wSpace * (space ? space.score(tokens, word) : 0)) /
      denom
    );
  }

  private surfaceFor(word: string): string {
    return this.preferredSurface.get(word) ?? word;
  }

  private learn(
    text: string,
    models: NgramModel[],
    weight: number,
    isUser: boolean,
  ): void {
    const tokens = tokenize(text);
    if (tokens.length === 0) return;
    const stream = tokens.filter((t) => t.kind !== 'punct').map((t) => t.normalized);
    for (const model of models) model.observe(stream, weight);
    for (const token of tokens) {
      if (token.kind !== 'word') continue;
      this.count(token.normalized, weight);
      if (isUser && hasNonInitialUpper(token.surface)) {
        let variants = this.surfaceWeights.get(token.normalized);
        if (!variants) {
          variants = new Map();
          this.surfaceWeights.set(token.normalized, variants);
        }
        const nextWeight = (variants.get(token.surface) ?? 0) + weight;
        variants.set(token.surface, nextWeight);
        const current = this.preferredSurface.get(token.normalized);
        const currentWeight = current ? (variants.get(current) ?? 0) : 0;
        if (!current || nextWeight >= currentWeight) {
          this.preferredSurface.set(token.normalized, token.surface);
        }
      }
    }
  }

  private count(word: string, weight: number): void {
    this.frequency.set(word, (this.frequency.get(word) ?? 0) + weight);
    this.ranked = null;
  }

  /**
   * The words by 1-char and 2-char prefix, sorted by count desc then code units
   * asc, so a key press sorts nothing.
   */
  private rankedWords(): Map<string, string[]> {
    if (this.ranked) return this.ranked;
    const words = [...this.frequency].sort(
      ([a, x], [b, y]) => y - x || (a < b ? -1 : a > b ? 1 : 0),
    );
    const ranked = new Map<string, string[]>();
    const push = (key: string, word: string) => {
      const bucket = ranked.get(key);
      if (bucket) bucket.push(word);
      else ranked.set(key, [word]);
    };
    for (const [word] of words) {
      if (!word) continue;
      push(word.slice(0, 1), word);
      if (word.length >= 2) push(word.slice(0, 2), word);
    }
    this.ranked = ranked;
    return ranked;
  }

  /**
   * The context as model tokens. An unfinished sentence keeps its open start
   * mark and loses the closing one, so the model reads it as still going.
   */
  private contextTokens(text: string): string[] {
    if (text.trim() === '<s>') return ['<s>'];
    const stream = tokenize(text)
      .filter((t) => t.kind !== 'punct')
      .map((t) => t.normalized);
    if (!ENDS_SENTENCE.test(text)) {
      while (stream.at(-1) === '</s>') stream.pop();
    } else if (stream.at(-1) === '</s>') {
      stream.push('<s>');
    }
    return stream;
  }
}
