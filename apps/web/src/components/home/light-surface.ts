import type { CSSProperties } from 'react';

/**
 * The light theme tokens of `packages/ui/theme.css`, for the marketing pages,
 * which are light only. A wrapper with this style keeps the shared controls
 * inside it light when the app put `.dark` on the document.
 */
export const LIGHT_SURFACE = {
  colorScheme: 'light',
  '--background': 'var(--color-white)',
  '--foreground': 'var(--color-zinc-900)',
  '--card': 'var(--color-white)',
  '--card-foreground': 'var(--color-zinc-900)',
  '--popover': 'var(--color-white)',
  '--popover-foreground': 'var(--color-zinc-900)',
  '--primary': 'var(--color-indigo-600)',
  '--primary-foreground': 'var(--color-white)',
  '--brand': 'var(--color-indigo-600)',
  '--secondary': 'var(--color-zinc-100)',
  '--secondary-foreground': 'var(--color-indigo-600)',
  '--muted': 'var(--color-zinc-100)',
  '--muted-foreground': 'var(--color-zinc-600)',
  '--accent': 'var(--color-indigo-100)',
  '--accent-foreground': 'var(--color-indigo-600)',
  '--destructive': 'var(--color-red-600)',
  '--border': 'var(--color-zinc-200)',
  '--input': 'var(--color-zinc-500)',
  '--ring': 'var(--color-zinc-900)',
} as CSSProperties;
