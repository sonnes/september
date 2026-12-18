import { Badge } from '@september/ui/components/badge';
import { Button } from '@september/ui/components/button';
import { Link } from '@tanstack/react-router';
import { ArrowDown, Github, Volume2 } from 'lucide-react';

import { BrandMark, BrandWordmark } from '@september/app-ui/blocks/brand';

import { useStartLink } from './start-link';

const NAV_LINKS = [
  { label: 'Features', href: '#features' },
  { label: 'Browser & Mac', href: '#apps' },
  { label: 'Privacy', href: '#privacy' },
  { label: 'About', href: '#about' },
];

export function HeroSection() {
  const start = useStartLink();
  return (
    <section className="px-3 pt-2 sm:px-4">
      <div className="mx-auto max-w-7xl">
        <nav className="flex flex-wrap items-center justify-between gap-3 py-3 sm:py-4">
          <Link
            to="/"
            aria-label="September home"
            className="focus-attention flex min-h-11 items-center gap-2 rounded-sm"
          >
            <BrandMark size={40} className="size-8 sm:size-10" />
            <BrandWordmark aria-hidden="true" className="text-xl sm:text-2xl" />
          </Link>

          <div className="flex items-center gap-1 sm:gap-4">
            {NAV_LINKS.map(link => (
              <a
                key={link.href}
                href={link.href}
                className="focus-attention hidden min-h-11 items-center rounded-sm px-2 text-sm font-medium text-zinc-600 transition hover:text-zinc-950 sm:inline-flex"
              >
                {link.label}
              </a>
            ))}
            <Button
              asChild
              className="focus-attention h-11 rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground"
            >
              <Link to={start.to}>{start.label}</Link>
            </Button>
          </div>
        </nav>

        <div className="grid overflow-hidden rounded-surface border border-indigo-100 shadow-sm lg:grid-cols-2">
          {/* Copy panel — the one bold indigo surface on the page. */}
          <div className="flex flex-col items-start gap-5 bg-indigo-600 p-6 sm:gap-6 sm:p-10 lg:p-12">
            {/* Amber is the warm accent of the home page. The app keeps amber
                for attention only. */}
            <span className="rounded-full bg-amber-300 px-3 py-1.5 text-sm font-semibold text-zinc-950">
              Free &amp; open source
            </span>

            {/* Each line is an unbreakable block and the size is fluid, so the
                tagline holds exactly two lines at every width. */}
            <h1 className="text-[clamp(1.25rem,6vw,2.25rem)] font-bold leading-[1.12] tracking-tight text-primary-foreground lg:text-[clamp(1.75rem,3.4vw,2.75rem)]">
              <span data-tagline-line className="block whitespace-nowrap">
                <span className="text-white">Faster</span> Communication
              </span>
              <span data-tagline-line className="block whitespace-nowrap text-amber-300">
                Fewer Keystrokes
              </span>
            </h1>

            <p className="max-w-[44ch] text-base leading-relaxed text-primary-foreground/85 sm:text-lg">
              A communication assistant for people living with ALS, MND, and other speech &amp;
              motor difficulties. Use it with touch, a keyboard, your eyes, or a switch.
            </p>

            <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:gap-4">
              <Button
                asChild
                data-hero-cta
                className="h-11 rounded-full bg-primary-foreground px-6 text-sm font-semibold text-indigo-600 transition hover:bg-primary-foreground/90 sm:h-12 sm:px-8 sm:text-base"
              >
                <Link to={start.to}>{start.label}</Link>
              </Button>
              <Badge
                asChild
                variant="secondary"
                className="focus-attention min-h-11 w-fit border-primary-foreground/20 bg-primary-foreground/10 px-4 text-sm font-medium text-primary-foreground transition hover:bg-primary-foreground/20"
              >
                <a
                  href="https://github.com/sonnes/september"
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  <Github className="size-4" aria-hidden />
                  <span>Open source</span>
                </a>
              </Badge>
            </div>

            <div className="grid gap-1.5">
              <p className="text-sm text-primary-foreground/80">
                Free to use. Your words can stay on this device.
              </p>
              <p className="text-sm font-medium text-primary-foreground">
                Try the working demos below. ↓
              </p>
            </div>
          </div>

          <ConsolePeek />
        </div>
      </div>
    </section>
  );
}

/** A still showing the typed prefix, suggested words, and spoken result. */
function ConsolePeek() {
  return (
    <div
      data-hero-peek
      aria-hidden="true"
      className="flex min-w-0 flex-col justify-center gap-6 bg-amber-50 p-6 sm:p-10 lg:p-12"
    >
      <div>
        <p className="mb-3 text-sm font-medium text-zinc-600">You type</p>
        <p className="text-2xl font-medium tracking-tight text-zinc-700 sm:text-3xl">
          I have a be
          <span
            data-caret
            className="ml-1 inline-block h-[1em] w-0.5 translate-y-[0.12em] animate-caret-blink bg-indigo-600 motion-reduce:animate-none"
          />
        </p>
      </div>
      <div>
        <p className="mb-3 text-sm font-medium text-zinc-600">Tap to finish</p>
        <div className="flex flex-wrap gap-3">
          {['better', 'idea.'].map(word => (
            <span
              key={word}
              className="rounded-chip border border-indigo-200 bg-white px-5 py-3 text-xl font-medium text-indigo-700 shadow-sm"
            >
              {word}
            </span>
          ))}
        </div>
      </div>
      <ArrowDown className="size-6 text-indigo-400" />
      <div className="border-t border-amber-200 pt-6">
        <p className="mb-3 flex items-center gap-2 text-sm font-medium text-amber-800">
          <Volume2 className="size-5" />
          September speaks
        </p>
        <p className="text-4xl font-semibold leading-[1.05] tracking-tight text-zinc-950 sm:text-6xl">
          I have a better idea.
        </p>
      </div>
    </div>
  );
}
