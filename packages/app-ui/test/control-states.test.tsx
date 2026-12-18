import { describe, expect, it, vi } from 'vitest';

import { AccessForm } from '@september/app-ui/blocks/access-form';
import { Phrases } from '@september/app-ui/blocks/phrase-panel';
import { DeleteSpaceDialog } from '@september/app-ui/blocks/delete-space-dialog';
import { parseAccess } from '@september/core/rules/access';

import { platform, rows } from './platform';
import { addSpace, findButton, press, renderPart, typeInto } from './render';

describe('the phrase form', () => {
  it('keeps Add phrase in reach and adds nothing while the phrase is empty', async () => {
    await renderPart(<Phrases spaceId="family" onInsert={() => {}} />);

    const add = await findButton('Add phrase');
    expect(add.disabled).toBe(false);
    expect(add.getAttribute('aria-disabled')).toBe('true');

    await press(add);
    expect(platform.store.putPhrase).not.toHaveBeenCalled();
  });

  it('shows why a code of a row is refused, and names the field with it', async () => {
    rows.phrases.set('p1', {
      id: 'p1',
      space_id: 'family',
      text: 'Thank you',
      kind: 'phrase',
      pinned: true,
      created_at: 1,
      updated_at: 1,
    });
    await renderPart(<Phrases spaceId="family" onInsert={() => {}} />);

    await press(await findButton('Add a code for Thank you'));
    const field = document.querySelector<HTMLInputElement>('input[aria-label="Code for Thank you"]')!;
    await typeInto(field, 'x');

    const alert = document.querySelector('[role="alert"]');
    expect(alert?.textContent).toBe('A code is 2 to 5 letters or numbers.');
    expect(field.getAttribute('aria-describedby')).toBe(alert?.id);
  });
});

describe('the delete space dialog', () => {
  it('keeps both keys in reach while the space is deleted', async () => {
    const space = addSpace('Family');
    vi.mocked(platform.store.deleteSpace).mockImplementation(() => new Promise(() => {}));
    const onClose = vi.fn();
    await renderPart(<DeleteSpaceDialog space={space} onClose={onClose} />);

    await press(await findButton('Delete space'));

    const keep = await findButton('Keep it');
    const deleting = await findButton('Deleting');
    for (const key of [keep, deleting]) {
      expect(key.disabled).toBe(false);
      expect(key.getAttribute('aria-disabled')).toBe('true');
    }
    await press(keep);
    expect(onClose).not.toHaveBeenCalled();
    expect(platform.store.deleteSpace).toHaveBeenCalledTimes(1);
  });
});

describe('the Access form with eyes', () => {
  const testLink = () =>
    [...document.querySelectorAll<HTMLAnchorElement>('a')].find(one => one.textContent?.includes('Test camera preview'));

  it('offers the camera preview where the platform has the eye tracker', async () => {
    platform.capabilities.eyeTracker = true;
    await renderPart(<AccessForm value={parseAccess({ input: 'eyes' })} onChange={() => {}} />);

    await vi.waitFor(() => expect(testLink()?.getAttribute('href')).toBe('/eyetracker'));
  });

  it('offers no camera preview in the browser', async () => {
    await renderPart(<AccessForm value={parseAccess({ input: 'eyes' })} onChange={() => {}} />);

    expect(testLink()).toBeUndefined();
  });
});
