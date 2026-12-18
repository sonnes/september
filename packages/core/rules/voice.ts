/**
 * The ElevenLabs voice models and the sound presets of the Talk rail.
 *
 * The values follow the ElevenLabs documentation, read on 2026-09-25.
 * Turbo v2.5 is deprecated, and Flash v2.5 replaces it. Eleven v3 has no
 * similarity setting, and it takes three stability modes, not a range.
 */

import { matchesWords } from "./pick.ts";
import { SERVICE_NAMES } from "./services.ts";
import { sentencesOf } from "./spoken-word.ts";

export const DEFAULT_VOICE_MODEL = "eleven_flash_v2_5";

/** The voices a message speaks with: the system voice, an ElevenLabs file, or the Dialogue voice. */
export const SPEECH_SERVICES = ["system", "elevenlabs", "dialogue"] as const;

export type SpeechService = (typeof SPEECH_SERVICES)[number];

/**
 * Who speaks, as the person chooses it. The Dialogue voice is ElevenLabs with
 * expressive audio tags on, so it is not a choice of its own.
 */
export type Speaker = Exclude<SpeechService, "dialogue">;

/** One service that speaks, as a choice shows it. */
export interface SpeechServiceChoice {
  value: Speaker;
  label: string;
  description: string;
}

/** The services that speak, in order. `systemVoice` describes the voice of this platform. */
export function speechServices(systemVoice: string): readonly SpeechServiceChoice[] {
  return [
    { value: "system", label: SERVICE_NAMES.system, description: systemVoice },
    {
      value: "elevenlabs",
      label: SERVICE_NAMES.elevenlabs,
      description: "Cloud service. Natural voices, and you can clone a voice.",
    },
  ];
}

/** Who speaks with a saved service. */
export const speakerOf = (provider: SpeechService): Speaker =>
  provider === "dialogue" ? "elevenlabs" : provider;

/** Whether the voice reads audio tags such as [laughs] and [sighs]: the Dialogue voice does. */
export const hasAudioTags = (settings: Pick<SpeechSettings, "provider">): boolean =>
  settings.provider === "dialogue";

/** The service that turns the expressive audio tags of ElevenLabs on or off. */
export const withAudioTags = (on: boolean): Pick<SpeechSettings, "provider"> => ({
  provider: on ? "dialogue" : "elevenlabs",
});

/** The service for a choice of who speaks. ElevenLabs keeps its audio tags. */
export const providerFor = (speaker: Speaker, current: SpeechService): SpeechService =>
  speaker === "elevenlabs" && current === "dialogue" ? "dialogue" : speaker;

/** Everything that shapes the sound. All of it names the audio file. */
export interface SpeechSettings {
  provider: SpeechService;
  voiceId: string | null;
  modelId: string;
  /** The model of the Dialogue voice: Eleven v3 or Eleven v3 Conversational. */
  dialogueModelId?: string;
  stability: number;
  similarity: number;
  speed: number;
}

/** The settings before the user chooses a voice. */
export const DEFAULT_SPEECH: SpeechSettings = {
  provider: "system",
  voiceId: null,
  modelId: DEFAULT_VOICE_MODEL,
  stability: 0.5,
  similarity: 0.75,
  speed: 1,
};

/**
 * The models of the Voice tab, fastest first. `credits` is the ElevenLabs
 * quota that one character costs.
 */
export const VOICE_MODELS = [
  { id: "eleven_flash_v2_5", name: "Eleven Flash v2.5", note: "Fastest", credits: 0.5 },
  { id: "eleven_multilingual_v2", name: "Eleven Multilingual v2", note: "Best quality", credits: 1 },
  { id: "eleven_v3", name: "Eleven v3", note: "Most expressive", credits: 1 },
] as const;

/** The first model of the ElevenLabs Dialogue voice, and the model of its files. */
export const DIALOGUE_MODEL = "eleven_v3";

/** The realtime Eleven v3 model. ElevenLabs serves it on the dialogue socket. */
export const CONVERSATIONAL_MODEL = "eleven_v3_conversational";

/** The models of the Dialogue voice. */
export const DIALOGUE_MODELS = [
  { id: DIALOGUE_MODEL, name: "Eleven v3", note: "Most expressive", credits: 1 },
  {
    id: CONVERSATIONAL_MODEL,
    name: "Eleven v3 Conversational",
    note: "Starts to speak sooner",
    credits: 1,
  },
] as const;

/** A saved Dialogue model, or Eleven v3 for a missing or other model. */
export const dialogueModelFrom = (id: string | null | undefined): string =>
  DIALOGUE_MODELS.some((model) => model.id === id) ? id! : DIALOGUE_MODEL;

/** ElevenLabs keeps a dialogue request reliable up to this many characters. */
const DIALOGUE_LIMIT = 2000;

/**
 * The text in parts that one dialogue request each can hold.
 *
 * A part ends at a sentence end. A sentence longer than the limit ends at the last space before the limit, or
 * at the limit when it has no space.
 */
export function dialogueParts(text: string, limit = DIALOGUE_LIMIT): string[] {
  const pieces = sentencesOf(text).flatMap((sentence) => {
    const out: string[] = [];
    let rest = sentence;
    while (rest.length > limit) {
      const space = rest.lastIndexOf(" ", limit);
      const cut = space > 0 ? space : limit;
      out.push(rest.slice(0, cut).trim());
      rest = rest.slice(cut).trim();
    }
    if (rest) out.push(rest);
    return out;
  });

  const parts: string[] = [];
  for (const piece of pieces) {
    const last = parts.length - 1;
    if (last >= 0 && parts[last].length + 1 + piece.length <= limit) {
      parts[last] = `${parts[last]} ${piece}`;
    } else {
      parts.push(piece);
    }
  }
  return parts;
}

const REPLACED: Record<string, string> = {
  eleven_turbo_v2_5: "eleven_flash_v2_5",
  eleven_turbo_v2: "eleven_flash_v2",
};

/** Eleven Flash v2 is not offered, but a saved Turbo v2 voice speaks with it. */
const UNLISTED_MODELS = [{ id: "eleven_flash_v2", credits: 0.5 }] as const;

/** A saved model id, with a deprecated model read as its replacement. */
export const voiceModelFrom = (id: string): string => REPLACED[id] ?? id;

/** Estimated quota credits for one ElevenLabs speech request, or nothing for a model with no known rate. */
export function elevenLabsCredits(text: string, model: string): number | undefined {
  const id = voiceModelFrom(model);
  const rate = [...VOICE_MODELS, ...DIALOGUE_MODELS, ...UNLISTED_MODELS].find((one) => one.id === id)?.credits;
  return rate === undefined ? undefined : Math.ceil(text.length * rate);
}

/** The Eleven v3 models have no similarity setting. */
export const hasSimilarity = (modelId: string): boolean =>
  !DIALOGUE_MODELS.some((model) => model.id === modelId);

/** The three stability modes of Eleven v3, in the words of ElevenLabs. */
export const V3_STABILITY = [
  { label: "Robust", value: 1 },
  { label: "Natural", value: 0.5 },
  { label: "Creative", value: 0 },
] as const;

/** A stability value the model accepts. An Eleven v3 model takes one of three modes. */
export function stabilityFor(modelId: string, stability: number): number {
  if (hasSimilarity(modelId)) return stability;
  return V3_STABILITY.reduce((near, mode) =>
    Math.abs(mode.value - stability) < Math.abs(near.value - stability)
      ? mode
      : near,
  ).value;
}

/** The values that one cloud request carries. */
export interface CloudSound {
  modelId: string;
  stability: number;
  similarity: number;
  speed: number;
}

/**
 * The model and the values that a cloud voice speaks with.
 *
 * The Dialogue voice has no speed. It speaks live with its chosen model, and
 * it makes a file with Eleven v3, because ElevenLabs serves Eleven v3
 * Conversational only on the dialogue socket and a file comes from the
 * text-to-speech endpoint.
 */
export function cloudSound(settings: SpeechSettings, use: "live" | "file"): CloudSound {
  const dialogue = settings.provider === "dialogue";
  const modelId = !dialogue
    ? settings.modelId
    : use === "file"
      ? DIALOGUE_MODEL
      : dialogueModelFrom(settings.dialogueModelId);
  return {
    modelId,
    stability: stabilityFor(modelId, settings.stability),
    similarity: settings.similarity,
    speed: dialogue ? 1 : settings.speed,
  };
}

export type ExpressionKey = "steady" | "natural" | "expressive";

/**
 * The presets. Each one sets the stability and keeps the model. On Eleven v3,
 * each one takes one of the three stability modes.
 */
export const EXPRESSIONS: readonly {
  key: ExpressionKey;
  label: string;
  stability: number;
  v3Stability: number;
}[] = [
  { key: "steady", label: "Steady", stability: 0.75, v3Stability: 1 },
  { key: "natural", label: "Natural", stability: 0.5, v3Stability: 0.5 },
  { key: "expressive", label: "Expressive", stability: 0.35, v3Stability: 0 },
];

const PRESET_SIMILARITY = 0.75;

export interface VoiceSound {
  modelId: string;
  stability: number;
  similarity: number;
}

/** The stability and similarity of one preset on one model. */
export function expressionSound(
  key: ExpressionKey,
  modelId: string = DEFAULT_VOICE_MODEL,
): Omit<VoiceSound, "modelId"> {
  const preset = EXPRESSIONS.find((one) => one.key === key)!;
  return {
    stability: hasSimilarity(modelId) ? preset.stability : preset.v3Stability,
    similarity: PRESET_SIMILARITY,
  };
}

/**
 * The preset that makes this sound, or `custom` when none does. Eleven v3 has
 * no similarity, so only its stability counts.
 */
export function expressionOf(sound: VoiceSound): ExpressionKey | "custom" {
  const preset = EXPRESSIONS.find(({ key }) => {
    const one = expressionSound(key, sound.modelId);
    return (
      one.stability === sound.stability &&
      (!hasSimilarity(sound.modelId) || one.similarity === sound.similarity)
    );
  });
  return preset?.key ?? "custom";
}

/** An account voice as the voice list reads it. */
export interface ListedVoice {
  id: string;
  name: string;
  /** `premade`, `cloned`, `generated`, `professional`, and more, from ElevenLabs. */
  category?: string | null;
  /** True for a voice the user made. A library voice they added is false. */
  is_owner?: boolean | null;
}

export type VoiceGroup =
  | "Yours"
  | "Heard lately"
  | "From the library"
  | "ElevenLabs voices";

/** One row of the voice list: a short name, its description, and a group. */
export interface VoiceRow {
  id: string;
  name: string;
  detail?: string;
  group: VoiceGroup;
}

const HEARD_LIMIT = 3;
const MADE_CATEGORIES = new Set(["cloned", "generated"]);

/**
 * Where a voice came from.
 *
 * ElevenLabs sets `is_owner` on a voice the user cloned or designed. A
 * professional voice added from the library has `is_owner: false`, so the
 * category alone does not say whose it is. An older answer without
 * `is_owner` falls back to the category.
 */
function sourceOf(voice: ListedVoice): Exclude<VoiceGroup, "Heard lately"> {
  const mine = voice.is_owner ?? MADE_CATEGORIES.has(voice.category ?? "");
  if (mine) return "Yours";
  return voice.category === "premade" ? "ElevenLabs voices" : "From the library";
}

/** The groups after Heard lately, in order. */
const LATER_GROUPS = ["From the library", "ElevenLabs voices"] as const;

/**
 * The voice list in the order the Voice screen shows it.
 *
 * The voices the user made come first, then the voices heard lately, newest
 * first, then the voices added from the library, then the stock ElevenLabs
 * voices. Each group other than Heard lately is sorted by name. ElevenLabs
 * names many voices "Name - description", so the description moves to a
 * second line.
 */
export function voiceRows<V extends ListedVoice>(
  voices: readonly V[],
  heard: readonly string[],
): (VoiceRow & { voice: V })[] {
  const row = (voice: V, group: VoiceGroup) => {
    const [name, ...rest] = voice.name.split(/\s+[-–—]\s+/);
    const detail = rest.join(" - ");
    return detail
      ? { id: voice.id, name, detail, group, voice }
      : { id: voice.id, name: voice.name, group, voice };
  };
  const byName = (a: V, b: V) => a.name.localeCompare(b.name);

  const own = voices.filter((voice) => sourceOf(voice) === "Yours");
  const recent = heard
    .map((id) => voices.find((voice) => voice.id === id))
    .filter((voice): voice is V => !!voice && !own.includes(voice));
  const rest = voices.filter((voice) => !own.includes(voice) && !recent.includes(voice));

  return [
    ...[...own].sort(byName).map((voice) => row(voice, "Yours")),
    ...recent.map((voice) => row(voice, "Heard lately")),
    ...LATER_GROUPS.flatMap((group) =>
      rest
        .filter((voice) => sourceOf(voice) === group)
        .sort(byName)
        .map((voice) => row(voice, group)),
    ),
  ];
}

/** The voices heard lately, with the one heard now first. */
export const heardVoices = (heard: readonly string[], id: string): string[] =>
  [id, ...heard.filter((one) => one !== id)].slice(0, HEARD_LIMIT);

/** The speeds a cloud voice takes. */
export const SPEED_RANGE = { min: 0.7, max: 1.2 } as const;

/** The sentence that Hear it says. */
export const VOICE_SAMPLE_TEXT = "This is how I sound today.";

/**
 * The rows that a voice list shows for a search, in the order of `voiceRows`.
 *
 * The list shows the voices of the account: every category except the
 * ElevenLabs stock voices (`premade`). A search also shows the stock voices
 * that match it. An account with no voices of its own shows the stock voices.
 * The chosen voice shows without a search, so the list never hides the choice.
 * Each voice shows once.
 */
export function voiceList<V extends ListedVoice>(
  voices: readonly V[],
  heard: readonly string[],
  query: string,
  chosen?: string | null,
): (VoiceRow & { voice: V })[] {
  return voiceRows(shownVoices(voices, query, chosen), heard);
}

function shownVoices<V extends ListedVoice>(
  voices: readonly V[],
  query: string,
  chosen?: string | null,
): V[] {
  const seen = new Set<string>();
  const unique = voices.filter((voice) => {
    if (!voice.id || seen.has(voice.id)) return false;
    seen.add(voice.id);
    return true;
  });
  const own = unique.filter((voice) => voice.category !== "premade");
  const searched = query.trim() !== "";
  return unique.filter(
    (voice) =>
      matchesWords(voice.name, query) &&
      (own.length === 0 || searched || own.includes(voice) || voice.id === chosen),
  );
}
