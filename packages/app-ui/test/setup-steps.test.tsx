import { describe, expect, it, vi } from 'vitest';

import { loadSettings } from '@september/app-ui/services/settings';
import { SPEAKING_STYLES, stepFor } from '@september/core/rules/onboarding';

import { platform, rows } from './platform';
import { addSpace, findButton, press, renderApp, typeInto } from './render';

const choice = (group: string, name: string) =>
  vi.waitFor(() => {
    const found = [
      ...document.querySelectorAll<HTMLElement>(`[role="radiogroup"][aria-label="${group}"] [role="radio"]`),
    ].find(one => one.closest('label')?.textContent?.includes(name));
    if (!found) throw new Error(`No ${name} in ${group}`);
    return found;
  });

const checked = async (group: string, name: string) => (await choice(group, name)).getAttribute('aria-checked');

/** Opens setup at the How you choose step, for a device that knows the name Meera. */
async function openSetup() {
  vi.mocked(platform.device.identity).mockResolvedValue({ name: 'Meera', userId: null });
  await loadSettings();
  const rendered = await renderApp('/choose');
  const path = () => rendered.router!.state.location.pathname;
  return { ...rendered, path };
}

/** The field that a label with exactly this text names. */
function labelled(container: HTMLElement, text: string): HTMLTextAreaElement | HTMLInputElement {
  const label = [...container.querySelectorAll('label')].find(one => one.textContent === text);
  const field = label && (document.getElementById(label.htmlFor) as HTMLTextAreaElement | HTMLInputElement | null);
  if (!field) throw new Error(`No field labelled ${text}`);
  return field;
}

/** Goes from How you choose to the last step, Connect. */
async function toConnect(container: HTMLElement, path: () => string) {
  for (const step of ['/choose', '/profile'] as const) {
    await press(await findButton(stepFor(step).action, container));
  }
  await vi.waitFor(() => expect(path()).toBe('/connect'));
}

describe('the About you step of setup', () => {
  it('keeps a preset or a custom speaking style', async () => {
    const { container, path } = await openSetup();
    await press(await findButton(stepFor('/choose').action, container));
    await vi.waitFor(() => expect(path()).toBe('/profile'));

    await press(await findButton(SPEAKING_STYLES[1].label, container));
    expect(container.textContent).toContain(SPEAKING_STYLES[1].value);

    await press(await findButton('Custom', container));
    await typeInto(labelled(container, 'Your instructions'), 'Short and dry.');
    await press(await findButton(stepFor('/profile').action, container));
    await vi.waitFor(() => expect(path()).toBe('/connect'));
    await press(await findButton(stepFor('/connect').action, container));

    await vi.waitFor(() =>
      expect(platform.store.putSetting).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({ speakingStyle: 'Short and dry.' }),
      ),
    );
  });

  it('stays on the step while the name is empty', async () => {
    const { container, path } = await openSetup();
    await press(await findButton(stepFor('/choose').action, container));
    await vi.waitFor(() => expect(path()).toBe('/profile'));

    await typeInto(labelled(container, 'Name'), '  ');
    const save = await findButton(stepFor('/profile').action, container);
    expect(save.getAttribute('aria-disabled')).toBe('true');
    await press(save);
    expect(path()).toBe('/profile');
  });

  it('puts the focus on the heading of the next step', async () => {
    const { container, path } = await openSetup();
    await press(await findButton(stepFor('/choose').action, container));
    await vi.waitFor(() => expect(path()).toBe('/profile'));

    await vi.waitFor(() => {
      expect(document.activeElement?.tagName).toBe('H1');
      expect(document.activeElement?.textContent).toBe(stepFor('/profile').title);
    });
  });
});

describe('the end of setup', () => {
  it('makes a first space with the starter phrases and opens its Talk', async () => {
    const { container, path } = await openSetup();
    await toConnect(container, path);

    await press(await findButton('Start communicating', container));

    await vi.waitFor(() => expect(path()).toBe('/spaces/everyday/talk'));
    expect([...rows.spaces.values()].map(space => space.title)).toEqual(['Everyday']);
    expect(rows.phrases.size).toBeGreaterThan(0);
  });

  it('opens Talk of the most recent space when spaces exist', async () => {
    addSpace('Home', { user_id: 'local-user', updated_at: 5 });
    addSpace('Work', { user_id: 'local-user', updated_at: 9 });
    const { container, path } = await openSetup();
    await toConnect(container, path);

    await press(await findButton('Start communicating', container));

    await vi.waitFor(() => expect(path()).toBe('/spaces/work/talk'));
    expect(rows.spaces.size).toBe(2);
  });
});

describe('the Connect step of setup', () => {
  it('keeps the chosen voice when a service connects or disconnects later', async () => {
    vi.mocked(platform.providers.status).mockResolvedValue([
      { provider: 'openrouter', connected: true, label: 'Connected', detail: null },
      { provider: 'elevenlabs', connected: true, label: 'Connected', detail: null },
    ]);
    const { container, path } = await openSetup();
    await toConnect(container, path);
    await vi.waitFor(async () => expect(await checked('Voice', 'ElevenLabs')).toBe('true'));

    await press(await choice('Voice', 'System'));
    expect(await checked('Voice', 'System')).toBe('true');

    const aiGroup = container.querySelector('[role="radiogroup"][aria-label="AI Assistance"]')!;
    await press(await findButton('Disconnect', aiGroup));
    await vi.waitFor(() => expect(aiGroup.textContent).not.toContain('Disconnect'));

    expect(await checked('Voice', 'System')).toBe('true');
  });
});
