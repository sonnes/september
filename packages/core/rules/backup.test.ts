import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";

import { DEFAULT_ACCESS } from "./access";
import {
  backupContents,
  backupContentsFrom,
  backupFileName,
  backupProblem,
  backupSummary,
  encodeBackup,
  parseBackup,
  storedBackupFrom,
  type SeptemberBackup,
} from "./backup.ts";
import { parseAgentCall } from "./agent/tools.ts";
import { presentSettings } from "./present/settings.ts";
import { PHRASE_TEXT_LIMIT } from "./records.ts";
import { PORTABLE_SETTING_KEYS } from "./settings.ts";

const validBackup = (): SeptemberBackup => ({
  format: "september-backup",
  formatVersion: 2,
  exportedAt: "2026-08-30T12:00:00.000Z",
  source: "web",
  appVersion: "0.1.0",
  settings: {
    setup: {
      id: "person-1",
      name: "Ravi",
      speakingStyle: "Plain and direct.",
      personalWords: "My cat is called Miso.",
      defaultModel: { service: "openrouter", model: "default/model" },
      suggestionsModel: { service: "openrouter", model: "suggestions/model" },
      autoSuggestions: true,
      autoPhrases: true,
      agentEnabled: true,
      access: DEFAULT_ACCESS,
    },
    speech: {
      provider: "elevenlabs",
      voiceId: "voice-1",
      modelId: "eleven_turbo_v2_5",
      stability: 0.5,
      similarity: 0.75,
      speed: 1,
    },
    dismissedIdeas: ["idea-1"],
    spaceModes: { family: "notes" },
    panel: { open: true, tab: "voice" },
    present: { tone: "cream", spoken: false },
  },
  spaces: [
    {
      id: "space-b",
      user_id: "person-1",
      title: "Work",
      created_at: 20,
      updated_at: 20,
    },
    {
      id: "space-a",
      user_id: "person-1",
      title: "Family",
      context: "People at home.",
      phrases_synced_count: 1,
      created_at: 10,
      updated_at: 15,
    },
  ],
  messages: [
    {
      id: "message-1",
      space_id: "space-a",
      user_id: "person-1",
      text: "Hello.",
      type: "user",
      created_at: 12,
    },
  ],
  agentMessages: [
    {
      id: "agent-1",
      space_id: "space-a",
      role: "assistant",
      content: "I can help with this space.",
      created_at: 16,
      updated_at: 16,
    },
  ],
  notes: [
    {
      id: "note-1",
      space_id: "space-a",
      name: "Visit",
      content: "Please bring Miso.",
      created_at: 13,
      updated_at: 14,
    },
  ],
  savedPhrases: [
    {
      id: "phrase-1",
      space_id: "space-a",
      text: "Give me a minute.",
      kind: "phrase",
      code: "gmm",
      pinned: true,
      created_at: 14,
      updated_at: 14,
    },
  ],
  usageEvents: [
    {
      id: "event-1",
      user_id: "person-1",
      event_type: "message_sent",
      timestamp: 15,
      data: { text_length: 6, keys_typed: 2 },
    },
  ],
});

describe("the portable September backup", () => {
  it.each([
    [false, true],
    [true, false],
    [false, false],
    [true, true],
  ])(
    "preserves independent automatic generation settings (%s, %s)",
    (autoSuggestions, autoPhrases) => {
      const backup = validBackup();
      Object.assign(backup.settings.setup!, { autoSuggestions, autoPhrases });
      expect(
        parseBackup(encodeBackup(backup)).backup.settings.setup,
      ).toMatchObject({
        autoSuggestions,
        autoPhrases,
      });
    },
  );

  it("defaults missing automatic generation settings to enabled", () => {
    const backup = validBackup();
    const setup = backup.settings.setup! as unknown as Record<string, unknown>;
    delete setup.autoSuggestions;
    delete setup.autoPhrases;
    expect(
      parseBackup(JSON.stringify(backup)).backup.settings.setup,
    ).toMatchObject({
      autoSuggestions: true,
      autoPhrases: true,
    });
  });

  it.each([
    ["system", "system"],
    ["elevenlabs", "elevenlabs"],
    ["dialogue", "elevenlabs"],
  ] as const)(
    "names the voice service of a %s voice in the setup, for older builds that require it",
    (provider, voiceService) => {
      const backup = validBackup();
      backup.settings.speech!.provider = provider;
      const written = JSON.parse(encodeBackup(backup)) as {
        settings: { setup: Record<string, unknown> };
      };
      expect(written.settings.setup.voiceService).toBe(voiceService);
      expect(parseBackup(encodeBackup(backup)).backup.settings.setup).toEqual(
        backup.settings.setup,
      );
    },
  );

  it("names a setup mode, for older builds that require it", () => {
    const written = JSON.parse(encodeBackup(validBackup())) as {
      settings: { setup: Record<string, unknown> };
    };
    expect(written.settings.setup.mode).toBe("free");
  });

  it("preserves the ElevenLabs Dialogue voice", () => {
    const backup = validBackup();
    backup.settings.speech!.provider = "dialogue";
    expect(
      parseBackup(encodeBackup(backup)).backup.settings.speech?.provider,
    ).toBe("dialogue");
  });

  it("preserves the model of the Dialogue voice", () => {
    const backup = validBackup();
    Object.assign(backup.settings.speech!, {
      provider: "dialogue",
      dialogueModelId: "eleven_v3_conversational",
    });
    expect(
      parseBackup(encodeBackup(backup)).backup.settings.speech?.dialogueModelId,
    ).toBe("eleven_v3_conversational");
  });

  it("reads a backup without a Dialogue model", () => {
    expect(
      parseBackup(encodeBackup(validBackup())).backup.settings.speech,
    ).not.toHaveProperty("dialogueModelId");
  });

  it("preserves a switched-off agent", () => {
    const backup = validBackup();
    backup.settings.setup!.agentEnabled = false;
    expect(
      parseBackup(encodeBackup(backup)).backup.settings.setup?.agentEnabled,
    ).toBe(false);
  });

  it("preserves the access profile of the setup", () => {
    const backup = validBackup();
    Object.assign(backup.settings.setup!, {
      access: { ...DEFAULT_ACCESS, input: "eyes", theme: "dark", dwellMs: 900 },
    });
    expect(
      parseBackup(encodeBackup(backup)).backup.settings.setup?.access,
    ).toEqual({ ...DEFAULT_ACCESS, input: "eyes", theme: "dark", dwellMs: 900 });
  });

  it("gives a backup made before the access profile the default profile", () => {
    expect(
      parseBackup(encodeBackup(validBackup())).backup.settings.setup?.access,
    ).toEqual(DEFAULT_ACCESS);
  });

  it("gives an older backup the cloud voice its setup named", () => {
    const backup = validBackup();
    (backup.settings.setup as unknown as Record<string, unknown>).voiceService = "elevenlabs";
    (backup.settings as unknown as Record<string, unknown>).speech = null;
    const { settings } = parseBackup(JSON.stringify(backup)).backup;
    expect(settings.speech?.provider).toBe("elevenlabs");
    expect(settings.setup).not.toHaveProperty("voiceService");
  });

  it("restores an older backup whose setup names a mode", () => {
    const backup = validBackup();
    (backup.settings.setup as unknown as Record<string, unknown>).mode = "advanced";
    const { settings } = parseBackup(JSON.stringify(backup)).backup;
    expect(settings.setup?.name).toBe("Ravi");
    expect(settings.setup).not.toHaveProperty("mode");
  });

  it("turns the agent on for a backup made before the agent switch", () => {
    const backup = validBackup();
    delete (backup.settings.setup as unknown as Record<string, unknown>)
      .agentEnabled;
    expect(
      parseBackup(JSON.stringify(backup)).backup.settings.setup?.agentEnabled,
    ).toBe(true);
  });

  it.each(["autoSuggestions", "autoPhrases", "agentEnabled"])(
    "rejects invalid %s values",
    (field) => {
      const backup = validBackup();
      Object.assign(backup.settings.setup!, { [field]: "false" });
      const parsed = parseBackup(JSON.stringify(backup));
      expect(parsed.backup.settings.setup).toBeNull();
      expect(parsed.skipped).toBeGreaterThan(0);
    },
  );

  it.each([1, 2])("restores legacy model settings in version %s", (formatVersion) => {
    const backup = validBackup();
    const setup = backup.settings.setup! as unknown as Record<string, unknown>;
    delete setup.defaultModel;
    delete setup.suggestionsModel;
    setup.writingService = "openrouter";
    setup.writingModel = "legacy/model";
    backup.spaces[0].user_id = "previous-owner";

    const parsed = parseBackup(JSON.stringify({ ...backup, formatVersion }));

    expect(parsed.skipped).toBe(0);
    expect(parsed.backup.settings.setup).toEqual({
      ...validBackup().settings.setup,
      defaultModel: { service: "openrouter", model: "legacy/model" },
      suggestionsModel: null,
    });
    expect(parsed.backup.spaces.every((space) => space.user_id === "person-1")).toBe(true);
  });

  it("restores a setup that names no model", () => {
    const backup = validBackup();
    const setup = backup.settings.setup! as unknown as Record<string, unknown>;
    delete setup.defaultModel;
    delete setup.suggestionsModel;

    const parsed = parseBackup(JSON.stringify(backup));

    expect(parsed.skipped).toBe(0);
    expect(parsed.backup.settings.setup).toEqual({
      ...validBackup().settings.setup,
      defaultModel: { service: "none", model: "" },
      suggestionsModel: null,
    });
  });

  it("defaults a missing Suggestions model to the default model", () => {
    const backup = validBackup();
    delete (backup.settings.setup! as unknown as Record<string, unknown>).suggestionsModel;
    const parsed = parseBackup(JSON.stringify(backup));
    expect(parsed.skipped).toBe(0);
    expect(parsed.backup.settings.setup?.suggestionsModel).toBeNull();
  });

  it.each([
    { writingService: "unknown", writingModel: "" },
    { writingService: "openrouter", writingModel: 42 },
  ])("rejects invalid legacy model settings: %j", (legacy) => {
    const backup = validBackup();
    const setup = backup.settings.setup! as unknown as Record<string, unknown>;
    delete setup.defaultModel;
    delete setup.suggestionsModel;
    Object.assign(setup, legacy);
    const parsed = parseBackup(JSON.stringify(backup));
    expect(parsed.backup.settings.setup).toBeNull();
    expect(parsed.skipped).toBe(1);
  });

  it("parses the fixture shared with the desktop backend", () => {
    const fixture = readFileSync(
      new URL("./fixtures/backup-v1.json", import.meta.url),
      "utf8",
    );

    expect(parseBackup(fixture)).toEqual({
      skipped: 0,
      backup: expect.objectContaining({
        formatVersion: 2,
        agentMessages: [],
        spaces: [expect.objectContaining({ id: "space-1" })],
        savedPhrases: [expect.objectContaining({ id: "phrase-1" })],
      }),
    });
  });

  it("parses a complete version-two backup", () => {
    expect(parseBackup(JSON.stringify(validBackup()))).toEqual({
      backup: validBackup(),
      skipped: 0,
    });
  });

  it("repairs the retired camera panel tab", () => {
    const backup = validBackup() as unknown as {
      settings: { panel: { open: boolean; tab: string } };
    };
    backup.settings.panel.tab = "camera";

    expect(parseBackup(JSON.stringify(backup)).backup.settings.panel).toEqual({
      open: true,
      tab: "phrases",
    });
  });

  it("encodes every collection in stable identifier order", () => {
    const { backup: parsed } = parseBackup(encodeBackup(validBackup()));

    expect(parsed.spaces.map((row) => row.id)).toEqual(["space-a", "space-b"]);
    expect(encodeBackup(parsed)).toBe(encodeBackup(parsed));
  });

  it("summarizes the private rows before replacement", () => {
    expect(backupSummary(validBackup())).toEqual({
      exportedAt: "2026-08-30T12:00:00.000Z",
      source: "web",
      spaces: 2,
      messages: 1,
      agentMessages: 1,
      notes: 1,
      savedPhrases: 1,
      usageEvents: 1,
    });
    expect(backupFileName(new Date("2026-08-30T23:59:59.000Z"))).toBe(
      "september-backup-2026-08-30.json",
    );
  });

  it("accepts every shared usage event type", () => {
    const backup = validBackup();
    backup.usageEvents = [
      "message_sent",
      "ai_generation",
      "tts_generation",
      "note_present",
      "note_export",
    ].map((event_type, index) => ({
      id: `event-${index}`,
      user_id: "person-1",
      event_type: event_type as never,
      timestamp: index,
      data: {},
    }));

    expect(parseBackup(JSON.stringify(backup)).backup.usageEvents).toHaveLength(
      5,
    );
  });

  it("drops a machine-local audio path from a message", () => {
    const raw = validBackup() as SeptemberBackup & {
      messages: Array<
        SeptemberBackup["messages"][number] & { audio_path?: string }
      >;
    };
    raw.messages[0].audio_path = "/private/audio/message.mp3";

    expect(
      parseBackup(JSON.stringify(raw)).backup.messages[0],
    ).not.toHaveProperty("audio_path");
  });

  it.each([
    [
      "wrong format",
      (backup: Record<string, unknown>) => (backup.format = "other"),
    ],
    [
      "future version",
      (backup: Record<string, unknown>) => (backup.formatVersion = 3),
    ],
    [
      "invalid source",
      (backup: Record<string, unknown>) => (backup.source = "keyboard"),
    ],
  ])("rejects a %s", (_label, change) => {
    const backup = validBackup() as unknown as Record<string, unknown>;
    change(backup);

    expect(() => parseBackup(JSON.stringify(backup))).toThrow();
  });

  it("keeps the first row and skips a repeated identifier", () => {
    const backup = validBackup();
    backup.messages.push({ ...backup.messages[0], text: "A second copy." });

    const parsed = parseBackup(JSON.stringify(backup));

    expect(parsed.backup.messages).toEqual([validBackup().messages[0]]);
    expect(parsed.skipped).toBe(1);
  });

  it("skips a child whose space is absent", () => {
    const backup = validBackup();
    backup.notes[0].space_id = "missing";

    const parsed = parseBackup(JSON.stringify(backup));

    expect(parsed.backup.notes).toEqual([]);
    expect(parsed.backup.messages).toHaveLength(1);
    expect(parsed.skipped).toBe(1);
  });

  it("skips an Agent tool row that could crash or bypass its approval card", () => {
    const missingFields = validBackup();
    missingFields.agentMessages[0] = {
      ...missingFields.agentMessages[0],
      role: "tool",
    };
    expect(parseBackup(JSON.stringify(missingFields))).toMatchObject({
      backup: { agentMessages: [] },
      skipped: 1,
    });

    const malformedProposal = validBackup();
    malformedProposal.agentMessages[0] = {
      ...malformedProposal.agentMessages[0],
      role: "tool",
      tool_call_id: "call-1",
      tool_name: "change_note",
      tool_arguments: '{"operation":"delete"}',
      tool_state: "pending",
    };
    expect(parseBackup(JSON.stringify(malformedProposal))).toMatchObject({
      backup: { agentMessages: [] },
      skipped: 1,
    });
  });

  it("restores a long phrase that the Agent can write", () => {
    const backup = validBackup();
    const text = "I would like to tell you about my week. ".repeat(20).trim();
    expect(
      parseAgentCall(
        "change_phrase",
        JSON.stringify({ operation: "create", text }),
      ),
    ).toMatchObject({ text });
    backup.savedPhrases[0].text = text;

    const parsed = parseBackup(encodeBackup(backup));

    expect(parsed.backup.savedPhrases.map((row) => row.text)).toEqual([text]);
    expect(parsed.skipped).toBe(0);
  });

  it("skips a phrase longer than any writer accepts", () => {
    const backup = validBackup();
    backup.savedPhrases[0].text = "a".repeat(PHRASE_TEXT_LIMIT + 1);

    const parsed = parseBackup(JSON.stringify(backup));

    expect(parsed.backup.savedPhrases).toEqual([]);
    expect(parsed.skipped).toBe(1);
  });

  it("restores Present with its sound on when the backup has no Present setting", () => {
    const backup = validBackup() as unknown as {
      settings: Record<string, unknown>;
    };
    delete backup.settings.present;

    const parsed = parseBackup(JSON.stringify(backup));

    expect(parsed.backup.settings.present).toEqual(presentSettings(undefined));
    expect(parsed.backup.settings.present.spoken).toBe(true);
  });

  it("skips the second of two space titles that resolve to one route", () => {
    const backup = validBackup();
    backup.spaces[1].title = "work!";

    const parsed = parseBackup(JSON.stringify(backup));

    expect(parsed.backup.spaces.map((row) => row.title)).toEqual(["Work"]);
    expect(parsed.skipped).toBeGreaterThan(0);
  });

  it("skips invalid timestamps and forgets invalid sound values", () => {
    const timestamp = validBackup();
    timestamp.spaces[0].updated_at = 19;
    const withoutSpace = parseBackup(JSON.stringify(timestamp));
    expect(withoutSpace.backup.spaces.map((row) => row.id)).toEqual([
      "space-a",
    ]);
    expect(withoutSpace.skipped).toBe(1);

    const sound = validBackup();
    sound.settings.speech!.speed = 3;
    const withoutSpeech = parseBackup(JSON.stringify(sound));
    expect(withoutSpeech.backup.settings.speech).toBeNull();
    expect(withoutSpeech.backup.settings.setup).toEqual(
      validBackup().settings.setup,
    );
    expect(withoutSpeech.skipped).toBe(1);
  });

  it("writes what the app holds without validating it", () => {
    const backup = validBackup();
    backup.settings.speech!.speed = 3;
    backup.spaces[0].updated_at = 19;

    const written = JSON.parse(encodeBackup(backup));

    expect(written.settings.speech.speed).toBe(3);
    expect(written.spaces.map((row: { id: string }) => row.id)).toEqual([
      "space-a",
      "space-b",
    ]);
  });

  it("gives invalid JSON a file-level error", () => {
    expect(() => parseBackup("not json")).toThrow(/valid JSON/i);
  });

  it("gives every row the owner that setup names", () => {
    const backup = validBackup();
    backup.spaces[0].user_id = "an-old-mac-login";
    backup.messages[0].user_id = "an-old-mac-login";
    backup.usageEvents[0].user_id = "an-old-mac-login";

    const { backup: parsed } = parseBackup(JSON.stringify(backup));

    expect(parsed.spaces.map((row) => row.user_id)).toEqual([
      "person-1",
      "person-1",
    ]);
    expect(parsed.messages[0].user_id).toBe("person-1");
    expect(parsed.usageEvents[0].user_id).toBe("person-1");
  });

  it("keeps the owner of every row when the backup carries no setup", () => {
    const backup = validBackup();
    backup.settings.setup = null;

    expect(parseBackup(JSON.stringify(backup)).backup.spaces[0].user_id).toBe(
      "person-1",
    );
  });

  it("orders identifiers by their text, not by the locale of the machine", () => {
    const backup = validBackup();
    backup.spaces[0].id = "B";
    backup.spaces[1].id = "a";
    backup.messages[0].space_id = "a";
    backup.notes[0].space_id = "a";
    backup.savedPhrases[0].space_id = "a";
    backup.agentMessages[0].space_id = "a";

    expect(
      parseBackup(encodeBackup(backup)).backup.spaces.map((row) => row.id),
    ).toEqual(["B", "a"]);
  });

  it("hands a repository the portable parts and nothing else", () => {
    expect(Object.keys(backupContents(validBackup()))).toEqual([
      "settings",
      "spaces",
      "messages",
      "agentMessages",
      "notes",
      "savedPhrases",
      "usageEvents",
    ]);
  });

  it("keeps the reason a file was refused, whoever gives it", () => {
    expect(backupProblem(new Error("The export date is invalid."))).toBe(
      "The export date is invalid.",
    );
    expect(backupProblem("backup panel tab is not supported")).toBe(
      "backup panel tab is not supported",
    );
    expect(backupProblem(new Error("  "))).toBe(
      "September could not use that file.",
    );
    expect(backupProblem(null)).toBe("September could not use that file.");
  });

  it("upgrades the shared version-one fixture when encoding it", () => {
    const fixture = readFileSync(
      new URL("./fixtures/backup-v1.json", import.meta.url),
      "utf8",
    );

    const encoded = encodeBackup(parseBackup(fixture).backup);
    expect(JSON.parse(encoded)).toMatchObject({
      formatVersion: 2,
      agentMessages: [],
    });
  });
});

describe("the rows of a store", () => {
  const contents = () => backupContents(validBackup());

  it("keep every portable setting by its stored key, and give it back", () => {
    const stored = storedBackupFrom(contents());
    expect(stored.settings).toEqual({
      setup: contents().settings.setup,
      speech: contents().settings.speech,
      "dismissed-ideas": ["idea-1"],
      "space-modes": { family: "notes" },
      "panel-open": { open: true, tab: "voice" },
      present: { tone: "cream", spoken: false },
    });
    expect(backupContentsFrom(stored, "someone-else")).toEqual(contents());
  });

  it("write only the keys that a store replaces on a restore", () => {
    const portable = new Set<string>(PORTABLE_SETTING_KEYS);
    for (const key of Object.keys(storedBackupFrom(contents()).settings)) {
      expect(portable.has(key)).toBe(true);
    }
  });

  it("store no setup and no speech that the backup does not hold", () => {
    const empty = contents();
    empty.settings.setup = null;
    empty.settings.speech = null;
    const stored = storedBackupFrom(empty);
    expect(Object.keys(stored.settings)).not.toContain("setup");
    expect(Object.keys(stored.settings)).not.toContain("speech");
    expect(backupContentsFrom(stored, "ravi").settings).toMatchObject({
      setup: null,
      speech: null,
    });
  });

  it("give a setup with no owner the user of the device", () => {
    const { id: _id, ...setup } = contents().settings.setup!;
    const read = backupContentsFrom({ ...storedBackupFrom(contents()), settings: { setup } }, "ravi");
    expect(read.settings.setup?.id).toBe("ravi");
  });

  it("fill the settings that a store never wrote with their defaults", () => {
    const read = backupContentsFrom({ ...storedBackupFrom(contents()), settings: {} }, "ravi");
    expect(read.settings).toMatchObject({
      setup: null,
      speech: null,
      dismissedIdeas: [],
      spaceModes: {},
    });
  });
});
