/**
 * An order-5 interpolated Modified Kneser-Ney n-gram language model
 * (Chen & Goodman 1999), extended to weighted observations.
 *
 *   P(w | c) = max(0, count(c, w) - d(count(c, w))) / count(c) + bow(c) · P(w | c[1:])
 *
 * At order 1, continuation probability across distinct left contexts blends
 * with unigram maximum likelihood so words locked inside one frequent phrase
 * do not crowd out versatile continuations in novel contexts.
 */

const ORDER = 5;
const SENTENCE_MARKS: ReadonlySet<string> = new Set(['<s>', '</s>']);
const CONTINUATION_WEIGHT = 0.75;

function nominalDiscount(order: number): number {
  return order <= 2 ? 0.6 : 0.75;
}

function clampedDiscount(count: number, nominal: number): number {
  return count > 0 ? Math.min(nominal, 0.5 * count) : 0;
}

export interface NgramPrediction {
  word: string;
  score: number;
}

export class NgramModel {
  /** counts[n]: context of n - 1 words, then word, then weighted count. */
  private readonly counts: Map<string, Map<string, number>>[] = [];
  private readonly contextTotals: Map<string, number>[] = [];
  private readonly contextDiscounts: Map<string, number>[] = [];
  private readonly leftContexts = new Map<string, Set<string>>();
  private totalDistinctBigrams = 0;
  private tokens = 0;

  constructor() {
    for (let n = 1; n <= ORDER; n++) {
      this.counts[n] = new Map();
      this.contextTotals[n] = new Map();
      this.contextDiscounts[n] = new Map();
    }
  }

  get totalTokens(): number {
    return this.tokens;
  }

  observe(tokens: readonly string[], weight = 1): void {
    if (weight <= 0 || tokens.length === 0) return;
    this.tokens += tokens.length * weight;

    for (let i = 1; i < tokens.length; i++) {
      const prev = tokens[i - 1];
      const word = tokens[i];
      if (word === '<s>') continue;
      let left = this.leftContexts.get(word);
      if (!left) {
        left = new Set();
        this.leftContexts.set(word, left);
      }
      if (!left.has(prev)) {
        left.add(prev);
        this.totalDistinctBigrams += 1;
      }
    }

    for (let n = 1; n <= ORDER; n++) {
      const nominal = nominalDiscount(n);
      for (let i = 0; i + n <= tokens.length; i++) {
        const word = tokens[i + n - 1];
        if (word === '<s>') continue;
        const context = n === 1 ? '' : tokens.slice(i, i + n - 1).join(' ');
        let row = this.counts[n].get(context);
        if (!row) {
          row = new Map();
          this.counts[n].set(context, row);
        }
        const prevCount = row.get(word) ?? 0;
        const nextCount = prevCount + weight;
        row.set(word, nextCount);
        this.contextTotals[n].set(context, (this.contextTotals[n].get(context) ?? 0) + weight);
        if (n >= 2) {
          const prevD = clampedDiscount(prevCount, nominal);
          const nextD = clampedDiscount(nextCount, nominal);
          this.contextDiscounts[n].set(
            context,
            (this.contextDiscounts[n].get(context) ?? 0) - prevD + nextD,
          );
        }
      }
    }
  }

  score(context: readonly string[], word: string): number {
    return this.scoreWithOrder(context, word).score;
  }

  /** Normalized probability of `word` given `context`, including `'</s>'`. */
  probability(context: readonly string[], word: string): number {
    return this.scoreWithOrder(context, word).score;
  }

  /** The best next words, without the sentence marks. */
  topK(context: readonly string[], k: number): NgramPrediction[] {
    return this.rankCandidates(context, k, false);
  }

  /** The best next tokens including `'</s>'`, so phrase rollouts know when a clause ends. */
  topKWithEnd(context: readonly string[], k: number): NgramPrediction[] {
    return this.rankCandidates(context, k, true);
  }

  /** Words observed after any suffix of `context` (orders 2..5) that start with `prefix`. */
  matchingCandidates(context: readonly string[], prefix: string): string[] {
    if (!prefix || this.tokens === 0) return [];
    const found = new Set<string>();
    for (let n = Math.min(ORDER, context.length + 1); n >= 2; n--) {
      const row = this.counts[n].get(context.slice(context.length - (n - 1)).join(' '));
      if (!row) continue;
      for (const word of row.keys()) {
        if (!SENTENCE_MARKS.has(word) && word.startsWith(prefix)) found.add(word);
      }
    }
    return [...found];
  }

  /** All observed non-mark tokens that start with `prefix`. */
  vocabularyMatching(prefix: string): string[] {
    if (!prefix || this.tokens === 0) return [];
    const unigrams = this.counts[1].get('');
    if (!unigrams) return [];
    const out: string[] = [];
    for (const word of unigrams.keys()) {
      if (!SENTENCE_MARKS.has(word) && word.startsWith(prefix)) out.push(word);
    }
    return out;
  }

  private rankCandidates(
    context: readonly string[],
    k: number,
    includeEnd: boolean,
  ): NgramPrediction[] {
    if (k <= 0 || this.tokens === 0) return [];

    const candidates = new Set<string>();
    for (let n = Math.min(ORDER, context.length + 1); n >= 1; n--) {
      const key = n === 1 ? '' : context.slice(context.length - (n - 1)).join(' ');
      const row = this.counts[n].get(key);
      if (row) for (const word of row.keys()) candidates.add(word);
    }

    const out: (NgramPrediction & { order: number })[] = [];
    for (const word of candidates) {
      if (word === '<s>') continue;
      if (!includeEnd && SENTENCE_MARKS.has(word)) continue;
      const { score, order } = this.scoreWithOrder(context, word);
      if (score > 0) out.push({ word, score, order });
    }
    out.sort((a, b) => {
      if (b.score !== a.score) return b.score - a.score;
      if (b.order !== a.order) return b.order - a.order;
      return a.word < b.word ? -1 : a.word > b.word ? 1 : 0;
    });
    return out.slice(0, k).map(({ word, score }) => ({ word, score }));
  }

  private baseScore(word: string): number {
    const unigrams = this.counts[1].get('');
    const totalUnigrams = this.contextTotals[1].get('') ?? 0;
    if (!unigrams || totalUnigrams <= 0) return 0;
    const count = unigrams.get(word) ?? 0;
    if (count <= 0) return 0;

    const pMle = count / totalUnigrams;
    if (this.totalDistinctBigrams <= 0) return pMle;
    const distinctLeft = this.leftContexts.get(word)?.size ?? 0;
    const pCont = distinctLeft / this.totalDistinctBigrams;
    return CONTINUATION_WEIGHT * pCont + (1 - CONTINUATION_WEIGHT) * pMle;
  }

  private scoreWithOrder(
    context: readonly string[],
    word: string,
  ): { score: number; order: number } {
    if (this.tokens === 0 || word === '<s>') return { score: 0, order: 0 };

    let prob = this.baseScore(word);
    let matchedOrder = prob > 0 ? 1 : 0;
    const maxOrder = Math.min(ORDER, context.length + 1);

    for (let n = 2; n <= maxOrder; n++) {
      const key = context.slice(context.length - (n - 1)).join(' ');
      const total = this.contextTotals[n].get(key) ?? 0;
      if (total <= 0) continue;

      const count = this.counts[n].get(key)?.get(word) ?? 0;
      const discount = clampedDiscount(count, nominalDiscount(n));
      const discountSum = Math.max(0, this.contextDiscounts[n].get(key) ?? 0);
      const bow = discountSum / total;
      const direct = count > 0 ? Math.max(0, count - discount) / total : 0;
      prob = direct + bow * prob;
      if (count > 0) matchedOrder = n;
    }

    return { score: prob, order: matchedOrder };
  }
}
