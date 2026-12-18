import { describe, expect, it, vi } from 'vitest';

import { useDeletePhrase, usePhrases, usePutPhrase } from '@september/app-ui/services/data';
import type { SavedPhrase } from '@september/core/rules/records';

import { platform, rows } from './platform';
import { findButton, press, renderPart } from './render';

const phrase = (id: string, space_id: string, text: string): SavedPhrase => ({
  id,
  space_id,
  text,
  kind: 'phrase',
  pinned: false,
  created_at: 1,
  updated_at: 1,
});

function Phrases() {
  const home = usePhrases('home');
  const all = usePhrases();
  const put = usePutPhrase();
  const remove = useDeletePhrase();
  const texts = (list?: SavedPhrase[]) => list?.map(one => `${one.text}${one.pinned ? ' (kept)' : ''}`).join(', ');
  return (
    <>
      <p data-list="home">{texts(home.data)}</p>
      <p data-list="all">{texts(all.data)}</p>
      <button onClick={() => put.mutate({ ...phrase('a', 'home', 'Hello'), pinned: true })}>Keep</button>
      <button onClick={() => put.mutate(phrase('c', 'home', 'Thanks'))}>Add</button>
      <button onClick={() => remove.mutate('b')}>Remove</button>
    </>
  );
}

const shown = (list: string) => document.querySelector(`[data-list="${list}"]`)?.textContent;

describe('the held lists of phrases', () => {
  it('change in place, in the order of the store, after one phrase is kept, added, or removed', async () => {
    rows.phrases.set('a', phrase('a', 'home', 'Hello'));
    rows.phrases.set('b', phrase('b', 'home', 'Goodbye'));
    rows.phrases.set('w', phrase('w', 'work', 'Meeting'));
    await renderPart(<Phrases />);
    await vi.waitFor(() => expect(shown('all')).toBe('Hello, Goodbye, Meeting'));
    const list = vi.mocked(platform.store.listPhrases);
    list.mockClear();

    await press(await findButton('Keep'));
    await vi.waitFor(() => expect(shown('home')).toBe('Hello (kept), Goodbye'));
    expect(shown('all')).toBe('Hello (kept), Goodbye, Meeting');

    await press(await findButton('Add'));
    await vi.waitFor(() => expect(shown('home')).toBe('Hello (kept), Goodbye, Thanks'));
    expect(shown('all')).toBe('Hello (kept), Goodbye, Thanks, Meeting');

    await press(await findButton('Remove'));
    await vi.waitFor(() => expect(shown('home')).toBe('Hello (kept), Thanks'));
    expect(shown('all')).toBe('Hello (kept), Thanks, Meeting');

    expect(list).not.toHaveBeenCalled();
  });
});
