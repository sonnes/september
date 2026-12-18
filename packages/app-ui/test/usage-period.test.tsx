import { act } from 'react';
import { describe, expect, it, vi } from 'vitest';

import { TimeRangeSelect } from '@september/app-ui/blocks/usage';

import { rows } from './platform';
import { findButton, finishSetup, press, renderApp, renderPart } from './render';

const periods = (container: HTMLElement) => [
  ...container.querySelectorAll<HTMLElement>('[role="radiogroup"][aria-label="Usage period"] [role="radio"]'),
];

it('shows each period as a key, with the one in use checked', async () => {
  const { container } = await renderPart(<TimeRangeSelect value="week" onChange={() => {}} />);

  expect(periods(container).map(key => key.textContent)).toEqual(['Today', 'This week', 'This month']);
  expect(periods(container).map(key => key.getAttribute('aria-checked'))).toEqual(['false', 'true', 'false']);
});

it('chooses a period with one press', async () => {
  const onChange = vi.fn();
  const { container } = await renderPart(<TimeRangeSelect value="week" onChange={onChange} />);

  await press(periods(container)[2]!);

  expect(onChange).toHaveBeenCalledWith('month');
});

it('chooses the next period once for one arrow key', async () => {
  const onChange = vi.fn();
  const { container } = await renderPart(<TimeRangeSelect value="week" onChange={onChange} />);

  await act(async () =>
    periods(container)[1]!.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true })),
  );

  expect(onChange).toHaveBeenCalledTimes(1);
  expect(onChange).toHaveBeenCalledWith('month');
});

describe('the Usage section of Settings', () => {
  it('shows the typing that the spoken messages saved', async () => {
    await finishSetup();
    rows.usage.set('m1', {
      id: 'm1',
      user_id: 'local-user',
      event_type: 'message_sent',
      timestamp: Date.now(),
      data: { text_length: 100, keys_typed: 40 },
    });
    const { container } = await renderApp('/settings/usage');

    await vi.waitFor(() => expect(container.textContent).toContain('Keystrokes saved'));
    expect(container.textContent).toContain('60%');
    expect(container.textContent).toContain('Messages spoken');
  });

  it('refuses a download with no requests to download', async () => {
    await finishSetup();
    const { container } = await renderApp('/settings/usage');
    const download = await findButton('Download CSV', container);

    expect(download.getAttribute('aria-disabled')).toBe('true');
  });
});
