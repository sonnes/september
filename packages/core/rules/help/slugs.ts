/**
 * The route slugs of the Help guides.
 *
 * A route checks a guide address against this short list, so the app does not
 * load the whole catalog before Help opens. A test keeps it equal to the slugs
 * of `HELP_GUIDES` in `catalog.ts`.
 */
export const HELP_GUIDE_SLUGS: readonly string[] = [
  "set-up-september",
  "choose-how-you-use-september",
  "use-eye-gaze",
  "use-switch-scanning",
  "speak-your-first-message",
  "learn-the-talk-screen",
  "choose-browser-or-mac-app",
  "use-word-and-sentence-suggestions",
  "save-a-phrase",
  "use-phrase-codes",
  "find-and-replay-an-earlier-message",
  "create-and-switch-spaces",
  "tell-september-about-a-space",
  "prepare-a-note",
  "read-or-present-a-note",
  "export-text-audio-or-video",
  "choose-and-preview-a-voice",
  "clone-a-voice",
  "choose-writing-help",
  "connect-openrouter-or-elevenlabs",
  "speak-into-facetime-or-zoom",
  "set-up-the-floating-keyboard",
  "grant-accessibility-permission",
  "use-the-input-bar-and-shortcut-panels",
  "understand-what-stays-on-the-device",
  "understand-what-connected-services-receive",
  "back-up-or-restore-your-data",
  "review-typing-saved-and-service-use",
  "fix-missing-sound",
  "restore-missing-suggestions",
  "reconnect-a-service",
  "restore-the-microphone",
  "make-the-floating-keyboard-type",
  "get-more-help",
];

const SLUGS = new Set(HELP_GUIDE_SLUGS);

/** Whether a slug names a guide of the catalog. */
export const isHelpGuideSlug = (slug: string): boolean => SLUGS.has(slug);
