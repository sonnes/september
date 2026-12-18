import { useEffect, useState } from 'react';

import { platform } from '@platform/adapter';
import { APP_NAV } from '@september/app-ui/navigation';
import { currentSetup } from '@september/app-ui/services/settings';
import { isSetupDone, type SavedSetup } from '@september/core/rules/onboarding';
import { SETTINGS } from '@september/core/rules/settings';

export interface StartLink {
  to: string;
  label: string;
}

const NEW_READER: StartLink = { to: '/welcome', label: 'Get started' };
const RETURNING: StartLink = { to: APP_NAV[0].path, label: 'Open September' };

/**
 * Where the start buttons of a public page lead: setup for a new reader, and
 * the app for a person who finished setup. The page reads the saved setup
 * after it draws, so the prerendered markup and the first paint never wait.
 */
export function useStartLink(): StartLink {
  const [done, setDone] = useState(() => isSetupDone(currentSetup()));
  useEffect(() => {
    if (done) return;
    let active = true;
    platform.store.getSetting<SavedSetup>(SETTINGS.setup).then(
      saved => {
        if (active && isSetupDone(saved)) setDone(true);
      },
      // A browser that denies storage sees the page for a new reader.
      () => undefined
    );
    return () => {
      active = false;
    };
  }, [done]);
  return done ? RETURNING : NEW_READER;
}
