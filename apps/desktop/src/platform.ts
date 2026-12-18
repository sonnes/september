/**
 * The Mac platform. Rust holds the rows in SQLite, the keys in the Keychain,
 * and the voices in the native audio engine. The shared screens reach this
 * object as `@platform/adapter`.
 */

import { Channel, convertFileSrc } from "@tauri-apps/api/core";
import { openUrl } from "@tauri-apps/plugin-opener";

import {
  InterruptedSpeech,
  type Platform,
  type PlatformStore,
} from "@september/app-ui/platform";
import { PORTABLE_SETTING_KEYS } from "@september/core/rules/settings";
import { usageSince } from "@september/core/rules/usage-summary";
import type { SpeechSettings } from "@september/core/rules/voice";

import packageMetadata from "../package.json";
import { call, callRaw } from "./commands";
import { fileSettings } from "./rules/voice-file";

/** The Mac store, with one read of many settings under one storage lock. */
export const store: PlatformStore & {
  getSettings(keys: readonly string[]): Promise<Record<string, unknown>>;
} = {
  getSetting: async <T,>(key: string) =>
    ((await call("setting_get", { request: { key } })) as T | null) ?? null,
  /** Each key of `keys`, with null for a key that holds no value. */
  async getSettings(keys) {
    const found = await call("settings_get_many", { request: { keys } });
    return Object.fromEntries(keys.map((key) => [key, found[key] ?? null]));
  },
  putSetting: async (key, value) => {
    await call("setting_put", { request: { key, value } });
  },
  listSpaces: (user_id) => call("space_list", { request: { user_id } }),
  getSpace: (id) => call("space_get", { request: { id } }),
  putSpace: (space) => call("space_put", { request: space }),
  patchSpace: (patch) => call("space_patch", { request: patch }),
  deleteSpace: (id) => call("space_delete", { request: { id } }),
  listMessages: (spaceId) =>
    call("message_list", { request: { space_id: spaceId ?? null } }),
  getMessage: (id) => call("message_get", { request: { id } }),
  putMessage: (message) => call("message_put", { request: message }),
  deleteMessage: (id) => call("message_delete", { request: { id } }),
  listAgentMessages: (space_id) => call("agent_message_list", { request: { space_id } }),
  putAgentMessage: (message) => call("agent_message_put", { request: message }),
  updateAgentToolState: (id, expected, state, content, updated_at) =>
    call("agent_tool_state", { request: { id, expected, state, content, updated_at } }),
  listNotes: (spaceId) => call("note_list", { request: { space_id: spaceId ?? null } }),
  getNote: (id) => call("note_get", { request: { id } }),
  putNote: (note) => call("note_put", { request: note }),
  deleteNote: (id) => call("note_delete", { request: { id } }),
  listPhrases: (spaceId) => call("phrase_list", { request: { space_id: spaceId ?? null } }),
  putPhrase: (phrase) => call("phrase_put", { request: phrase }),
  deletePhrase: (id) => call("phrase_delete", { request: { id } }),
  replaceAiPhrases: (space_id, phrases) =>
    call("phrase_replace_ai", { request: { space_id, phrases } }),
  putUsageEvent: async (event) => {
    await call("analytics_put", { request: event });
  },
  listUsageEvents: (user_id, start_at, end_at) =>
    call("analytics_list", {
      request: { user_id, start_at, end_at, since: usageSince(Date.now()) },
    }),
  exportBackup: () =>
    call("backup_export", {
      request: { settingKeys: PORTABLE_SETTING_KEYS, usageSince: usageSince(Date.now()) },
    }),
  importBackup: (contents) =>
    call("backup_import", { request: { contents, settingKeys: PORTABLE_SETTING_KEYS } }),
};

/** The multipart body as raw bytes, with the boundary in its content type. */
async function rawForm(form: FormData): Promise<{ bytes: Uint8Array; contentType: string }> {
  const request = new Request("http://ipc.localhost", { method: "POST", body: form });
  const contentType = request.headers.get("content-type");
  if (!contentType) throw new Error("Could not prepare the voice samples.");
  return { bytes: new Uint8Array(await request.arrayBuffer()), contentType };
}

/** Typed as the interface, so shared code sees every optional member. */
export const platform: Platform = {
  app: { source: "desktop", version: packageMetadata.version },
  store,
  voice: {
    systemName: "macOS system voice",
    systemDescription: "Built into macOS. Free, and it works without a network.",
    // The native voice reports each word as its sound begins.
    speakSystem: (text, speed, onWord) =>
      call("speech_system", {
        request: { text, speed },
        onWord: new Channel<number>((index) => onWord?.(index)),
      }),
    // Rust plays the sound, and a stop goes through `stop`, so the signal is not sent.
    async stream(text, voice, dialogueParts, _signal, settings: SpeechSettings) {
      const heard = await call("speech_stream", {
        request: {
          text,
          voice: { ...voice, fileSettings: fileSettings(settings, "live") },
          ...(dialogueParts ? { dialogueParts } : {}),
        },
      });
      if (heard.interrupted) throw new InterruptedSpeech(heard.interrupted);
      return { fromCache: heard.from_cache, latencyMs: heard.latency_ms };
    },
    stop: () => call("speech_native_stop"),
    async synthesize(text, voice, settings: SpeechSettings) {
      const { path } = await call("speech_synthesize", {
        request: { text, voice: { ...voice, fileSettings: fileSettings(settings, "file") } },
      });
      return (await fetch(convertFileSrc(path))).blob();
    },
  },
  providers: {
    status: () => call("provider_status"),
    connect: (provider, key) => call("provider_connect", { request: { provider, key } }),
    async connectOpenRouter(signal) {
      signal.throwIfAborted();
      const requestId = crypto.randomUUID();
      const cancel = () => {
        call("openrouter_cancel", { request: { requestId } }).catch((reason: unknown) =>
          console.warn("September could not cancel the OpenRouter sign-in.", reason),
        );
      };
      signal.addEventListener("abort", cancel, { once: true });
      try {
        return await call("openrouter_connect", { request: { requestId } });
      } finally {
        signal.removeEventListener("abort", cancel);
      }
    },
    forget: (provider) => call("provider_forget", { request: { provider } }),
    voices: () => call("provider_voices"),
    quota: () => call("provider_quota"),
    async cloneVoice(form) {
      const { bytes, contentType } = await rawForm(form);
      return callRaw("provider_clone_voice", bytes, {
        "content-type": contentType,
      });
    },
  },
  writing: {
    async openrouter() {
      const { baseUrl, token } = await call("writing_proxy");
      return { baseUrl, key: token };
    },
    apple: {
      status: () => call("apfel_status"),
      async endpoint() {
        const { appleUrl, token } = await call("writing_proxy");
        return { baseUrl: appleUrl, key: token };
      },
    },
  },
  device: {
    // A name that cannot be read is no name. The rows then belong to the local user.
    async identity() {
      const unread = (reason: unknown) => {
        console.error("September could not read the name of the Mac user.", reason);
        return null;
      };
      const [name, userId] = await Promise.all([
        call("user_name").catch(unread),
        call("user_id").catch(unread),
      ]);
      return { name: name ?? "", userId };
    },
    openInBrowser: (url) =>
      openUrl(url).catch((reason: unknown) =>
        console.error("September could not open the address in the browser.", reason),
      ),
    outputs: {
      list: () => call("audio_outputs"),
      current: () => call("audio_output"),
      choose: (uid) => call("audio_output_set", { request: { uid } }),
    },
    fullScreen: (on) => call("panel_present", { request: { on } }),
    // Copies each note as a Markdown file into `~/Documents/September`, where
    // September Keyboard shows it in Write.
    copyNotesToKeyboard: () => call("notes_export"),
    virtualMicrophone: {
      status: () => call("virtual_microphone_status"),
      start: () => call("virtual_microphone_start"),
      stop: () => call("virtual_microphone_stop"),
    },
  },
  capabilities: { eyeTracker: true, floatingPanel: true },
};
