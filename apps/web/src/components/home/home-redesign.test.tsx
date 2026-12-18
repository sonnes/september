import React, { act } from 'react';

import { APP_NAV } from '@september/app-ui/navigation';
import { rows } from '@september/app-ui/test/platform';
import { DEFAULT_DRAFT } from '@september/core/rules/onboarding';
import { MOODS } from '@september/core/rules/moods';
import { SETTINGS } from '@september/core/rules/settings';
import { type Root, createRoot } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { HomePage } from '../../pages/home';
import { AGENT_DEMO_ASKS, AgentSection } from './agent-section';
import { ExpressionSection } from './expression-section';
import { Footer } from './footer';
import { HeroSection } from './hero-section';
import { LiveDemoSection } from './live-demo-section';
import { NOTE_SENTENCES, NotesSection, PRESENT_CHUNKS } from './notes-section';
import { PhraseCodesSection, matchDemoCode } from './phrase-codes-section';
import { VoiceSection } from './voice-section';

vi.mock('@tanstack/react-router', () => ({
  Link: ({
    children,
    to,
    ...props
  }: React.AnchorHTMLAttributes<HTMLAnchorElement> & { to: string }) => (
    <a href={to} {...props}>
      {children}
    </a>
  ),
}));

const demoSpeech = vi.hoisted(() => ({
  speak: vi.fn(),
  speakSequence: vi.fn(),
  stopSequence: vi.fn(),
  listVoices: vi.fn(),
}));
vi.mock('./use-demo-speech', () => ({ useDemoSpeech: () => demoSpeech }));

let container: HTMLDivElement;
let root: Root;

beforeEach(() => {
  vi.clearAllMocks();
  demoSpeech.listVoices.mockResolvedValue([
    { id: 'voice-1', name: 'Samantha', language: 'en-US' },
    { id: 'voice-2', name: 'Daniel', language: 'en-GB' },
  ]);
  container = document.createElement('div');
  document.body.appendChild(container);
  root = createRoot(container);
});

afterEach(() => {
  act(() => root.unmount());
  container.remove();
});

function render(ui: React.ReactElement) {
  act(() => root.render(ui));
}

async function renderAsync(ui: React.ReactElement) {
  await act(async () => root.render(ui));
}

function typeInto(textarea: HTMLTextAreaElement, value: string) {
  const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!;
  act(() => {
    setter.call(textarea, value);
    textarea.dispatchEvent(new Event('input', { bubbles: true }));
  });
}

function click(element: Element) {
  act(() => element.dispatchEvent(new MouseEvent('click', { bubbles: true })));
}

function button(label: string): HTMLButtonElement {
  return [...container.querySelectorAll('button')].find(
    candidate => candidate.textContent?.trim() === label
  )!;
}

describe('Talk demo', () => {
  const speakingCard = () => container.querySelector('[role="region"][aria-label="Speaking"]');

  it('speaks a composed message and clears the composer', () => {
    render(<LiveDemoSection />);
    const composer = container.querySelector('textarea')!;
    typeInto(composer, 'Hello there');
    click(button('Speak'));

    expect(demoSpeech.speakSequence.mock.calls[0]?.[0]).toEqual(['Hello there']);
    expect(composer.value).toBe('');
  });

  it('shows the sentence that plays below the messages until the voice ends', () => {
    render(<LiveDemoSection />);
    typeInto(container.querySelector('textarea')!, 'Hello there');
    click(button('Speak'));

    const card = speakingCard();
    expect(card?.textContent).toContain('Hello there');
    const messages = container.querySelector('[aria-label="Messages"]');
    expect(Boolean(messages && card && messages.compareDocumentPosition(card) & Node.DOCUMENT_POSITION_FOLLOWING)).toBe(true);

    act(() => demoSpeech.speakSequence.mock.calls[0]?.[1]?.onDone?.());
    expect(speakingCard()).toBeNull();
  });

  it('stops the voice with Stop', () => {
    render(<LiveDemoSection />);
    typeInto(container.querySelector('textarea')!, 'Hello there');
    click(button('Speak'));
    click(button('Stop'));

    expect(demoSpeech.stopSequence).toHaveBeenCalled();
    expect(speakingCard()).toBeNull();
  });

  it('speaks a past message again with a press on it', () => {
    render(<LiveDemoSection />);
    const row = [...container.querySelectorAll('button')].find(one =>
      one.textContent?.startsWith('Speak again: That reminds me.')
    )!;
    click(row);

    expect(demoSpeech.speakSequence.mock.calls[0]?.[0]).toEqual(['That reminds me.']);
  });

  it('shows only the rows that hold the typed words', () => {
    render(<LiveDemoSection />);
    typeInto(container.querySelector('textarea')!, 'feeling');

    const rows = [...container.querySelectorAll('[data-source]')];
    expect(
      rows.map(row => row.querySelector('[aria-label^="Speak "]')?.getAttribute('aria-label'))
    ).toEqual(['Speak I had a feeling about that.']);
  });

  it('leaves two rows for the hint in the lede', () => {
    render(<LiveDemoSection />);
    typeInto(container.querySelector('textarea')!, 'I ha');

    const rows = [...container.querySelectorAll('[data-source]')];
    expect(
      rows.map(row => row.querySelector('[aria-label^="Speak "]')?.getAttribute('aria-label'))
    ).toEqual(['Speak I have a better idea.', 'Speak I had a feeling about that.']);
  });

  it('seeds the transcript with the sentence the history row offers', () => {
    render(<LiveDemoSection />);

    expect(container.textContent).toContain('That reminds me.');
    expect(container.querySelector('[data-source="history"]')).toBeTruthy();
  });

  it('replaces the draft with a row that contains the typed words', () => {
    render(<LiveDemoSection />);
    const composer = container.querySelector('textarea')!;
    typeInto(composer, 'feeling');
    const tokens = container.querySelectorAll('[data-source] button:not([aria-label])');
    click(tokens[tokens.length - 1]);

    expect(composer.value).toBe('I had a feeling about that. ');
  });
});

describe('phrase and space demo', () => {
  it('matches only a live trailing phrase code', () => {
    expect(matchDemoCode('Actually, cm')).toEqual({ code: 'cm', phrase: 'I’ve changed my mind.' });
    expect(matchDemoCode('CM')).toEqual({ code: 'cm', phrase: 'I’ve changed my mind.' });
    expect(matchDemoCode('cm ')).toBeUndefined();
    expect(matchDemoCode('typing')).toBeUndefined();
  });

  it('matches codes from the selected space', () => {
    expect(matchDemoCode('wood', 3)).toEqual({
      code: 'wood',
      phrase: 'Anyone have wood for sheep?',
    });
    expect(matchDemoCode('wood', 0)).toBeUndefined();
    expect(matchDemoCode('cm', 3)).toBeUndefined();
  });

  it('offers a two-letter code in the placeholder on load', () => {
    render(<PhraseCodesSection />);

    const offered = container.querySelector('textarea')?.placeholder.split(' ').at(-1) ?? '';
    expect(offered).toHaveLength(2);
    expect(matchDemoCode(offered)).toBeDefined();
  });

  it('shares the Friends phrases with the Talk demo', () => {
    render(<PhraseCodesSection />);
    click(button('Friends'));

    expect(button('I have a better idea.')).toBeTruthy();
    expect(matchDemoCode('pt', 1)).toEqual({ code: 'pt', phrase: 'Plot twist!' });
  });

  it('expands a phrase code in the composer', () => {
    render(<PhraseCodesSection />);
    const composer = container.querySelector('textarea')!;
    typeInto(composer, 'Actually, cm');
    const tokens = container.querySelectorAll('[data-source="code"] button:not([aria-label])');
    click(tokens[tokens.length - 1]);

    expect(composer.value).toBe('Actually, I’ve changed my mind. ');
  });

  it('uses the selected space phrases in the composer and speech service', () => {
    render(<PhraseCodesSection />);
    click(button('Game night'));
    expect(button('Game night').getAttribute('aria-pressed')).toBe('true');

    click(button('Anyone have wood for sheep?'));
    expect(container.querySelector('textarea')?.value).toBe('Anyone have wood for sheep? ');
    click(button('Speak'));

    expect(demoSpeech.speak).toHaveBeenCalledWith('Anyone have wood for sheep?');
  });
});

describe('expression demo', () => {
  it('shows a line with the tags of the chosen mood', () => {
    render(<ExpressionSection />);
    for (const mood of MOODS) {
      const key = container.querySelector<HTMLButtonElement>(`button[aria-label="${mood.label}"]`)!;
      click(key);

      expect(key.getAttribute('aria-pressed')).toBe('true');
      const tags = [...container.querySelectorAll('[data-tag]')].map(tag => tag.textContent);
      expect(tags.length).toBeGreaterThan(0);
      expect(tags.every(tag => mood.tags.includes(tag!))).toBe(true);
    }
  });

  it('keeps the same words under every mood', () => {
    render(<ExpressionSection />);
    const words = new Set<string>();
    for (const mood of MOODS) {
      click(container.querySelector<HTMLButtonElement>(`button[aria-label="${mood.label}"]`)!);
      const line = container.querySelector('[data-tag]')!.parentElement!;
      const spoken = [...line.childNodes]
        .filter(node => node.nodeType === Node.TEXT_NODE)
        .map(node => node.textContent)
        .join('')
        .trim();
      words.add(spoken);
    }
    expect(words.size).toBe(1);
  });
});

describe('voice demo', () => {
  it('previews the selected device voice', async () => {
    await renderAsync(<VoiceSection />);
    const select = container.querySelector('select')!;
    const setter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value')!.set!;
    act(() => {
      setter.call(select, '1');
      select.dispatchEvent(new Event('change', { bubbles: true }));
    });
    click(button('Hear it'));

    expect(demoSpeech.speak).toHaveBeenCalledWith(
      expect.any(String),
      expect.objectContaining({ id: 'voice-2' })
    );
  });

  it('names the voice list with a visible label', async () => {
    await renderAsync(<VoiceSection />);
    const select = container.querySelector('select')!;
    const label = container.querySelector<HTMLLabelElement>(`label[for="${select.id}"]`);

    expect(select.id).not.toBe('');
    expect(label?.textContent?.trim()).toBeTruthy();
  });

  it('disables preview when the browser supplies no voices', async () => {
    demoSpeech.listVoices.mockResolvedValue([]);
    await renderAsync(<VoiceSection />);

    expect(button('Hear it').disabled).toBe(true);
  });
});

describe('note demo', () => {
  it('plays the note in sentence order and tracks the active sentence', () => {
    render(<NotesSection />);
    click(button('Play voice-over'));

    expect(demoSpeech.speakSequence.mock.calls[0][0]).toEqual([...NOTE_SENTENCES]);
    const hooks = demoSpeech.speakSequence.mock.calls[0][1];
    act(() => hooks.onPart(1));
    expect(container.querySelector('[data-spoken="true"]')?.textContent).toBe(NOTE_SENTENCES[1]);
  });

  it('presents the generated chunks in order', () => {
    render(<NotesSection />);
    click(button('Present'));

    expect(demoSpeech.speakSequence.mock.calls[0][0]).toEqual(
      PRESENT_CHUNKS.map(chunk => chunk.text)
    );
    const hooks = demoSpeech.speakSequence.mock.calls[0][1];
    act(() => hooks.onPart(1));
    expect(container.querySelector('[data-present-stage]')?.textContent).toContain(
      PRESENT_CHUNKS[1].text
    );
  });
});

describe('Agent demo', () => {
  it('shows the space of each request', () => {
    render(<AgentSection />);
    for (const ask of AGENT_DEMO_ASKS) {
      click(button(ask.label));
      const result = container.querySelector('[role="region"][aria-label="Customized space"]')!;
      expect(result.querySelector('h3')?.textContent).toBe(ask.space.title);
    }
    expect(new Set(AGENT_DEMO_ASKS.map(ask => ask.space.title)).size).toBe(AGENT_DEMO_ASKS.length);
  });

  it('shows the phrases produced by the selected request in the customized space', () => {
    render(<AgentSection />);
    click(button(AGENT_DEMO_ASKS[1].label));
    const result = container.querySelector('[role="region"][aria-label="Customized space"]')!;
    expect(result).toBeTruthy();
    for (const step of AGENT_DEMO_ASKS[1].steps.filter(step => step.name === 'change_phrase')) {
      expect(result.textContent).toContain(step.args.text);
    }
  });

  it('updates the note preview when the reader chooses the note request', () => {
    render(<AgentSection />);
    click(button(AGENT_DEMO_ASKS[2].label));
    const result = container.querySelector('[role="region"][aria-label="Customized space"]')!;
    const change = AGENT_DEMO_ASKS[2].steps.find(step => step.name === 'change_note')!;
    expect(result).toBeTruthy();
    expect(result.textContent).toContain(change.args.text);
  });

  it('shows only what the first request wrote', () => {
    render(<AgentSection />);
    click(button(AGENT_DEMO_ASKS[0].label));
    const result = container.querySelector('[role="region"][aria-label="Customized space"]')!;

    expect(result.textContent).not.toContain('Questions for the doctor');
  });

  it('switches the transcript to the selected request', () => {
    render(<AgentSection />);
    const choice = button(AGENT_DEMO_ASKS[1].label);
    click(choice);

    expect(choice.getAttribute('aria-pressed')).toBe('true');
    expect(container.textContent).toContain(AGENT_DEMO_ASKS[1].ask);
    expect(container.textContent).toContain(AGENT_DEMO_ASKS[1].reply);
  });
});

describe('landing start link', () => {
  const links = (label: string) =>
    [...container.querySelectorAll('a')].filter(link => link.textContent?.trim() === label);

  it('sends a new reader to setup', async () => {
    await renderAsync(<HeroSection />);

    expect(links('Get started').map(link => link.getAttribute('href'))).toContain('/welcome');
    expect(links('Open September')).toHaveLength(0);
  });

  it('opens the app for a person who finished setup', async () => {
    rows.settings.set(SETTINGS.setup, { ...DEFAULT_DRAFT, id: 'person', name: 'Meera' });
    await renderAsync(<HeroSection />);

    await vi.waitFor(() => expect(links('Open September').length).toBeGreaterThan(0));
    for (const link of links('Open September')) {
      expect(link.getAttribute('href')).toBe(APP_NAV[0].path);
    }
    expect(links('Get started')).toHaveLength(0);
  });
});

describe('landing navigation', () => {
  it('links the footer to the legal routes', () => {
    render(<Footer />);

    expect(container.querySelector('a[href="/privacy-policy"]')).toBeTruthy();
    expect(container.querySelector('a[href="/terms-of-service"]')).toBeTruthy();
  });

  it('leads to the page of the Mac keyboard', async () => {
    await renderAsync(<HomePage />);

    expect(container.querySelector('a[href="/keyboard"]')).toBeTruthy();
  });

  it('provides a target for every in-page navigation link', async () => {
    await renderAsync(<HomePage />);
    const links = [...container.querySelectorAll<HTMLAnchorElement>('a[href^="#"]')];

    for (const link of links) {
      expect(container.querySelector(link.hash), link.hash).toBeTruthy();
    }
  });
});
