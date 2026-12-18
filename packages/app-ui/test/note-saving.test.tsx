import { act, useState } from 'react';
import { describe, expect, it, vi } from 'vitest';

import { NoteEditor } from '@september/app-ui/blocks/note-editor';
import { useNotes } from '@september/app-ui/services/data';
import type { Note } from '@september/core/rules/records';

import { platform, rows } from './platform';
import { findButton, press, renderPart, typeInto } from './render';

function putNote(): Note {
  const note: Note = {
    id: 'note',
    space_id: 'space',
    name: 'Title',
    content: 'old',
    created_at: 1,
    updated_at: 1,
  };
  rows.notes.set(note.id, note);
  return note;
}

const doc = () => document.querySelector<HTMLElement>('[aria-label="Note"]')!;

/** Puts lines in the note document, as typing does. */
async function write(text: string) {
  await act(async () => {
    doc().replaceChildren(
      ...text.split('\n').map(line => {
        const row = document.createElement('div');
        row.textContent = line;
        return row;
      }),
    );
    doc().dispatchEvent(new Event('input', { bubbles: true }));
  });
}

describe('saving a note', () => {
  it('saves each edit of the words', async () => {
    await renderPart(<NoteEditor note={putNote()} spaceId="space" onRenamed={() => {}} />);

    await write('new words');

    await vi.waitFor(() => expect(rows.notes.get('note')?.content).toBe('new words'));
  });

  it('saves a changed title without waiting for blur', async () => {
    const renamed = vi.fn();
    await renderPart(<NoteEditor note={putNote()} spaceId="space" onRenamed={renamed} />);

    await typeInto(document.querySelector<HTMLInputElement>('[aria-label="Note title"]')!, 'New title');

    await vi.waitFor(() => expect(rows.notes.get('note')?.name).toBe('New title'));
    expect(renamed).toHaveBeenCalledWith('New title');
  });

  it('shows a failed save and guards closing until a retry succeeds', async () => {
    const put = vi.mocked(platform.store.putNote);
    const keep = put.getMockImplementation()!;
    put.mockRejectedValue(new Error('disk full'));
    await renderPart(<NoteEditor note={putNote()} spaceId="space" onRenamed={() => {}} />);

    await write('keep these words');

    const alert = await vi.waitFor(() => {
      const found = document.querySelector<HTMLElement>('[role="alert"]');
      if (!found) throw new Error('No alert');
      return found;
    });
    const held = () => !window.dispatchEvent(new Event('beforeunload', { cancelable: true }));
    expect(held()).toBe(true);

    put.mockImplementation(keep);
    await press(await findButton('Retry', alert));

    await vi.waitFor(() => expect(held()).toBe(false));
    expect(rows.notes.get('note')?.content).toBe('keep these words');
    expect(doc().textContent).toBe('keep these words');
  });

  it('writes a run of quick edits as one save of the newest words', async () => {
    const put = vi.mocked(platform.store.putNote);
    await renderPart(<NoteEditor note={putNote()} spaceId="space" onRenamed={() => {}} />);
    put.mockClear();

    await write('a');
    await write('ab');
    await write('abc');
    const held = () => !window.dispatchEvent(new Event('beforeunload', { cancelable: true }));
    expect(held()).toBe(true);

    await vi.waitFor(() => expect(rows.notes.get('note')?.content).toBe('abc'));
    expect(put.mock.calls.map(([note]) => note.content)).toEqual(['abc']);
    await vi.waitFor(() => expect(held()).toBe(false));
  });

  it('saves the waiting words at once when the page hides', async () => {
    await renderPart(<NoteEditor note={putNote()} spaceId="space" onRenamed={() => {}} />);

    await write('leaving now');
    await act(async () => {
      window.dispatchEvent(new Event('pagehide'));
    });

    await vi.waitFor(() => expect(rows.notes.get('note')?.content).toBe('leaving now'), { timeout: 100 });
  });

  it('saves the waiting words at once when the editor closes', async () => {
    const note = putNote();
    function Closable() {
      const [open, setOpen] = useState(true);
      return (
        <>
          <button onClick={() => setOpen(false)}>Close note</button>
          {open ? <NoteEditor note={note} spaceId="space" onRenamed={() => {}} /> : null}
        </>
      );
    }
    await renderPart(<Closable />);

    await write('closing now');
    await press(await findButton('Close note'));

    await vi.waitFor(() => expect(rows.notes.get('note')?.content).toBe('closing now'), { timeout: 100 });
  });

  it('puts the saved note in the list of the space without reading every note again', async () => {
    const note = putNote();
    rows.notes.set('other', { ...note, id: 'other', name: 'Other', content: 'other words', updated_at: 2 });
    function Listed() {
      const { data } = useNotes('space');
      return (
        <>
          <ul aria-label="Notes">
            {data?.map(one => <li key={one.id}>{one.content}</li>)}
          </ul>
          <NoteEditor note={note} spaceId="space" onRenamed={() => {}} />
        </>
      );
    }
    await renderPart(<Listed />);
    const list = () => [...document.querySelectorAll('[aria-label="Notes"] li')].map(one => one.textContent);
    await vi.waitFor(() => expect(list()).toHaveLength(2));
    const listNotes = vi.mocked(platform.store.listNotes);
    listNotes.mockClear();

    await write('fresh words');

    await vi.waitFor(() => expect(list()).toEqual(['fresh words', 'other words']));
    expect(listNotes).not.toHaveBeenCalled();
  });
});
