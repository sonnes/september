import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { rows } from './platform';
import { addSpace, findButton, finishSetup, press, renderApp, typeInto } from './render';

const field = (container: HTMLElement) =>
  vi.waitFor(() => {
    const box = container.querySelector<HTMLTextAreaElement>('textarea');
    if (!box) throw new Error('No composer field');
    return box;
  });

beforeEach(async () => {
  await finishSetup({ defaultModel: { service: 'openrouter', model: '' } });
});

afterEach(() => vi.unstubAllGlobals());

describe('the Agent request', () => {
  it('keeps the words typed in a space and brings them back', async () => {
    const space = addSpace('Family', { context: 'Home' });
    rows.settings.set(`agent-draft:${space.id}`, 'Add a phrase about');

    const { container } = await renderApp('/spaces/family/agent');
    await vi.waitFor(async () => expect((await field(container)).value).toBe('Add a phrase about'));

    await typeInto(await field(container), 'Add a phrase about tea');
    await vi.waitFor(() => expect(rows.settings.get(`agent-draft:${space.id}`)).toBe('Add a phrase about tea'));
  });
});

describe('a new space in Agent', () => {
  it('goes to Talk with one press', async () => {
    addSpace('Untitled', { context: '' });
    const { container, router } = await renderApp('/spaces/untitled/agent');
    await vi.waitFor(() => expect(container.textContent).toContain('What is this space for?'));

    await press(await findButton('Go to Talk', container));

    await vi.waitFor(() => expect(router!.state.location.pathname).toBe('/spaces/untitled/talk'));
  });
});
