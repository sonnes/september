import { act } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { PanelShell } from '@september/app-ui/layouts/panel';
import { talkMoodKey } from '@september/core/rules/settings';

import { platform, rows } from './platform';
import { addSpace, findButton, finishSetup, press, renderApp, typeInto, type Rendered } from './render';

function Panel() {
  return <PanelShell onHide={() => {}} />;
}

let width: ReturnType<typeof vi.spyOn> | null = null;

/** Gives the panel a width: 0 is compact, 600 regular, and 1000 wide. */
function panelWidth(points: number) {
  width = vi.spyOn(HTMLElement.prototype, 'clientWidth', 'get').mockReturnValue(points);
}

beforeEach(async () => {
  await finishSetup();
  addSpace('Family', { context: 'Home', updated_at: 3 });
  addSpace('Room 2', { context: 'Ward', updated_at: 2 });
  addSpace('Work', { context: 'Office', updated_at: 1 });
  vi.mocked(platform.device.outputs.list).mockResolvedValue([{ uid: 'speakers', name: 'MacBook Pro Speakers' }]);
  vi.mocked(platform.device.outputs.current).mockResolvedValue('speakers');
});

afterEach(() => {
  width?.mockRestore();
  width = null;
});

async function renderPanel(path = '/spaces/family/talk'): Promise<Rendered> {
  const rendered = await renderApp(path, { shell: Panel });
  await vi.waitFor(() => expect(document.querySelector('textarea')).not.toBeNull());
  return rendered;
}

const pathOf = (rendered: Rendered) => rendered.router!.state.location.pathname;

/** The sheet that is open, by its title. */
const sheetNamed = (title: string) =>
  [...document.querySelectorAll<HTMLElement>('[role="dialog"]')].find(
    one => document.getElementById(one.getAttribute('aria-labelledby') ?? '')?.textContent === title,
  );

function keyDown(target: Element, key: string, init: KeyboardEventInit = {}) {
  act(() => {
    target.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...init }));
  });
}

describe('the mood keys of the panel', () => {
  it.each([
    ['compact', 0],
    ['regular', 600],
    ['wide', 1000],
  ])('chooses a mood with Control and a digit in the %s tier', async (_tier, points) => {
    panelWidth(points);
    await renderPanel();

    keyDown(document.body, '1', { ctrlKey: true });

    await vi.waitFor(() => expect(rows.settings.get(talkMoodKey('family'))).toBe('warm'));
  });

  it('opens the moods of the compact tier as a sheet of keys', async () => {
    await renderPanel();

    await press(await findButton('Mood menu'));

    const sheet = sheetNamed('Mood');
    expect(sheet).toBeDefined();
    const warm = [...sheet!.querySelectorAll<HTMLElement>('[role="radio"]')].find(one =>
      one.textContent?.includes('Warm'),
    );
    await press(warm!);
    await vi.waitFor(() => expect(rows.settings.get(talkMoodKey('family'))).toBe('warm'));
    expect(sheetNamed('Mood')).toBeUndefined();
  });
});

describe('the Phrases key of the panel header', () => {
  it('opens the phrases of the space in one press in the regular tier', async () => {
    panelWidth(600);
    await renderPanel();

    const key = [...document.querySelectorAll<HTMLElement>('header button')].find(
      one => one.textContent?.trim() === 'Phrases',
    );
    expect(key).toBeDefined();
    await press(key!);

    expect(sheetNamed('Phrases of Family')).toBeDefined();
  });
});

describe('the space switcher of the panel', () => {
  async function openSwitcher() {
    await press(await findButton('switch space'));
    return [...document.querySelectorAll('label')].find(one => one.textContent?.trim() === 'Find a space')
      ?.control as HTMLInputElement;
  }

  it('lets a digit type into the search field', async () => {
    const rendered = await renderPanel();
    const search = await openSwitcher();
    expect(document.activeElement).toBe(search);

    keyDown(search, '2');

    expect(pathOf(rendered)).toBe('/spaces/family/talk');
    expect(sheetNamed('Spaces')).toBeDefined();
  });

  it('opens a row with Command and its digit from the search field', async () => {
    const rendered = await renderPanel();
    const search = await openSwitcher();

    keyDown(search, '2', { metaKey: true });

    await vi.waitFor(() => expect(pathOf(rendered)).toBe('/spaces/room-2/talk'));
  });

  it('opens a row with Control and its digit from the search field, and leaves the mood', async () => {
    const rendered = await renderPanel();
    const search = await openSwitcher();

    keyDown(search, '2', { ctrlKey: true });

    await vi.waitFor(() => expect(pathOf(rendered)).toBe('/spaces/room-2/talk'));
    expect(rows.settings.get(talkMoodKey('family'))).toBeUndefined();
  });

  it('opens a row with its bare digit outside the search field', async () => {
    const rendered = await renderPanel();
    await openSwitcher();
    const row = sheetNamed('Spaces')!.querySelector<HTMLButtonElement>('li button')!;
    act(() => row.focus());

    keyDown(row, '3');

    await vi.waitFor(() => expect(pathOf(rendered)).toBe('/spaces/work/talk'));
  });

  it('finds a space whose title holds a digit', async () => {
    await renderPanel();
    const search = await openSwitcher();

    await typeInto(search, 'Room 2');

    const titles = [...sheetNamed('Spaces')!.querySelectorAll('li')].map(row => row.textContent);
    expect(titles).toHaveLength(1);
    expect(titles[0]).toContain('Room 2');
  });
});

describe('the More sheet of the panel', () => {
  it('keeps Clear the draft in reach and does nothing while the draft is empty', async () => {
    await renderPanel();

    await press(await findButton('More'));
    const clear = [...sheetNamed('More')!.querySelectorAll<HTMLButtonElement>('button')].find(
      one => one.querySelector('span')?.textContent === 'Clear the draft',
    )!;
    expect(clear.disabled).toBe(false);
    expect(clear.getAttribute('aria-disabled')).toBe('true');

    await press(clear);
    expect(sheetNamed('More')).toBeDefined();
  });

  it('names the space field of the rename sheet with a visible label', async () => {
    await renderPanel();

    await press(await findButton('More'));
    const rename = [...sheetNamed('More')!.querySelectorAll<HTMLButtonElement>('button')].find(
      one => one.querySelector('span')?.textContent === 'Rename space',
    )!;
    await press(rename);

    const label = [...sheetNamed('Rename space')!.querySelectorAll('label')].find(
      one => one.textContent?.trim() === 'Space name',
    );
    expect((label?.control as HTMLInputElement | null)?.value).toBe('Family');
  });
});

describe('the sound output of the panel', () => {
  it('opens the outputs as a sheet of keys', async () => {
    await renderPanel();

    await press(await findButton('Sound output'));

    const sheet = await vi.waitFor(() => {
      const found = sheetNamed('Sound output');
      if (!found) throw new Error('No sheet');
      return found;
    });
    await vi.waitFor(() =>
      expect(
        [...sheet.querySelectorAll('[role="radio"]')].map(one => [one.textContent, one.getAttribute('aria-checked')]),
      ).toEqual([['MacBook Pro Speakers', 'true']]),
    );
  });

  it('keeps the call microphone key in reach when the device has none', async () => {
    await renderPanel();

    await press(await findButton('Sound output'));
    const toggle = await vi.waitFor(() => {
      const found = sheetNamed('Sound output')?.querySelector<HTMLButtonElement>('[role="switch"]');
      if (!found) throw new Error('No switch');
      return found;
    });

    expect(toggle.disabled).toBe(false);
    expect(toggle.getAttribute('aria-disabled')).toBe('true');
  });

  it('says where to allow the call microphone while it is on', async () => {
    const status = {
      active: true,
      name: 'September Microphone',
      uid: 'mic',
      detail: 'Allow September in Privacy & Security > Audio Recording.',
    };
    platform.device.virtualMicrophone = {
      status: vi.fn(async () => status),
      start: vi.fn(async () => status),
      stop: vi.fn(async () => ({ ...status, active: false })),
    };
    await renderPanel();

    const key = await findButton('September Microphone on');
    await vi.waitFor(() => {
      const described = document.getElementById(key.getAttribute('aria-describedby') ?? '');
      expect(described?.textContent).toContain('Audio Recording');
    });
  });
});

describe('the dock of the web app', () => {
  it('opens the spaces that do not fit as a sheet with a search field', async () => {
    const scroll = vi.spyOn(Element.prototype, 'scrollWidth', 'get').mockReturnValue(900);
    const client = vi.spyOn(Element.prototype, 'clientWidth', 'get').mockReturnValue(300);
    try {
      const rendered = await renderApp('/spaces/family/talk');
      await press(await findButton('Switch space'));

      const sheet = sheetNamed('Spaces');
      expect(sheet).toBeDefined();
      expect([...sheet!.querySelectorAll('label')].some(one => one.textContent?.trim() === 'Find a space')).toBe(
        true,
      );
      const work = [...sheet!.querySelectorAll<HTMLButtonElement>('li button')].find(one =>
        one.textContent?.includes('Work'),
      )!;
      await press(work);
      await vi.waitFor(() => expect(pathOf(rendered)).toBe('/spaces/work/talk'));
    } finally {
      scroll.mockRestore();
      client.mockRestore();
    }
  });
});

